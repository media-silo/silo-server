// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Encoder
import FileServing
import Foundation
import SiloClient
import SiloKit
import SiloLibrary
import SiloStore
import SiloWorker
import SmdKit
import SmdSidecar
import Testing

@testable import SiloApp

/// The job's transitions, on the service alone: no server, an in-memory store, a temporary
/// library. What the API tests then check is that each route reaches the same transition.
struct JobServiceTests {
    struct Bench {
        let root: URL
        let config: SiloConfig
        let library: LibraryConfig
        let store: JobStore
        let sources: SourceStore
        let recipes: RecipeStore
        let settings: SettingsStore
        let stagedRules: BindingRulesStore
        let bindings: BindingStore
        let rulesets: RulesetStore
        let signal: CheckSignal
        let checks: CheckStore
        let checkService: CheckService
        let bindingService: BindingService
        let service: JobService
        let index: Index
        let libraries: Libraries
        let deleted: DeletedStore

        /// `checksOnDisk` keeps the check records in the state folder, as the silo does, rather than in
        /// memory.
        init(checksOnDisk: Bool = false) throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("silo-jobs-\(UUID().uuidString)")
            let library = root.appendingPathComponent("Library")
            try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
            config = SiloConfig(host: "127.0.0.1", port: 0, stateDirectory: root.appendingPathComponent("State"))
            self.library = LibraryConfig(id: "main", root: library)
            store = JobStore()
            sources = SourceStore()
            recipes = RecipeStore()
            bindings = BindingStore()
            rulesets = try RulesetStore(folder: root.appendingPathComponent("State/rulesets"))
            _ = try rulesets.store(Data(Self.household.utf8), as: "household")
            index = try Index(at: nil)
            settings = SettingsStore(Settings(name: "Silo on test", libraries: [self.library]))
            stagedRules = try BindingRulesStore(folder: root.appendingPathComponent("State/binding-rules"))
            signal = CheckSignal()
            checks = checksOnDisk ? try CheckStore(folder: Self.checksFolder(in: root)) : CheckStore()
            deleted = try DeletedStore(file: root.appendingPathComponent("State/deleted.json"))
            libraries = Libraries(config: config, settings: settings, index: index, checks: signal, deleted: deleted)
            let stack = RulesStack(libraries: libraries, index: index, staged: stagedRules)
            bindingService = BindingService(
                settings: settings,
                index: index,
                rulesets: rulesets,
                sources: sources,
                bindings: bindings,
                recipes: recipes,
                staged: stagedRules,
                stack: stack,
                libraries: libraries,
                checks: signal,
                deleted: deleted
            )
            checkService = CheckService(
                jobs: store,
                recipes: recipes,
                bindings: bindings,
                sources: sources,
                rulesets: rulesets,
                stack: stack,
                checks: checks,
                index: index,
                libraries: libraries,
                bindingService: bindingService,
                signal: signal
            )
            service = JobService(
                config: config,
                jobs: store,
                sources: sources,
                bindings: bindings,
                recipes: recipes,
                libraries: libraries,
                stagedRules: stagedRules,
                stack: RulesStack(libraries: libraries, index: index, staged: stagedRules),
                checks: signal,
                deleted: deleted
            )
        }

        func remove() { try? FileManager.default.removeItem(at: root) }

        /// Where a bench made with `checksOnDisk` keeps its check records.
        static func checksFolder(in root: URL) -> URL { root.appendingPathComponent("State/checks") }

        /// The job service as a silo started again over the same state makes it: a new service, with
        /// nothing queued but what its run finds.
        func restarted() -> JobService {
            JobService(
                config: config,
                jobs: store,
                sources: sources,
                bindings: bindings,
                recipes: recipes,
                libraries: libraries,
                stagedRules: stagedRules,
                stack: RulesStack(libraries: libraries, index: index, staged: stagedRules),
                checks: signal,
                deleted: deleted
            )
        }

        /// The household ruleset with a second output, for the mobile profile.
        static let household = Fixture.household.replacingOccurrences(
            of: #"<output container="mkv"/>"#,
            with: #"<output container="mkv"/><output profile="mobile" container="mkv"/>"#
        )

        /// A copy of a file that only needs to exist for these tests.
        func copy(_ name: String = "rip.mkv", on holder: String = "laptop") throws -> FileRef {
            let url = root.appendingPathComponent(name)
            try Data("video".utf8).write(to: url)
            return FileRef(holder: holder, url: url, path: url.path, sizeBytes: 5, secret: "s3cret")
        }

        /// Two seconds in four chapters: video, a main mix and a commentary only titled one.
        static let input = InputSpec(
            duration: 2,
            chapters: [
                InputSpec.Chapter(index: 1, start: 0), InputSpec.Chapter(index: 2, start: 0.5),
                InputSpec.Chapter(index: 3, start: 1), InputSpec.Chapter(index: 4, start: 1.5),
            ],
            streams: [
                InputSpec.Stream(index: 0, kind: .video, codec: "h264", width: 320, height: 240, frameRate: 25),
                InputSpec.Stream(index: 1, kind: .audio, codec: "flac", channels: 1),
                InputSpec.Stream(index: 2, kind: .audio, codec: "flac", channels: 1, title: "Commentary"),
            ]
        )

        /// A natural key no other source has: a content hash, as a producer that knows no identity of
        /// its own for a file gives, made up for a file only this test has.
        static func key() -> SiloKit.NaturalKey {
            SiloKit.NaturalKey(
                scheme: "sha256",
                value: (0..<4).map { _ in String(format: "%016llx", UInt64.random(in: 0...UInt64.max)) }.joined()
            )
        }

        static let containers = [Fixture.series, Fixture.serial].map {
            String(decoding: ContainerFile.data(for: $0), as: UTF8.self)
        }

