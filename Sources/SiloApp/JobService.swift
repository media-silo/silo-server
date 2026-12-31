// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import Logging
import ServiceLifecycle
import SiloKit
import SiloLibrary
import SiloStore
import SmdKit
import SmdSidecar
import Synchronization
import Wire
import WireMVC

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The job's states and every transition between them, in one place, with the job store as the
/// only thing it writes but for the one recipe a job commits. The controllers translate; the
/// embedded node calls this directly. Also the background service that fetches each encoded
/// trial's output into the trial area.
@Singleton
@BackgroundService
package struct JobService: Service, JobsAPI {
    package static let leaseLength: TimeInterval = 120
    package static let attemptsAllowed = 3

    private let config: SiloConfig
    private let jobs: JobStore
    private let sources: SourceStore
    private let bindings: BindingStore
    private let recipes: RecipeStore
    private let libraries: Libraries
    private let stagedRules: BindingRulesStore
    private let stack: RulesStack
    private let checks: CheckSignal
    private let deleted: DeletedStore
    /// The trial jobs whose output is being fetched, so that one is never fetched twice at once.
    private let fetching = InFlight()
    /// The encoded trials whose output is to be fetched, which `run` fetches.
    private let trialsQueued: AsyncStream<String>
    private let trialQueue: AsyncStream<String>.Continuation
    private let logger = Logger(label: "silo.jobs")

    @Inject
    package init(
        config: SiloConfig,
        jobs: JobStore,
        sources: SourceStore,
        bindings: BindingStore,
        recipes: RecipeStore,
        libraries: Libraries,
        stagedRules: BindingRulesStore,
        stack: RulesStack,
        checks: CheckSignal,
        deleted: DeletedStore
    ) {
        self.stagedRules = stagedRules
        self.stack = stack
        self.checks = checks
        self.deleted = deleted
        self.config = config
        self.jobs = jobs
        self.sources = sources
        self.bindings = bindings
        self.recipes = recipes
        self.libraries = libraries
        (trialsQueued, trialQueue) = AsyncStream.makeStream(of: String.self)
    }

    // MARK: - Reading

    package func all(state: JobState? = nil) throws -> [Job] {
        try reclaimLapsed()
        return jobs.all().filter { state == nil || $0.state == state }
    }

    package func job(_ id: String) throws -> Job {
        try reclaimLapsed()
        guard let job = jobs.job(id) else { throw NoSuchJob() }
        return job
    }

    /// A job not yet in a final state whose binding is into `library`: what holds a library from
    /// being removed.
    package func liveJob(in library: String) -> Job? {
        jobs.all().first { job in
            !job.state.isFinal
                && recipes.recipe(job.recipe).flatMap { bindings.binding($0.binding) }?.library == library
        }
    }

    // MARK: - The operator's side

    /// A job from a resolved recipe: the recipe is committed, so one recipe is run by one job, and the
    /// job is pending. Refused while any source of the recipe's binding has no copy, since no node
    /// could fetch it; the recipe then stays resolved. A trial job is encoded as any job is, and kept
    /// in the trial area rather than placed. A recipe whose job the silo holds, of the kind asked
    /// for, is answered with that job as it stands, so a request sent again finds the job the first
    /// made; `created` says which.
    package func make(from id: String, trial: Bool = false) throws -> (job: Job, created: Bool) {
        guard let recipe = recipes.recipe(id) else { throw NoSuchRecipe() }
        guard recipe.state == .resolved else { return (try job(of: id, trial: trial), false) }
        guard let binding = bindings.binding(recipe.binding) else {
            throw Unrunnable(reason: "recipe \(id)'s binding \(recipe.binding) is gone")
        }
        for segment in binding.segments where sources.source(segment.source)?.copies.isEmpty ?? true {
            throw Unrunnable(reason: "source \(segment.source) has no copy; no node could fetch it")
        }
        // The job is found or made under the job store's lock, before the recipe is committed, so
        // that of two copies sent at once the second finds the first's job.
        let made = try jobs.insert(Job(recipe: id, requirements: recipe.recipe.requirements.sorted(), trial: trial)) {
            $0.recipe == id
        }
        guard made.created else { return (try kind(of: made.job, asked: trial), false) }
        do {
            _ = try recipes.commit(id)
        } catch {
            try? jobs.remove(made.job.id)
            throw (error as? RecipeStoreError).map { CommittedRecipe(reason: $0.description) } ?? error
        }
        logger.info("made \(trial ? "trial " : "")\(made.job.id) from recipe \(id), needs \(made.job.requirements)")
        return made
    }

    /// A committed recipe's job, when it is of the kind asked for.
    private func job(of recipe: String, trial: Bool) throws -> Job {
        guard let held = jobs.all().first(where: { $0.recipe == recipe }) else {
            throw CommittedRecipe(reason: "recipe \(recipe) is committed, and the job made from it is gone")
        }
        return try kind(of: held, asked: trial)
    }

    private func kind(of job: Job, asked trial: Bool) throws -> Job {
        guard job.trial == trial else {
            throw CommittedRecipe(
                reason:
                    "recipe \(job.recipe) is committed to \(job.trial ? "trial" : "job") \(job.id), which is \(job.trial ? "" : "not ")a trial"
            )
        }
        return job
    }

    // Every change of a job's state checks the state it changes inside the store's `update`, under
    // its lock, so that two copies of one request cannot both pass the check: a client retrying a
    // request whose first copy still runs sends them. A change that finds the state it asks for
    // already made answers the job as it stands, writing nothing, as a request sent again is
    // answered.

    package func cancel(_ id: String) throws -> Job {
        try changing(id) { job throws(JobChange) in
            switch job.state {
            case .pending, .encoded, .failed:
                job.state = .cancelled
                job.lease = nil
            case .claimed, .encoding:
                // The node learns at its next progress report and stops; its fail report finalises.
                job.state = .cancelling
            case .cancelling, .cancelled:
                throw .asMade(job)
            case .placing, .placed, .tried:
                throw .refused(WrongState(job.state, "cannot be cancelled"))
            }
        }
    }

    package func retry(_ id: String) throws -> Job {
        try changing(id) { job throws(JobChange) in
            if job.state == .pending { throw .asMade(job) }
            guard [.failed, .cancelled].contains(job.state) else {
                throw .refused(WrongState(job.state, "cannot be retried"))
            }
            job.state = .pending
            job.attempts.removeAll()
            job.failure = nil
            job.lease = nil
            job.progress = nil
            job.output = nil
            job.result = nil
        }
    }

    /// One job changed under the store's lock by a change that checks its state first and throws
    /// when the change is not allowed, or is already made, in which case nothing is written.
    private func changing(_ id: String, _ change: (inout Job) throws(JobChange) -> Void) throws -> Job {
        do {
            guard let changed = try jobs.update(id, change) else { throw NoSuchJob() }
            return changed
        } catch let JobChange.asMade(job) {
            return job
        } catch let JobChange.refused(wrong) {
            throw wrong
        }
    }

    // MARK: - JobsAPI, the node's side

    /// The first pending job the node can do, preferring one of whose every source it holds a copy,
    /// leased to it, with what the node needs to run it. Lapsed leases are reclaimed first, so a job a
    /// vanished node held is offered again.
    ///
    /// A node that claims again while it holds a claimed job it has not yet reported on is answered
    /// that job, its lease renewed, rather than leased a second: its first claim's answer never
    /// reached it, so it doesn't know it holds one. Without this the first job would sit claimed
    /// until its lease lapsed, and three answers lost that way would fail a job no node had failed.
    package func claim(node: String, capabilities: Set<String>) async throws -> Claim? {
        try reclaimLapsed()
        let held = try jobs.updateFirst(
            where: { $0.state == .claimed && $0.lease?.node == node },
            sortedBy: { $0.createdAt < $1.createdAt },
            { $0.lease = Lease(node: node, expiresAt: .now.addingTimeInterval(Self.leaseLength)) }
        )
        if let held { return claim(of: held, by: node) }
        // Which jobs the node holds every source of, worked out before the job store's lock is taken.
        let local = Set(
            jobs.all().filter { $0.state == .pending }.filter { job in
                guard let sources = self.sources(of: job), !sources.isEmpty else { return false }
                return sources.allSatisfy { source in source.copies.contains { $0.holder == node } }
            }.map(\.id)
        )
        let leased = try jobs.updateFirst(
            where: { $0.state == .pending && Set($0.requirements).isSubset(of: capabilities) },
            sortedBy: { lhs, rhs in
                let lhsHeld = local.contains(lhs.id)
                let rhsHeld = local.contains(rhs.id)
                return lhsHeld != rhsHeld ? lhsHeld : lhs.createdAt < rhs.createdAt
            }
        ) { job in
            job.state = .claimed
            job.lease = Lease(node: node, expiresAt: .now.addingTimeInterval(Self.leaseLength))
            job.attempts.append(Attempt(node: node))
            job.progress = nil
        }
        return leased.map { claim(of: $0, by: node) }
    }

    /// A leased job with its committed recipe and each of its binding's segments: one copy of the
    /// segment's source, the claimant's own first, and the segment's span in seconds; and the output's
    /// chapters, when they are not simply its one source's, and its tracks' titles. A job whose
    /// recipe, binding or copies have gone is handed over without its recipe, which the node fails.
    private func claim(of job: Job, by node: String) -> Claim {
        let unrunnable = Claim(job: job, recipe: nil, segments: [])
        guard let recipe = recipes.recipe(job.recipe), let binding = bindings.binding(recipe.binding) else {
            return unrunnable
        }
        var held: [String: Source] = [:]
        for segment in binding.segments {
            if let source = sources.source(segment.source) { held[source.id] = source }
        }
        guard let joined = try? JoinedMedia(binding.segments, specs: held.mapValues(\.input)) else { return unrunnable }
        var segments: [ClaimedSegment] = []
        for timed in joined.segments {
            let copies = held[timed.source]?.copies ?? []
            guard let copy = copies.first(where: { $0.holder == node }) ?? copies.first else { return unrunnable }
            segments.append(
                timed.isWhole
                    ? ClaimedSegment(source: timed.source, copy: copy)
                    : ClaimedSegment(source: timed.source, copy: copy, start: timed.start, end: timed.end)
            )
        }
        // One whole source that nothing renames keeps its file's own chapters, copied.
        let chapters =
            joined.isOneWholeSource && binding.chapters.isEmpty ? [] : joined.chapters(named: binding.chapters)
        let titles = recipe.recipe.titles(
            named: binding.names,
            mappings: binding.tracks,
            features: stack.itemContainerNow(of: binding)?.features ?? [],
            of: joined.spec
        )
        return Claim(
            job: job,
            recipe: recipe,
            segments: segments,
            chapters: chapters.isEmpty ? nil : chapters,
            titles: titles.isEmpty ? nil : titles
        )
    }

    /// The sources a job's recipe's binding is made from, or nil when the recipe or binding has gone.
    private func sources(of job: Job) -> [Source]? {
        guard let recipe = recipes.recipe(job.recipe), let binding = bindings.binding(recipe.binding) else {
            return nil
        }
        return binding.segments.compactMap { sources.source($0.source) }
    }

    /// Records progress and renews the lease of a job being encoded, and answers its state, which is
    /// how a cancel reaches the node. A job in any other state, a cancelling one among them, is
    /// answered as it is and left alone, decided under the lock so a cancel that lands meanwhile is
    /// never written over.
    package func report(_ id: String, progress: JobProgress) async throws -> JobState {
        try changing(id) { job in
            guard [.claimed, .encoding].contains(job.state) else { return }
            job.state = .encoding
            job.progress = progress
            job.lease = job.lease.map { Lease(node: $0.node, expiresAt: .now.addingTimeInterval(Self.leaseLength)) }
        }.state
    }

    package func complete(_ id: String, output: FileRef, result: EncodeResult) async throws -> Job {
        var made = false
        let completed = try changing(id) { job throws(JobChange) in
            if [.encoded, .failed].contains(job.state), job.output == output, job.result == result {
                throw .asMade(job)
            }
            guard [.claimed, .encoding].contains(job.state) else {
                throw .refused(WrongState(job.state, "cannot be completed"))
            }
            made = true
            job.output = output
            job.result = result
            job.lease = nil
            job.progress = JobProgress(fraction: 1)
            if var last = job.attempts.popLast() {
                last.endedAt = .now
                last.outcome = result.layoutMatched ? "encoded" : "failed"
                job.attempts.append(last)
            }
            if result.layoutMatched {
                job.state = .encoded
            } else {
                job.state = .failed
                job.failure = "the output's layout is not the recipe's"
            }
        }
        // A trial's output is fetched once it is encoded, by `run`, without the node waiting on it;
        // a completion sent again has been queued already.
        if made, completed.trial, completed.state == .encoded {
            trialQueue.yield(id)
        }
        return completed
    }

    package func fail(_ id: String, reason: String) async throws -> Job {
        try changing(id) { job throws(JobChange) in
            if job.state == .cancelled || (job.state == .failed && job.failure == reason) { throw .asMade(job) }
            guard job.isActive else { throw .refused(WrongState(job.state, "cannot be failed")) }
            job.lease = nil
            if var last = job.attempts.popLast() {
                last.endedAt = .now
                last.outcome = job.state == .cancelling ? "cancelled" : "failed"
                job.attempts.append(last)
            }
            if job.state == .cancelling {
                job.state = .cancelled
            } else {
                job.state = .failed
                job.failure = reason
            }
        }
    }

    /// A lease that lapsed is a node that vanished: the attempt is lost, and the job is offered
    /// again, or failed when it has been lost enough times.
    private func reclaimLapsed() throws {
        let now = Date.now
        try jobs.updateAll(where: { [.claimed, .encoding].contains($0.state) && ($0.lease?.expiresAt ?? now) < now }) {
            job in
            if var last = job.attempts.popLast() {
                last.endedAt = now
                last.outcome = "lost"
                job.attempts.append(last)
            }
            job.lease = nil
            job.progress = nil
            let lost = job.attempts.filter { $0.outcome == "lost" }.count
            if lost >= Self.attemptsAllowed {
                job.state = .failed
                job.failure = "lost by \(lost) nodes"
            } else {
                job.state = .pending
            }
        }
    }

    // MARK: - Trials

    /// Fetches each encoded trial's output while the silo runs: first every trial encoded and not
    /// yet fetched when it started, then each as its node completes it. Trials are fetched side by
    /// side. Stopping the silo cancels a fetch under way, which leaves its job encoded with no
    /// failure recorded, for the next start to fetch. The silo runs it once, among its background
    /// services.
    package func run() async {
        await cancelWhenGracefulShutdown { await fetchingTrials() }
    }

    private func fetchingTrials() async {
        for job in jobs.all() where job.trial && job.state == .encoded && job.output != nil {
            trialQueue.yield(job.id)
        }
        await withDiscardingTaskGroup { group in
            for await id in trialsQueued {
                // A fetch's failure is recorded on its job, for the operator to ask again.
                group.addTask { _ = try? await fetchTrial(id) }
            }
        }
    }

    /// Where a trial's output is kept: `<state>/trials/<job id>.<ext>`.
    package func trialFile(of job: Job) -> URL {
        let ext = job.output?.url.pathExtension ?? ""
        return config.stateDirectory.appendingPathComponent("trials", isDirectory: true)
            .appendingPathComponent("\(job.id).\(ext.isEmpty ? "mkv" : ext)")
    }

    /// Fetches an encoded trial's output from the node that holds it into the trial area, as
    /// placement would into a library, and makes the job `tried`. A fetch that fails leaves the job
    /// `encoded` with the failure recorded, to be fetched again when the operator asks. A fetch
    /// cancelled leaves it `encoded` with nothing recorded: being stopped is not a failure.
    package func fetchTrial(_ id: String) async throws -> Job {
        guard let current = jobs.job(id), current.trial else { throw NoSuchJob() }
        if current.state == .tried { return current }
        guard current.state == .encoded, let output = current.output else {
            throw WrongState(current.state, "has no output to fetch")
        }
        guard fetching.begin(id) else { return current }
        defer { fetching.end(id) }
        let destination = trialFile(of: current)
        do {
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if output.url.isFileURL {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: output.url, to: destination)
            } else {
                try await Self.fetch(output, to: destination)
            }
        } catch  where Task.isCancelled {
            throw CancellationError()
        } catch {
            _ = try jobs.update(id) { $0.failure = "trial fetch: \(error.localizedDescription)" }
            throw error
        }
        logger.info("tried \(id), kept at \(destination.lastPathComponent)")
        return try jobs.update(id) { job in
            job.state = .tried
            job.failure = nil
        }!
    }

    /// Every tried trial, oldest first.
    package func trials() throws -> [Job] {
        try all(state: .tried).filter(\.trial)
    }

    /// A tried trial, or nothing: what the trial routes answer 404 for.
    package func trial(_ id: String) -> Job? {
        jobs.job(id).flatMap { $0.trial && $0.state == .tried ? $0 : nil }
    }

    /// Deletes a tried trial: its output, then its record. Its recipe stays committed. A trial the
    /// silo deleted, as its record of what it deleted holds, is deleted already.
    package func deleteTrial(_ id: String) throws {
        guard let trial = trial(id) else {
            guard deleted.holds(.trial, id) else { throw NoSuchJob() }
            return
        }
        try? FileManager.default.removeItem(at: trialFile(of: trial))
        try jobs.remove(id)
        do { try deleted.record(.trial, id) } catch {
            logger.warning("trial \(id) is not on the deleted record: \(error)")
        }
    }
}

// MARK: - Placement

extension JobService {
    /// Fetches the output from the node that holds it into the library's own filesystem, places
    /// it as the recipe's binding says, in the profile of the recipe's output, and re-reads the
    /// sidecars it wrote so the index learns of it without the library being walked.
    package func place(_ id: String) async throws -> Job {
        guard let current = jobs.job(id) else { throw NoSuchJob() }
        guard !current.trial else { throw TrialNeverPlaced() }
        // A place sent again, once the first has placed the job.
        if current.state == .placed { return current }
        guard current.state == .encoded, let output = current.output, let stored = recipes.recipe(current.recipe),
            let binding = bindings.binding(stored.binding)
        else {
            throw WrongState(current.state, "cannot be placed")
        }
        guard let library = libraries.library(binding.library) else { throw NoSuchLibrary() }
        try beginPlacing(id)

        do {
            let staged = try await Self.stage(output, of: id, in: library)
            let lineage = try binding.containers.map { try ContainerFile.container(from: Data($0.utf8)) }
            let presentation = presentation(of: binding, made: stored.recipe)
            let placement: Placement
            do {
                placement = try Placer.compute(
                    PlacementRequest(
                        library: library.root,
                        lineage: lineage,
                        item: binding.item,
                        presentation: presentation,
                        source: staged
                    )
                )
            } catch let error as PlacementError {
                throw PlacementRefusedError(reason: error.localizedDescription)
            }
            guard placement.isApplicable else {
                throw PlacementRefusedError(reason: placement.errors.map(\.description).joined(separator: "; "))
            }
            // The presentation already in the library, its file at the destination: placed before, by a
            // placement whose job was not recorded as placed. The staged copy is not needed.
            if placement.held {
                try? FileManager.default.removeItem(at: staged)
                return try placed(id, by: placement, in: library)
            }
            // A binding's rules staged in the silo move into the library with its first file: every
            // version beside the item's sidecar, then the presentation, then the reference to the
            // version in force, so the sidecar never names a file that is not there.
            let stagedVersions = stagedRules.versions(of: binding.id)
            let itemFolder = placement.sidecars.last.map { $0.url.deletingLastPathComponent() }
            let rulesPath = "rules/bindings/\(binding.id)"
            if let itemFolder, !stagedVersions.isEmpty {
                let folder = itemFolder.appendingPathComponent(rulesPath, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for version in stagedVersions {
                    let target = folder.appendingPathComponent("\(version).xml")
                    guard !FileManager.default.fileExists(atPath: target.path) else { continue }
                    try FileManager.default.copyItem(at: stagedRules.file(of: binding.id, version: version), to: target)
                }
            }
            try Placer.apply(placement)
            if let itemFolder, let active = stagedVersions.last {
                let sidecar = itemFolder.appendingPathComponent(SidecarFile.fileName)
                try SidecarFile.data(
                    settingRules: SidecarRules(path: rulesPath, activeVersion: active),
                    binding: binding.id,
                    item: binding.item,
                    in: Data(contentsOf: sidecar)
                )
                .write(to: sidecar, options: .atomic)
                try stagedRules.remove(binding.id)
            }
            try await libraries.reread(placement.sidecars, in: library)
            let placed = try placed(id, by: placement, in: library)
            // A new presentation, never checked: the check records it against the rules in force.
            checks.request()
            return placed
        } catch {
            _ = try jobs.update(id) { job in
                job.state = .encoded
                job.failure = "placement: \(error.localizedDescription)"
            }
            throw error
        }
    }

    /// Records a job placed by the placement given, with its summary.
    private func placed(_ id: String, by placement: Placement, in library: LibraryConfig) throws -> Job {
        let destination = LibraryWalker.relativePath(of: placement.destination, in: library.root)
        guard
            let placed = try jobs.update(
                id,
                { job in
                    job.state = .placed
                    job.placement = PlacementSummary(
                        destination: destination,
                        presentation: IndexedPresentation.id(library: library.id, placed: placement),
                        writes: placement.describe(relativeTo: library.root)
                    )
                }
            )
        else { throw NoSuchJob() }
        return placed
    }

    /// Sets an encoded job `placing`, checked again under the lock: of two placements sent at once,
    /// only one begins.
    private func beginPlacing(_ id: String) throws {
        _ = try changing(id) { job throws(JobChange) in
            guard job.state == .encoded else { throw .refused(WrongState(job.state, "cannot be placed")) }
            job.state = .placing
        }
    }

    /// Brings the output into the library's own filesystem, under `.silo/incoming`, to be placed
    /// from there.
    private static func stage(_ output: FileRef, of id: String, in library: LibraryConfig) async throws -> URL {
        let incoming = library.root.appendingPathComponent(".silo/incoming", isDirectory: true)
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        let staged = incoming.appendingPathComponent(
            "\(id).\(output.url.pathExtension.isEmpty ? "mkv" : output.url.pathExtension)"
        )
        if output.url.isFileURL {
            // The embedded node's output is on this filesystem already.
            try? FileManager.default.removeItem(at: staged)
            try FileManager.default.moveItem(at: output.url, to: staged)
        } else {
            try await fetch(output, to: staged)
        }
        return staged
    }

    /// The presentation a placement records for the binding's output, made by the recipe; the
    /// placement gives it its file.
    private func presentation(of binding: Binding, made recipe: Recipe) -> Presentation {
        var presentation = Presentation(
            alternative: binding.alternative,
            profile: recipe.output.profile,
            file: ""
        )
        presentation.tracks = recipe.tracks(for: binding.tracks)
        presentation.chapters = binding.chapters
        presentation.source = provenanceSource(of: binding)
        presentation.transform = Self.transform(of: recipe)
        return presentation
    }

    /// Where a placed presentation came from, as its sidecar records it: the binding, by id, with a
    /// copy of its segments, each its source's natural key when it has one and its chapter span.
    private func provenanceSource(of binding: Binding) -> PresentationSource {
        PresentationSource(
            binding: binding.id,
            segments: binding.segments.map { segment in
                PresentationSource.Segment(
                    key: sources.source(segment.source)?.key.map {
                        SmdSidecar.NaturalKey(scheme: $0.scheme, value: $0.value)
                    },
                    chapters: segment.chapters.map { SmdSidecar.ChapterSpan(from: $0.from, to: $0.to) }
                )
            }
        )
    }

    /// How a placed presentation was made, as its sidecar records it: the recipe's stack — its
    /// layers, nearest first, then the ruleset. Nil for a recipe whose ruleset was never stored, and
    /// so has no version to name.
    private static func transform(of recipe: Recipe) -> Transform? {
        guard let version = recipe.ruleset.version else { return nil }
        return Transform(
            ruleset: recipe.ruleset.name,
            version: version,
            layers: recipe.layers.compactMap { layer in
                let subject: Transform.Layer.Subject? =
                    switch layer.subject {
                    case .binding(let id): .binding(id)
                    case .container(let id): ContainerID(id).map(Transform.Layer.Subject.container)
                    }
                return subject.map { Transform.Layer($0, version: layer.version, digest: layer.digest) }
            }
        )
    }

    private static func fetch(_ file: FileRef, to destination: URL) async throws {
        var request = URLRequest(url: file.url)
        request.setValue(file.secret, forHTTPHeaderField: "x-silo-secret")
        let (temporary, response) = try await URLSession.shared.download(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw PlacementFetchError(status: (response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temporary, to: destination)
    }
}

package struct NoSuchJob: Error {}
package struct TrialNeverPlaced: Error, CustomStringConvertible {
    package var description: String { "a trial is never placed" }
}

/// Ids being worked on, so that the work is never begun twice at once.
final class InFlight: Sendable {
    private let ids = Mutex<Set<String>>([])

    /// Whether the id was free, and is now taken.
    func begin(_ id: String) -> Bool { ids.withLock { $0.insert(id).inserted } }

    func end(_ id: String) { _ = ids.withLock { $0.remove(id) } }
}
/// Why a change of a job's state was not written: it was refused, or the job is already as the change
/// would make it.
enum JobChange: Error {
    case refused(WrongState)
    case asMade(Job)
}
package struct WrongState: Error, CustomStringConvertible {
    package var state: JobState
    package var what: String
    package init(_ state: JobState, _ what: String) {
        self.state = state
        self.what = what
    }
    package var description: String { "a \(state.rawValue) job \(what)" }
}
/// A recipe no job can be made from: a source of its binding that no node holds, or its binding gone.
package struct Unrunnable: Error {
    package var reason: String
}
package struct PlacementRefusedError: Error, LocalizedError {
    package var reason: String
    package var errorDescription: String? { reason }
}
package struct PlacementFetchError: Error, LocalizedError {
    package var status: Int
    package var errorDescription: String? { "the node answered \(status) for the output" }
}