        /// Registers a source with the copy given, binds part three of *Pyramids of Mars* to the
        /// segments of it given, and applies the household ruleset for one output: the resolved recipe.
        func resolved(
            input: InputSpec = Bench.input,
            copy: FileRef?,
            chapters: Binding.ChapterSpan? = nil,
            segments count: Int = 1,
            tracks: [TrackMapping] = [TrackMapping(feature: "commentary1", audio: 2)],
            profile: String? = nil
        ) throws -> StoredRecipe {
            let source = try sources.register(input, key: Self.key(), copy: copy).source
            let binding = try bindingService.make(
                Binding(
                    library: "main",
                    containers: Self.containers,
                    item: "part3",
                    tracks: tracks,
                    chapters: input.chapters.isEmpty ? [] : [Chapter(index: 1, title: "Opening")],
                    segments: Array(repeating: Binding.Segment(source: source.id, chapters: chapters), count: count)
                )
            ).binding
            return try #require(
                try bindingService.apply(
                    Application(ruleset: "household", outputs: [Application.OutputChoice(profile: profile)]),
                    to: binding.id
                ).recipes.first
            )
        }
    }

    /// A node whose claim's answer was lost claims again, and is answered the job it holds, with its
    /// lease renewed and no second attempt, rather than leased another. Once it has reported on the
    /// job, it knows it holds it, and a claim is for more work.
    @Test func aClaimRepeatedByTheNodeHoldingAJobIsAnsweredThatJob() async throws {
        let bench = try JobServiceTests.Bench()
        defer { bench.remove() }
        let service = bench.service
        try bench.store.insert(Job(id: "first", createdAt: .now.addingTimeInterval(-2), recipe: "r"))
        try bench.store.insert(Job(id: "second", createdAt: .now.addingTimeInterval(-1), recipe: "r"))

        let claimed = try #require(try await service.claim(node: "box", capabilities: []))
        #expect(claimed.job.id == "first")
        let leased = try #require(claimed.job.lease?.expiresAt)
        try await Task.sleep(for: .milliseconds(20))

        let again = try #require(try await service.claim(node: "box", capabilities: []))
        #expect(again.job.id == "first", "the job it holds, not a second")
        #expect(again.job.attempts.count == 1, "one attempt: the first claim's")
        #expect(try #require(again.job.lease?.expiresAt) > leased, "the lease renewed")
        #expect(try service.job("second").state == .pending)

        let other = try #require(try await service.claim(node: "elsewhere", capabilities: []))
        #expect(other.job.id == "second", "another node is leased the next job")

        _ = try await service.report("first", progress: JobProgress(fraction: 0.1))
        #expect(try await service.claim(node: "box", capabilities: []) == nil, "reported on: a claim is for more")
    }

    /// Two requests that change one job's state, sent at once as a client retrying a request
    /// whose first copy still runs sends them: exactly one passes, because each checks the state
    /// it changes under the store's lock, and the other is refused as the wrong state.
    @Test func twoChangesOfOneJobSentAtOnceAreNeverBothMade() async throws {
        let bench = try JobServiceTests.Bench()
        defer { bench.remove() }
        let service = bench.service
        let output = FileRef(holder: "box", url: URL(fileURLWithPath: "/nowhere.mkv"), secret: "")
        let result = EncodeResult(sizeBytes: 1, streams: [], layoutMatched: true)
        var both: [String] = []
        for round in 0..<300 {
            let id = "race-\(round)"
            try bench.store.insert(Job(id: id, state: .claimed, recipe: "r"))
            // Released together, so neither has finished its check when the other begins.
            let passed = try await withThrowingTaskGroup(of: Bool.self) { group in
                group.addTask { (try? await service.complete(id, output: output, result: result)) != nil }
                group.addTask { (try? await service.fail(id, reason: "gone wrong")) != nil }
                return try await group.reduce(0) { $0 + ($1 ? 1 : 0) }
            }
            if passed != 1 { both.append(id) }
        }
        #expect(both.isEmpty, "a job completed and failed at once: \(both.count) of 300")
        #expect(throws: NoSuchJob.self, "a job that was never made") { try service.cancel("never") }
        try bench.store.insert(Job(id: "waiting", recipe: "r"))
        #expect(try service.cancel("waiting").state == .cancelled, "a job no node holds is cancelled at once")
    }

    /// A progress report that arrives as the operator cancels never writes over the cancel: the
    /// job ends `cancelling`, for the node's next report to learn of.
    @Test func aReportSentAsAJobIsCancelledNeverUndoesTheCancel() async throws {
        let bench = try JobServiceTests.Bench()
        defer { bench.remove() }
        let service = bench.service
        var undone: [String] = []
        for round in 0..<300 {
            let id = "race-\(round)"
            try bench.store.insert(Job(id: id, state: .claimed, recipe: "r"))
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask { _ = try service.cancel(id) }
                group.addTask { _ = try await service.report(id, progress: JobProgress(fraction: 0.5)) }
                try await group.waitForAll()
            }
            if try service.job(id).state != .cancelling { undone.append(id) }
        }
        #expect(undone.isEmpty, "a cancel written over by a report: \(undone.count) of 300")
    }

    @Test func aJobGoesFromResolvedToPlaced() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let service = bench.service

        let resolved = try bench.resolved(copy: try bench.copy())
        #expect(
            resolved.facts.audio.map(\.role) == [.main, .commentary],
            "the feature map decides the role; the title alone would only hint"
        )
        #expect(
            resolved.recipe.decisions.map(\.rule) == ["#4", "lossless-main", "commentary"],
            "an episode's video is copied; a featurette's would be re-encoded"
        )

        let pending = try service.make(from: resolved.id).job
        #expect(pending.state == .pending)
        #expect(pending.recipe == resolved.id)
        #expect(pending.requirements == ["aac", "flac"])
        #expect(pending.attempts.isEmpty && pending.lease == nil && pending.output == nil && pending.failure == nil)
        #expect(pending.id == pending.id.lowercased())
        #expect(bench.recipes.recipe(resolved.id)?.state == .committed, "making the job commits its recipe")
        #expect(try service.all().map(\.id) == [pending.id])

        #expect(
            try await service.claim(node: "box", capabilities: ["flac"]) == nil,
            "a node without aac cannot claim it"
        )
        let claim = try #require(try await service.claim(node: "box", capabilities: ["flac", "aac"]))
        let claimed = claim.job
        #expect(claimed.state == .claimed)
        #expect(claimed.lease?.node == "box")
        #expect(claimed.attempts.count == 1)
        #expect(claim.recipe?.id == resolved.id)
        #expect(claim.segments.map(\.copy.secret) == ["s3cret"], "the claimant is handed the secret it will fetch by")
        #expect(claim.segments.allSatisfy { $0.isWhole }, "a whole source needs no cutting")
        #expect(try await service.claim(node: "other", capabilities: ["flac", "aac"]) == nil, "claimed once")

        #expect(try await service.report(claimed.id, progress: JobProgress(fraction: 0.5)) == .encoding)
        #expect(try service.job(claimed.id).progress?.fraction == 0.5)

        let cancelling = try service.cancel(claimed.id)
        #expect(cancelling.state == .cancelling)
        #expect(
            try await service.report(claimed.id, progress: JobProgress(fraction: 0.6)) == .cancelling,
            "the node learns at its next report"
        )
        let cancelled = try await service.fail(claimed.id, reason: "cancelled")
        #expect(cancelled.state == .cancelled)
        #expect(cancelled.attempts.last?.outcome == "cancelled")
        #expect(try service.cancel(claimed.id) == cancelled, "a cancel sent again is answered with the job")

        let again = try service.retry(claimed.id)
        #expect(again.state == .pending)
        #expect(again.attempts.isEmpty)
        #expect(again.recipe == resolved.id, "the same committed recipe")
        let reclaimed = try #require(try await service.claim(node: "box", capabilities: ["flac", "aac"])).job

        // A finished file on this filesystem: the embedded node's case.
        let output = bench.root.appendingPathComponent("encoded.mkv")
        try Fixture.mediaBytes.write(to: output)
        let encoded = try await service.complete(
            reclaimed.id,
            output: FileRef(holder: "box", url: output, path: output.path, secret: ""),
            result: EncodeResult(streams: ["video h264", "audio flac", "audio aac"], layoutMatched: true)
        )
        #expect(encoded.state == .encoded)
        #expect(encoded.attempts.last?.outcome == "encoded")

        let placed = try await service.place(encoded.id)
        #expect(placed.state == .placed)
        #expect(placed.placement?.destination == "Doctor Who (1963)/01 - Pyramids of Mars/Part Three.mkv")
        #expect(placed.placement?.presentation != nil)
        #expect(!FileManager.default.fileExists(atPath: output.path), "moved into the library")
        let tree = LibraryWalker.walk(bench.library.root)
        let serial = try #require(tree.node(for: Fixture.serial.id))
        #expect(
            serial.sidecar.presentations["part3"]?.first?.tracks == [TrackMapping(feature: "commentary1", audio: 2)],
            "renumbered by the recipe: nothing was dropped, so unchanged"
        )
        #expect(
            serial.sidecar.presentations["part3"]?.first?.chapters == [Chapter(index: 1, title: "Opening")],
            "the binding's chapter names"
        )
        #expect(try bench.index.presentation(placed.placement!.presentation!) != nil, "the index learned of it")
        #expect(throws: WrongState.self) { try service.cancel(placed.id) }
    }

    /// Waits for a trial's fetch, which follows its completion without the node waiting on it.
    /// The body, with the service running beside it as the silo runs it, stopped once the body ends.
    private func running<T>(_ service: JobService, _ body: () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { await service.run() }
            defer { group.cancelAll() }
            return try await body()
        }
    }

    private func settled(_ id: String, in service: JobService, until done: (Job) -> Bool) async throws -> Job {
        for _ in 0..<500 {
            let job = try service.job(id)
            if done(job) { return job }
            try await Task.sleep(for: .milliseconds(10))
        }
        return try service.job(id)
    }

    @Test func aTrialIsKeptApartFromTheLibraryAndNeverPlaced() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let service = bench.service
        let resolved = try bench.resolved(copy: try bench.copy())
        let pending = try service.make(from: resolved.id, trial: true).job
        #expect(pending.trial && pending.state == .pending)
        #expect(bench.recipes.recipe(resolved.id)?.state == .committed, "a trial commits its recipe, as any job does")

        let claimed = try #require(try await service.claim(node: "box", capabilities: ["flac", "aac"])).job
        #expect(claimed.id == pending.id, "claimed as any job is")
        let output = bench.root.appendingPathComponent("trial.mkv")
        try Fixture.mediaBytes.write(to: output)
        let tried = try await running(service) {
            _ = try await service.complete(
                claimed.id,
                output: FileRef(holder: "box", url: output, path: output.path, secret: ""),
                result: EncodeResult(streams: ["video h264", "audio flac", "audio aac"], layoutMatched: true)
            )
            return try await settled(claimed.id, in: service) { $0.state != .encoded }
        }
        #expect(tried.state == .tried)
        let kept = service.trialFile(of: tried)
        #expect(kept.path == bench.config.stateDirectory.appendingPathComponent("trials/\(tried.id).mkv").path)
        #expect(try Data(contentsOf: kept) == Fixture.mediaBytes, "its output in the trial area")
        #expect(!FileManager.default.fileExists(atPath: output.path))
        #expect(
            LibraryWalker.walk(bench.library.root).node(for: Fixture.serial.id) == nil,
            "and nothing in the library"
        )

        await #expect(throws: TrialNeverPlaced.self) { _ = try await service.place(tried.id) }
        #expect(throws: WrongState.self) { try service.cancel(tried.id) }
        #expect(try service.trials().map(\.id) == [tried.id])
        #expect(try bench.checkService.pass() == 0, "the background check never sees a trial")

        try service.deleteTrial(tried.id)
        #expect(!FileManager.default.fileExists(atPath: kept.path))
        #expect(try service.trials().isEmpty)
        #expect(throws: NoSuchJob.self) { try service.job(tried.id) }
        #expect(bench.recipes.recipe(resolved.id)?.state == .committed, "its recipe stays")
        try service.deleteTrial(tried.id)
        #expect(bench.deleted.holds(.trial, tried.id), "a trial deleted again is deleted")
        #expect(throws: NoSuchJob.self, "and one never held is not") { try service.deleteTrial("never") }
    }

    @Test func aTrialWhoseFetchFailsStaysEncodedToBeFetchedAgain() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let service = bench.service
        let job = try service.make(from: try bench.resolved(copy: try bench.copy()).id, trial: true).job
        _ = try #require(try await service.claim(node: "box", capabilities: ["flac", "aac"]))
        // A node that has gone: nothing answers at its address.
        let gone = FileRef(holder: "box", url: URL(string: "http://127.0.0.1:9/files/out.mkv")!, secret: "s")
        let failed = try await running(service) {
            _ = try await service.complete(job.id, output: gone, result: EncodeResult(streams: [], layoutMatched: true))
            return try await settled(job.id, in: service) { $0.failure != nil }
        }
        #expect(
            failed.state == .encoded && failed.failure?.hasPrefix("trial fetch: ") == true,
            "encoded still, the failure recorded"
        )
        #expect(try service.trials().isEmpty)

        let output = bench.root.appendingPathComponent("later.mkv")
        try Fixture.mediaBytes.write(to: output)
        _ = try bench.store.update(job.id) {
            $0.output = FileRef(holder: "embedded", url: output, path: output.path, secret: "")
        }
        let tried = try await service.fetchTrial(job.id)
        #expect(tried.state == .tried && tried.failure == nil, "fetched again when asked")
    }

    /// A trial encoded while the silo was stopped, its output never fetched, is fetched when the
    /// service starts, without anyone asking.
    @Test func aTrialEncodedButNotFetchedIsFetchedWhenTheSiloStarts() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let service = bench.service
        let output = bench.root.appendingPathComponent("waiting.mkv")
        try Fixture.mediaBytes.write(to: output)
        var waiting = Job(id: "waiting", state: .encoded, recipe: "r", trial: true)
        waiting.output = FileRef(holder: "embedded", url: output, path: output.path, secret: "")
        try bench.store.insert(waiting)

        let tried = try await running(service) { try await settled("waiting", in: service) { $0.state != .encoded } }
        #expect(tried.state == .tried)
        #expect(try Data(contentsOf: service.trialFile(of: tried)) == Fixture.mediaBytes)
    }

    /// A fetch the silo's stop cuts short records no failure, since being stopped is not one, and
    /// leaves the trial encoded for the next start, which fetches it.
    @Test(.timeLimit(.minutes(1))) func aTrialFetchCutShortByAStopIsFetchedAtTheNextStart() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let service = bench.service
        let holder = try SilentHolder()
        var waiting = Job(id: "waiting", state: .encoded, recipe: "r", trial: true)
        waiting.output = FileRef(
            holder: "box",
            url: URL(string: "http://127.0.0.1:\(holder.port)/files/out.mkv")!,
            secret: "s"
        )
        try bench.store.insert(waiting)

        try await running(service) {
            while !holder.hasConnection { try await Task.sleep(for: .milliseconds(10)) }
        }
        let stopped = try service.job("waiting")
        #expect(stopped.state == .encoded, "left for the next start")
        #expect(stopped.failure == nil, "a stop is not a failure")

        // The node is back, here as a file on this machine, and the silo starts again.
        let output = bench.root.appendingPathComponent("back.mkv")
        try Fixture.mediaBytes.write(to: output)
        _ = try bench.store.update("waiting") {
            $0.output = FileRef(holder: "embedded", url: output, path: output.path, secret: "")
        }
        let again = bench.restarted()
        let tried = try await running(again) { try await settled("waiting", in: again) { $0.state != .encoded } }
        #expect(tried.state == .tried)
    }

    @Test func aJobIsMadeOnlyFromAResolvedRecipeWhoseSourcesCanBeHad() throws {
        let bench = try Bench()
        defer { bench.remove() }
        let service = bench.service
        #expect(throws: NoSuchRecipe.self) { try service.make(from: "nothing").job }

        let resolved = try bench.resolved(copy: try bench.copy())
        let made = try service.make(from: resolved.id)
        let again = try service.make(from: resolved.id)
        #expect(made.created)
        #expect(!again.created && again.job == made.job, "a request sent again is answered with the job")
        #expect(try service.all().count == 1, "one recipe is run by one job")

        let unheld = try bench.resolved(copy: nil)
        let source = try bench.bindingService.binding(unheld.binding).binding.segments[0].source
        let refusal = #expect(throws: Unrunnable.self) { try service.make(from: unheld.id).job }
        #expect(refusal?.reason == "source \(source) has no copy; no node could fetch it")
        #expect(bench.recipes.recipe(unheld.id)?.state == .resolved, "and the recipe stays resolved")
        #expect(try service.all().count == 1)
    }

    @Test func aClaimPrefersWhatTheNodeHoldsAndHandsOverEachSpan() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let service = bench.service
        let elsewhere = try service.make(from: try bench.resolved(copy: try bench.copy("a.mkv", on: "laptop")).id).job
        let held = try service.make(
            from: try bench.resolved(
                copy: try bench.copy("b.mkv", on: "box"),
                chapters: Binding.ChapterSpan(from: 2, to: 3),
                segments: 2
            ).id
        ).job
        #expect(elsewhere.createdAt <= held.createdAt)

        let claim = try #require(try await service.claim(node: "box", capabilities: ["flac", "aac"]))
        #expect(claim.job.id == held.id, "the job whose every source the node holds, though it is newer")
        #expect(claim.segments.count == 2)
        #expect(claim.segments.map(\.start) == [0.5, 0.5])
        #expect(
            claim.segments.map(\.end) == [1.5, 1.5],
            "chapters two and three: from the second's start to the fourth's"
        )
        #expect(claim.segments.allSatisfy { $0.copy.holder == "box" })
        #expect(claim.chapters?.map(\.start) == [0, 0.5, 1, 1.5], "two chapters, twice")
        #expect(claim.chapters?.map(\.title) == ["Opening", nil, nil, nil], "the first named by the binding")
        #expect(claim.chapters?.last?.end == 2)
        // Reported on, so the node knows it holds the first, and its next claim is for more.
        _ = try await service.report(held.id, progress: JobProgress(fraction: 0.1))
        #expect(
            try await service.claim(node: "box", capabilities: ["flac", "aac"])?.job.id == elsewhere.id,
            "then the oldest"
        )
    }

    @Test func aClaimOfOneWholeSourceCarriesChaptersOnlyWhenTheyAreNamed() async throws {
        for names in [[], [Chapter(index: 1, title: "Opening")]] {
            let bench = try Bench()
            defer { bench.remove() }
            let source = try bench.sources.register(Bench.input, key: Bench.key(), copy: try bench.copy()).source
            let binding = try bench.bindingService.make(
                Binding(
                    library: "main",
                    containers: Bench.containers,
                    item: "part3",
                    chapters: names,
                    segments: [Binding.Segment(source: source.id)]
                )
            ).binding
            let applied = try bench.bindingService.apply(Application(ruleset: "household"), to: binding.id)
            _ = try bench.service.make(from: try #require(applied.recipes.first).id)
            let claim = try #require(try await bench.service.claim(node: "box", capabilities: ["flac", "aac"]))
            #expect(claim.recipe != nil)
            #expect(claim.chapters?.count == (names.isEmpty ? nil : 4), "nothing named, so the file's own are copied")
        }
    }

    @Test func aClaimTitlesTheOutputsTracks() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        func claimed(_ names: [TrackName]) async throws -> [TrackTitle]? {
            let source = try bench.sources.register(Bench.input, key: Bench.key(), copy: try bench.copy()).source
            let binding = try bench.bindingService.make(
                Binding(
                    library: "main",
                    containers: Bench.containers,
                    item: "part3",
                    tracks: [TrackMapping(feature: "commentary1", audio: 2)],
                    names: names,
                    segments: [Binding.Segment(source: source.id)]
                )
            ).binding
            let applied = try bench.bindingService.apply(Application(ruleset: "household"), to: binding.id)
            _ = try bench.service.make(from: try #require(applied.recipes.first).id)
            let claim = try #require(try await bench.service.claim(node: "box", capabilities: ["flac", "aac"]))
            // Reported on, so that the next claim is for the next job.
            _ = try await bench.service.report(claim.job.id, progress: JobProgress(fraction: 0.1))
            return claim.titles
        }
        let main = TrackTitle(kind: .audio, index: 1)
        #expect(
            try await claimed([]) == [main, TrackTitle(kind: .audio, index: 2, title: "Commentary")],
            "the feature's title, from the binding's copy while the library has no such container"
        )

        let folder = try StackTests.placeSerial(in: bench)
        var serial = Fixture.serial
        serial.features[0].title = "Director's Commentary"
        let sidecar = folder.appendingPathComponent(SidecarFile.fileName)
        try SidecarFile.data(settingContainer: serial, in: Data(contentsOf: sidecar)).write(to: sidecar)
        _ = try Indexer.scan(bench.library, into: bench.index)
        #expect(
            try await claimed([]) == [main, TrackTitle(kind: .audio, index: 2, title: "Director's Commentary")],
            "and as the library gives it now, once it has it"
        )
        #expect(
            try await claimed([TrackName(kind: .audio, index: 2, name: "Q&A Commentary")])
                == [main, TrackTitle(kind: .audio, index: 2, title: "Q&A Commentary")],
            "the binding's name before either"
        )
    }

    @Test func aMismatchedLayoutFailsAndALapsedLeaseIsReclaimed() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let service = bench.service
        let job = try service.make(from: try bench.resolved(copy: try bench.copy()).id).job

        let claimed = try #require(try await service.claim(node: "box", capabilities: ["flac", "aac"])).job
        let failed = try await service.complete(
            claimed.id,
            output: FileRef(holder: "box", url: URL(fileURLWithPath: "/x"), secret: ""),
            result: EncodeResult(streams: ["video h264"], layoutMatched: false)
        )
        #expect(failed.state == .failed)
        #expect(failed.failure == "the output's layout is not the recipe's")
        await #expect(throws: WrongState.self) { try await service.place(failed.id) }

        _ = try service.retry(job.id)
        for lost in 1...JobService.attemptsAllowed {
            let held = try #require(try await service.claim(node: "box\(lost)", capabilities: ["flac", "aac"])).job
            // The node vanishes: its lease is put in the past, and the next read reclaims it.
            try bench.store.update(held.id) { $0.lease = Lease(node: "box\(lost)", expiresAt: .distantPast) }
            let after = try service.job(held.id)
            #expect(after.attempts.last?.outcome == "lost")
            #expect(after.state == (lost == JobService.attemptsAllowed ? .failed : .pending))
        }
        #expect(try service.job(job.id).failure == "lost by 3 nodes")
    }
}

/// The worker on the service directly, as the embedded node runs it, with the real tools on a
/// sample the tools make. Skipped where ffmpeg is missing.
@Suite(.enabled(if: FFmpeg.isAvailable && FFprobe.isAvailable, "ffmpeg and ffprobe are needed"))
struct WorkerTests {
    /// Two seconds of video and two audio streams, made by the tools themselves.
    static func sample(_ url: URL, with ffmpeg: FFmpeg) async throws {
        try await ffmpeg.run([
            "-y", "-nostdin", "-hide_banner", "-loglevel", "error",
            "-f", "lavfi", "-i", "testsrc=size=320x240:rate=25:duration=2",
            "-f", "lavfi", "-i", "sine=frequency=440:duration=2",
            "-f", "lavfi", "-i", "sine=frequency=880:duration=2",
            "-map", "0:v", "-map", "1:a", "-map", "2:a", "-metadata:s:a:0", "title=Surround 5.1", "-c:v", "libx264",
            "-pix_fmt", "yuv420p", "-g", "5", "-c:a",
            "flac",
            url.path,
        ])
    }

    static func worker(_ bench: JobServiceTests.Bench, ffmpeg: FFmpeg, ffprobe: FFprobe) -> Worker {
        Worker(
            api: bench.service,
            configuration: Worker.Configuration(
                nodeID: "embedded",
                workFolder: bench.root.appendingPathComponent("work"),
                progressInterval: .milliseconds(100)
            ) { _, file in
                FileRef(holder: "embedded", url: file, path: file.path, secret: "")
            },
            ffmpeg: ffmpeg,
            ffprobe: ffprobe
        )
    }

    @Test func theEmbeddedNodeEncodesAndTheSiloPlaces() async throws {
        let bench = try JobServiceTests.Bench()
        defer { bench.remove() }
        let sample = bench.root.appendingPathComponent("sample.mkv")
        let ffmpeg = try FFmpeg()
        let ffprobe = try FFprobe()
        try await Self.sample(sample, with: ffmpeg)
        let input = InputSpec(probe: try await ffprobe.probe(sample))
        let resolved = try bench.resolved(
            input: input,
            copy: FileRef(holder: "embedded", url: sample, path: sample.path, secret: ""),
            profile: "mobile"
        )
        let job = try bench.service.make(from: resolved.id).job

        let worker = Self.worker(bench, ffmpeg: ffmpeg, ffprobe: ffprobe)
        #expect(try await worker.runOnce() == true)
        #expect(try await worker.runOnce() == false, "nothing left to claim")

        let encoded = try bench.service.job(job.id)
        #expect(encoded.state == .encoded)
        #expect(encoded.result?.streams == ["video h264", "audio flac", "audio aac"])
        #expect(encoded.output?.url.lastPathComponent == "\(job.id).mkv")

        let placed = try await bench.service.place(job.id)
        #expect(placed.state == .placed)
        #expect(placed.placement?.destination == "Doctor Who (1963)/01 - Pyramids of Mars/Part Three - mobile.mkv")
        let probedInPlace = try await ffprobe.probe(
            bench.library.root.appendingPathComponent(placed.placement!.destination)
        )
        #expect(probedInPlace.streams.map(\.codec) == ["h264", "flac", "aac"])
    }

    /// Stopping the worker mid-encode terminates ffmpeg rather than waiting for it, as stopping the
    /// silo stops its embedded node. The ffmpeg here answers for its encoders as the real one does,
    /// then marks that it has started and sleeps for ten minutes.
    @Test(.timeLimit(.minutes(1))) func cancellingTheWorkerCancelsItsEncode() async throws {
        let bench = try JobServiceTests.Bench()
        defer { bench.remove() }
        let real = try FFmpeg()
        let ffprobe = try FFprobe()
        let sample = bench.root.appendingPathComponent("sample.mkv")
        try await Self.sample(sample, with: real)
        let resolved = try bench.resolved(
            input: InputSpec(probe: try await ffprobe.probe(sample)),
            copy: FileRef(holder: "embedded", url: sample, path: sample.path, secret: ""),
            profile: "mobile"
        )
        let job = try bench.service.make(from: resolved.id).job

        let started = bench.root.appendingPathComponent("encoding")
        let slow = bench.root.appendingPathComponent("ffmpeg")
        try """
        #!/bin/sh
        case " $* " in *" -encoders "*) exec '\(real.executable.path)' "$@" ;; esac
        touch '\(started.path)'
        exec sleep 600
        """.write(to: slow, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: slow.path)

        let worker = Self.worker(bench, ffmpeg: try FFmpeg(executable: slow), ffprobe: ffprobe)
        let running = Task { try await worker.runOnce() }
        while !FileManager.default.fileExists(atPath: started.path) {
            try await Task.sleep(for: .milliseconds(20))
        }
        let cancelled = ContinuousClock.now
        running.cancel()
        #expect(try await running.value == true, "the pass held a job")
        #expect(ContinuousClock.now - cancelled < .seconds(10), "the encode was terminated, not waited for")
        let failed = try bench.service.job(job.id)
        #expect(failed.state == .failed)
        #expect(failed.failure == "cancelled", "a stop is a cancel, not ffmpeg's exit status")
    }

    /// A resolved recipe of the two-second sample whose video takes two passes with `libx264`.
    static func twoPassRecipe(
        _ bench: JobServiceTests.Bench,
        ffmpeg: FFmpeg,
        ffprobe: FFprobe
    ) async throws
        -> StoredRecipe
    {
        let rules = #"""
            <ruleset format="1" name="household"><video>\#
            <encode codec="libx264" preset="ultrafast" bitrate="200k" passes="2"/></video>\#
            <audio><copy/></audio><subtitle><copy/></subtitle><output container="mkv"/></ruleset>
            """#
        _ = try bench.rulesets.store(Data(rules.utf8), as: "household", basedOn: 1)
        let sample = bench.root.appendingPathComponent("sample.mkv")
        try await Self.sample(sample, with: ffmpeg)
        return try bench.resolved(
            input: InputSpec(probe: try await ffprobe.probe(sample)),
            copy: FileRef(holder: "embedded", url: sample, path: sample.path, secret: "")
        )
    }

    /// A job of two passes is given only to a node that offers them, which encodes it as one job and
    /// keeps nothing of what the first pass measured.
    @Test func twoPassesAreOneJobOfANodeThatOffersThem() async throws {
        let bench = try JobServiceTests.Bench()
        defer { bench.remove() }
        let ffmpeg = try FFmpeg()
        let ffprobe = try FFprobe()
        let resolved = try await Self.twoPassRecipe(bench, ffmpeg: ffmpeg, ffprobe: ffprobe)
        let job = try bench.service.make(from: resolved.id).job
        #expect(job.requirements == ["libx264", "two-pass"])
        #expect(
            try await bench.service.claim(node: "older", capabilities: try await ffmpeg.encoders()) == nil,
            "a node that offers only its encoders would make it in one pass"
        )

        #expect(try await Self.worker(bench, ffmpeg: ffmpeg, ffprobe: ffprobe).runOnce() == true)
        let encoded = try bench.service.job(job.id)
        #expect(encoded.state == .encoded, "\(encoded.failure ?? "")")
        #expect(encoded.result?.streams == ["video h264", "audio flac", "audio flac"])
        let left = try FileManager.default.contentsOfDirectory(
            atPath: bench.root.appendingPathComponent("work").path
        )
        #expect(!left.contains("\(job.id).passes"))
    }

    /// The source flags its first track, and the second is the better one of the output.
    @Test func theBestAudioTrackIsTheOutputsDefault() async throws {
        let bench = try JobServiceTests.Bench()
        defer { bench.remove() }
        let rules = #"""
            <ruleset format="1" name="household"><video><copy/></video>\#
            <audio><when fact="audio.index" is="1"/><encode codec="aac"/></audio><audio><copy/></audio>\#
            <output container="mkv" defaultAudio="best"/></ruleset>
            """#
        _ = try bench.rulesets.store(Data(rules.utf8), as: "household", basedOn: 1)
        let ffmpeg = try FFmpeg()
        let ffprobe = try FFprobe()
        let sample = bench.root.appendingPathComponent("sample.mkv")
        try await Self.sample(sample, with: ffmpeg)
        let source = try await ffprobe.probe(sample)
        try #require(source.streams(of: .audio).map { $0.dispositions.contains("default") } == [true, false])
        let resolved = try bench.resolved(
            input: InputSpec(probe: source),
            copy: FileRef(holder: "embedded", url: sample, path: sample.path, secret: ""),
            tracks: []
        )
        #expect(resolved.recipe.defaultAudio == 2)
        let job = try bench.service.make(from: resolved.id).job

        #expect(try await Self.worker(bench, ffmpeg: ffmpeg, ffprobe: ffprobe).runOnce() == true)
        let encoded = try bench.service.job(job.id)
        #expect(encoded.state == .encoded, "\(encoded.failure ?? "")")
        #expect(encoded.result?.defaultMatched == true)
        let made = try await ffprobe.probe(try #require(encoded.output?.url))
        #expect(made.streams(of: .audio).map { $0.dispositions.contains("default") } == [false, true])
    }

    /// A cancel in the first pass ends the encode there. The ffmpeg here notes each run, leaves a file
    /// where the statistics go as a first pass does, and sleeps.
    @Test(.timeLimit(.minutes(1))) func aCancelInTheFirstPassStartsNoSecond() async throws {
        let bench = try JobServiceTests.Bench()
        defer { bench.remove() }
        let real = try FFmpeg()
        let ffprobe = try FFprobe()
        let resolved = try await Self.twoPassRecipe(bench, ffmpeg: real, ffprobe: ffprobe)
        let job = try bench.service.make(from: resolved.id).job
        let passes = bench.root.appendingPathComponent("work/\(job.id).passes")
        let runs = bench.root.appendingPathComponent("runs")
        let slow = bench.root.appendingPathComponent("ffmpeg")
        try """
        #!/bin/sh
        case " $* " in *" -encoders "*) exec '\(real.executable.path)' "$@" ;; esac
        touch '\(passes.path)/statistics-0.log'
        echo run >> '\(runs.path)'
        exec sleep 600
        """.write(to: slow, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: slow.path)

        let worker = Self.worker(bench, ffmpeg: try FFmpeg(executable: slow), ffprobe: ffprobe)
        let running = Task { try await worker.runOnce() }
        while !FileManager.default.fileExists(atPath: runs.path) {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(FileManager.default.fileExists(atPath: passes.path))
        running.cancel()
        #expect(try await running.value == true)
        #expect(try bench.service.job(job.id).failure == "cancelled")
        #expect(try String(contentsOf: runs, encoding: .utf8) == "run\n")
        #expect(!FileManager.default.fileExists(atPath: passes.path), "what was measured goes with the job")
    }

    @Test func aSpanOfOneHeldSourceAndAWholeFetchedOneAreEncodedAsOneInput() async throws {
        let bench = try JobServiceTests.Bench()
        defer { bench.remove() }
        let ffmpeg = try FFmpeg()
        let ffprobe = try FFprobe()
        let first = bench.root.appendingPathComponent("disc1.mkv")
        let second = bench.root.appendingPathComponent("disc2.mkv")
        try await Self.sample(first, with: ffmpeg)
        try await Self.sample(second, with: ffmpeg)
        var input = InputSpec(probe: try await ffprobe.probe(first))
        input.chapters = [
            InputSpec.Chapter(index: 1, start: 0, title: "Chapter 01"),
            InputSpec.Chapter(index: 2, start: 1, title: "Chapter 02"),
        ]

        // The first held here, opened by its path; the second served by another node, and fetched.
        let server = try FileServer(host: "127.0.0.1", port: 0, advertisedHost: "127.0.0.1")
        let serving = Task { try await server.run() }
        defer { serving.cancel() }
        var served = server.publish(second, at: "disc2/source")
        served.holder = "elsewhere"
        served.url = URL(string: "http://127.0.0.1:\(try await server.boundPort)/files/disc2/source")!
        let one = try bench.sources.register(
            input,
            key: JobServiceTests.Bench.key(),
            copy: FileRef(holder: "embedded", url: first, path: first.path, secret: "")
        ).source
        let two = try bench.sources.register(input, key: NaturalKey(scheme: "test", value: "two"), copy: served).source
        let binding = try bench.bindingService.make(
            Binding(
                library: "main",
                containers: JobServiceTests.Bench.containers,
                item: "part3",
                chapters: [Chapter(index: 1, title: #"The Tomb = "A; #1 \ B""#)],
                names: [TrackName(kind: .audio, index: 2, name: #"Q&A = "C"; #2"#)],
                segments: [
                    Binding.Segment(source: one.id, chapters: Binding.ChapterSpan(from: 2, to: 2)),
                    Binding.Segment(source: two.id),
                ]
            )
        ).binding
        let resolved = try #require(
            try bench.bindingService.apply(Application(ruleset: "household"), to: binding.id).recipes.first
        )
        #expect(
            resolved.facts.duration.map { abs($0 - 3) < 0.1 } == true,
            "a second of the first and two of the second"
        )
        let job = try bench.service.make(from: resolved.id).job

        #expect(try await Self.worker(bench, ffmpeg: ffmpeg, ffprobe: ffprobe).runOnce() == true)
        let encoded = try bench.service.job(job.id)
        #expect(encoded.state == .encoded, "\(encoded.failure ?? "")")
        let list = try String(contentsOf: bench.root.appendingPathComponent("work/\(job.id).concat"), encoding: .utf8)
        #expect(
            list.hasPrefix("ffconcat version 1.0\nfile '\(first.path)'\ninpoint 1.0\noutpoint "),
            "the span of the first, to its end"
        )
        let fetched = bench.root.appendingPathComponent("work/\(job.id).2.source.mkv")
        #expect(
            try Data(contentsOf: fetched) == Data(contentsOf: second),
            "the second fetched into the work folder by its position"
        )
        #expect(list.hasSuffix("\nfile '\(fetched.path)'\n"), "and joined whole, uncut")
        let output = try #require(encoded.output?.url)
        let probed = try await ffprobe.probe(output)
        let duration = try #require(probed.duration)
        #expect(duration > 2.5 && duration < 3.5, "joined and cut: \(duration) seconds")
        #expect(
            probed.chapters.map(\.title) == [#"The Tomb = "A; #1 \ B""#, "Chapter 01", "Chapter 02"],
            "the span's chapter as the binding names it, then the second source's own"
        )
        #expect(zip(probed.chapters.map(\.start), [0, 1, 2]).allSatisfy { abs($0 - $1) < 0.1 })
        #expect(
            probed.streams(of: .audio).map(\.title) == [nil, #"Q&A = "C"; #2"#],
            "the second track as the binding names it, and nothing left of what the source called the first"
        )
        #expect(encoded.result?.namesMatched == true)
    }

    @Test func twoSegmentsOfOneFetchedSourceAreFetchedOnce() async throws {
        let bench = try JobServiceTests.Bench()
        defer { bench.remove() }
        let ffmpeg = try FFmpeg()
        let ffprobe = try FFprobe()
        let title = bench.root.appendingPathComponent("title.mkv")
        try await Self.sample(title, with: ffmpeg)
        var input = InputSpec(probe: try await ffprobe.probe(title))
        input.chapters = [InputSpec.Chapter(index: 1, start: 0), InputSpec.Chapter(index: 2, start: 1)]

        let server = try FileServer(host: "127.0.0.1", port: 0, advertisedHost: "127.0.0.1")
        let serving = Task { try await server.run() }
        defer { serving.cancel() }
        var served = server.publish(title, at: "title/source")
        served.holder = "elsewhere"
        served.url = URL(string: "http://127.0.0.1:\(try await server.boundPort)/files/title/source")!
        let source = try bench.sources.register(input, key: JobServiceTests.Bench.key(), copy: served).source
        // The second chapter, then the first: one source, two segments.
        let binding = try bench.bindingService.make(
            Binding(
                library: "main",
                containers: JobServiceTests.Bench.containers,
                item: "part3",
                segments: [
                    Binding.Segment(source: source.id, chapters: Binding.ChapterSpan(from: 2, to: 2)),
                    Binding.Segment(source: source.id, chapters: Binding.ChapterSpan(from: 1, to: 1)),
                ]
            )
        ).binding
        let resolved = try #require(
            try bench.bindingService.apply(Application(ruleset: "household"), to: binding.id).recipes.first
        )
        let job = try bench.service.make(from: resolved.id).job

        #expect(try await Self.worker(bench, ffmpeg: ffmpeg, ffprobe: ffprobe).runOnce() == true)
        #expect(try bench.service.job(job.id).state == .encoded)
        let work = bench.root.appendingPathComponent("work")
        let fetched = work.appendingPathComponent("\(job.id).1.source.mkv")
        #expect(
            FileManager.default.fileExists(atPath: fetched.path),
            "fetched once, named for the first segment that needs it"
        )
        #expect(
            !FileManager.default.fileExists(atPath: work.appendingPathComponent("\(job.id).2.source.mkv").path),
            "and not again for the second"
        )
        let list = try String(contentsOf: work.appendingPathComponent("\(job.id).concat"), encoding: .utf8)
        #expect(
            list.components(separatedBy: "file '\(fetched.path)'").count == 3,
            "both segments read the one fetched file"
        )
    }

    /// The silo's side of the claim, answering one claim with no recipe and recording what the node
    /// then says.
    actor NoRecipe: JobsAPI {
        var failures: [String] = []
        private var claimed = false

        func claim(node: String, capabilities: Set<String>) async throws -> Claim? {
            guard !claimed else { return nil }
            claimed = true
            return Claim(job: Job(id: "j1", state: .claimed, recipe: "gone"), recipe: nil, segments: [])
        }
        func report(_ job: String, progress: JobProgress) async throws -> JobState { .encoding }
        func complete(_ job: String, output: FileRef, result: EncodeResult) async throws -> Job {
            Job(id: job, recipe: "gone")
        }
        func fail(_ job: String, reason: String) async throws -> Job {
            failures.append(reason)
            return Job(id: job, state: .failed, recipe: "gone")
        }
    }

    @Test func namesThatDidNotArriveAreReportedAndFailNothing() async throws {
        let probed = ProbedSource(streams: [], chapters: [ProbedChapter(start: 0, title: "Chapter 01")])
        #expect(!ChapterList([OutputChapter(start: 0, title: "The Tomb")]).matches(probed))
        #expect(!ChapterList([]).matches(probed))
        #expect(ChapterList([OutputChapter(start: 0, title: "Chapter 01")]).matches(probed))

        let track = ProbedStream(absoluteIndex: 0, kind: .audio, codec: "flac", title: "Stereo")
        func matched(_ titles: [TrackTitle]?, chapters: [OutputChapter]? = nil) -> Bool? {
            Claim(job: Job(recipe: "r"), recipe: nil, segments: [], chapters: chapters, titles: titles)
                .namesMatch(ProbedSource(streams: [track]))
        }
        #expect(matched(nil) == nil, "nothing carried")
        #expect(matched([TrackTitle(kind: .audio, index: 1, title: "Stereo")]) == true)
        #expect(matched([TrackTitle(kind: .audio, index: 1)]) == false, "a title that was to be removed")
        #expect(matched([TrackTitle(kind: .audio, index: 2)]) == false, "a track that is not there")
        #expect(
            matched([TrackTitle(kind: .audio, index: 1, title: "Stereo")], chapters: [OutputChapter(start: 0)])
                == false,
            "both have to match"
        )

        let bench = try JobServiceTests.Bench()
        defer { bench.remove() }
        let job = try bench.service.make(from: try bench.resolved(copy: try bench.copy()).id).job
        _ = try #require(try await bench.service.claim(node: "box", capabilities: ["flac", "aac"]))
        let done = try await bench.service.complete(
            job.id,
            output: FileRef(holder: "box", url: URL(fileURLWithPath: "/x"), secret: ""),
            result: EncodeResult(streams: [], layoutMatched: true, namesMatched: false, defaultMatched: false)
        )
        #expect(done.state == .encoded)
        #expect(done.result?.namesMatched == false)
        #expect(done.result?.defaultMatched == false, "nor does another default")
    }

    @Test func aClaimWithNoRecipeFailsAtOnce() async throws {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("silo-norecipe-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }
        let api = NoRecipe()
        let worker = Worker(
            api: api,
            configuration: Worker.Configuration(nodeID: "box", workFolder: work) { _, file in
                FileRef(holder: "box", url: file, secret: "")
            },
            ffmpeg: try FFmpeg(),
            ffprobe: try FFprobe()
        )
        #expect(try await worker.runOnce() == true)
        #expect(await api.failures == ["job j1 has no recipe to run"])
        #expect(!FileManager.default.fileExists(atPath: work.path), "nothing is fetched or encoded")
    }
}
