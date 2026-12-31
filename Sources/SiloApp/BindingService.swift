// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import Logging
import SiloKit
import SiloStore
import SmdKit
import SmdSidecar
import Wire

package struct BadBinding: Error {
    package var reason: String
}
package struct NoSuchBinding: Error {}
package struct BadApplication: Error {
    package var reason: String
}
package struct NoSuchRecipe: Error {}
package struct ClosedBranch: Error {
    package var reason: String
}
package struct BadBindingRules: Error {
    package var reason: String
}
package struct CommittedRecipe: Error {
    package var reason: String
}

/// Bindings made, and rulesets applied to them: every check a binding must pass before it is kept,
/// and an application of a ruleset — at a version, for some or all of its outputs — making a
/// resolved recipe for each output. A binding names no ruleset, so applying another, or the same one at a
/// newer version, is the same act made again.
@Singleton
package struct BindingService: Sendable {
    private let settings: SettingsStore
    private let index: Index
    private let rulesets: RulesetStore
    private let sources: SourceStore
    private let bindings: BindingStore
    private let recipes: RecipeStore
    private let staged: BindingRulesStore
    private let stack: RulesStack
    private let libraries: Libraries
    private let checks: CheckSignal
    private let deleted: DeletedStore
    private let logger = Logger(label: "silo.bindings")

    @Inject
    package init(
        settings: SettingsStore,
        index: Index,
        rulesets: RulesetStore,
        sources: SourceStore,
        bindings: BindingStore,
        recipes: RecipeStore,
        staged: BindingRulesStore,
        stack: RulesStack,
        libraries: Libraries,
        checks: CheckSignal,
        deleted: DeletedStore
    ) {
        self.deleted = deleted
        self.staged = staged
        self.stack = stack
        self.libraries = libraries
        self.checks = checks
        self.settings = settings
        self.index = index
        self.rulesets = rulesets
        self.sources = sources
        self.bindings = bindings
        self.recipes = recipes
    }

    /// Checks a binding whole and keeps it, or refuses it, keeping nothing.
    /// A binding that says what one the silo holds says is that binding, and keeps nothing;
    /// `created` says which.
    package func make(_ binding: Binding) throws -> (binding: Binding, created: Bool) {
        _ = try entry(of: binding)
        let made = try bindings.insert(binding)
        if made.created { logger.info("bound \(binding.item) as \(binding.id)") }
        return made
    }

    /// Applies a ruleset to a binding: resolves it once for each output the application makes, and
    /// keeps the recipe of each — or, when any output cannot be resolved, keeps nothing. Every recipe
    /// the binding already has is left as it was, and one of the same facts and recipe as an output
    /// resolves is answered in its place, so an application sent again makes nothing. `created` says
    /// whether any recipe was kept.
    package func apply(_ application: Application, to id: String) throws -> (recipes: [StoredRecipe], created: Bool) {
        guard let binding = bindings.binding(id) else { throw NoSuchBinding() }
        guard
            let name = application.ruleset
                ?? settings.current.libraries.first(where: { $0.id == binding.library })?.ruleset
        else {
            throw BadApplication(
                reason: "the application names no ruleset, and library \(binding.library) has none of its own"
            )
        }
        let branch = application.branch ?? RulesetStore.standard
        if branch != RulesetStore.standard {
            guard let found = try rulesets.branches(of: name).first(where: { $0.name == branch }) else {
                throw BadApplication(reason: "\(name) has no branch \(branch)")
            }
            guard !found.closed else {
                throw ClosedBranch(reason: "\(name)'s branch \(branch) has been promoted, and is closed")
            }
        }
        if let version = application.version, let on = try rulesets.branch(of: name, version: version), on != branch {
            throw BadApplication(reason: "\(name)@\(version) is on \(on), not \(branch)")
        }
        let version = try application.version ?? rulesets.head(of: name, branch: branch)
        guard let version, let ruleset = try rulesets.ruleset(named: name, version: version) else {
            throw BadApplication(reason: "no ruleset \(name)\(application.version.map { "@\($0)" } ?? "")")
        }
        let outputs: [OutputPolicy]
        if let chosen = application.outputs {
            outputs = try chosen.map { choice in
                guard let output = ruleset.outputs.first(where: { $0.profile == choice.profile }) else {
                    throw BadApplication(
                        reason: choice.profile.map { "\(ruleset.name) makes no output for the profile \($0)" }
                            ?? "\(ruleset.name) makes no unqualified output"
                    )
                }
                return output
            }
        } else {
            outputs = ruleset.outputs
        }
        let entry: Entry
        do {
            entry = try self.entry(of: binding)
        } catch let error as BadBinding {
            // A binding was checked when it was made; one that no longer holds — a library removed,
            // say — cannot be resolved, which is the application's failure, not a malformed request.
            throw Unresolvable(reason: error.reason)
        }
        let layers = try stack.layers(of: binding, lineage: entry.lineage)
        let made = try outputs.map { output in
            let facts = SourceFacts(
                input: entry.joined.spec,
                roles: entry.roles,
                kind: entry.kind,
                extra: entry.extra,
                profile: output.profile,
                duration: entry.joined.duration,
                originalLanguage: binding.originalLanguage
            )
            do throws(ResolutionError) {
                let recipe = try RecipeResolver.resolve(facts, with: ruleset, layers: layers, mappings: binding.tracks)
                return StoredRecipe(binding: binding.id, facts: facts, recipe: recipe)
            } catch {
                throw Unresolvable(
                    reason:
                        "\(output.profile.map { "the \($0) output" } ?? "the unqualified output"): \(error.description)"
                )
            }
        }
        let held = try recipes.insertUnlessHeld(made)
        let kept = held.filter(\.created).count
        logger.info("applied \(RulesetRef(ruleset)) to \(binding.id): \(kept) of \(made.count) recipes made")
        return (held.map(\.recipe), kept > 0)
    }

    package func binding(_ id: String) throws -> (binding: Binding, recipes: [StoredRecipe]) {
        guard let binding = bindings.binding(id) else { throw NoSuchBinding() }
        return (binding, recipes.recipes(of: id))
    }

    // MARK: - A binding's own rules

    /// Stores a binding's next version of its rules, making it the version in force: in the library,
    /// the file and then the item's reference, once the binding's first presentation is placed; in
    /// the silo's staging before that. A document whose bytes are the version in force's is that
    /// version, and stores nothing, so rules put again are answered as the first put was. Changes no
    /// recipe.
    package func setRules(_ document: Data, of id: String) async throws -> Int {
        guard let binding = bindings.binding(id) else { throw NoSuchBinding() }
        do {
            _ = try RulesetFile.layerRules(from: document)
        } catch {
            throw BadBindingRules(reason: "\(error)")
        }
        let inForce = try rules(of: id)
        if let active = inForce.active, inForce.document == document { return active }
        let lineage = try binding.containers.map { try ContainerFile.container(from: Data($0.utf8)) }
        guard let home = try stack.home(of: binding, lineage: lineage), home.placed else {
            let version = try staged.store(document, for: id)
            logger.info("staged version \(version) of \(id)'s rules")
            checks.request()
            return version
        }
        let reference = home.reference ?? SidecarRules(path: "rules/bindings/\(id)", activeVersion: 1)
        let versions = home.folder.appendingPathComponent(reference.path, isDirectory: true)
        try FileManager.default.createDirectory(at: versions, withIntermediateDirectories: true)
        var version = max(home.reference?.activeVersion ?? 0, staged.versions(of: id).last ?? 0) + 1
        while FileManager.default.fileExists(
            atPath: home.folder.appendingPathComponent(reference.file(version: version)).path
        ) {
            version += 1
        }
        try document.write(to: home.folder.appendingPathComponent(reference.file(version: version)), options: .atomic)
        let moved = SidecarRules(path: reference.path, activeVersion: version)
        try SidecarFile.data(settingRules: moved, binding: id, item: binding.item, in: Data(contentsOf: home.sidecar))
            .write(to: home.sidecar, options: .atomic)
        if let container = lineage.last { try await libraries.refresh(container.id, in: home.library) }
        logger.info("wrote version \(version) of \(id)'s rules beside \(home.sidecar.path)")
        checks.request()
        return version
    }

    /// A binding's rules: the version in force and its document, and every version there is.
    package func rules(of id: String) throws -> (active: Int?, document: Data?, versions: [Int]) {
        guard let binding = bindings.binding(id) else { throw NoSuchBinding() }
        let lineage = try binding.containers.map { try ContainerFile.container(from: Data($0.utf8)) }
        if let home = try stack.home(of: binding, lineage: lineage), home.placed {
            guard let reference = home.reference else { return (nil, nil, []) }
            let folder = home.folder.appendingPathComponent(reference.path, isDirectory: true)
            let files =
                (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            let versions = files.compactMap {
                $0.pathExtension == "xml" ? Int($0.deletingPathExtension().lastPathComponent) : nil
            }.sorted()
            return (
                reference.activeVersion,
                try? Data(contentsOf: home.folder.appendingPathComponent(reference.activeFile)), versions
            )
        }
        let versions = staged.versions(of: id)
        return (
            versions.last, versions.last.flatMap { try? Data(contentsOf: staged.file(of: id, version: $0)) }, versions
        )
    }

    // MARK: - Checking

    /// What a binding knows of its entry, once it is checked: the item's kind, whether it is an
    /// extra, the role each mapped audio stream takes from its feature, and the segments joined.
    private struct Entry {
        var kind: EntryType?
        /// Whether the container holds the item in its extras rather than a sequence: where it is
        /// filed, whatever its kind, by the same test placement files it under `extras/`.
        var extra: Bool
        var roles: [Int: AudioRole]
        var joined: JoinedMedia
        /// The item's container and every one above it, root first.
        var lineage: [SmdKit.Container]
    }

    private func entry(of binding: Binding, lineage given: [SmdKit.Container]? = nil) throws -> Entry {
        guard libraries.library(binding.library) != nil else {
            throw BadBinding(reason: "no library \(binding.library)")
        }
        let lineage: [SmdKit.Container]
        if let given {
            lineage = given
        } else {
            do {
                lineage = try binding.containers.map { try ContainerFile.container(from: Data($0.utf8)) }
            } catch {
                throw BadBinding(reason: "a container document cannot be read: \(error.localizedDescription)")
            }
        }
        guard let target = lineage.last else { throw BadBinding(reason: "a binding needs the item's container") }
        let inSequence = target.sequences.flatMap(\.items).first { $0.id?.value == binding.item }
        guard let item = inSequence ?? target.extras.first(where: { $0.id?.value == binding.item }) else {
            throw BadBinding(reason: "\(target.displayTitle) has no item \(binding.item)")
        }
        if let alternative = binding.alternative, !target.alternatives.contains(where: { $0.id == alternative }) {
            throw BadBinding(reason: "\(target.displayTitle) has no alternative \(alternative)")
        }

        var specs: [String: InputSpec] = [:]
        for segment in binding.segments {
            if let source = sources.source(segment.source) { specs[source.id] = source.input }
        }
        let joined: JoinedMedia
        do {
            joined = try JoinedMedia(binding.segments, specs: specs)
            try joined.check(binding.chapters)
            try joined.check(binding.names)
        } catch {
            throw BadBinding(reason: error.description)
        }

        let audioStreams = joined.spec.streams.filter { $0.kind == .audio }.count
        let subtitleStreams = joined.spec.streams.filter { $0.kind == .subtitle }.count
        var roles: [Int: AudioRole] = [:]
        for track in binding.tracks {
            guard let feature = target.features.first(where: { $0.id == track.feature }) else {
                throw BadBinding(reason: "\(target.displayTitle) has no feature \(track.feature)")
            }
            if let audio = track.audio {
                guard audio >= 1, audio <= audioStreams else {
                    throw BadBinding(
                        reason:
                            "feature \(track.feature) is mapped to audio \(audio), which the joined media does not have"
                    )
                }
                roles[audio] =
                    switch feature.type {
                    case .commentary: .commentary
                    case .isolatedMusic: .isolatedMusic
                    default: .other
                    }
            }
            if let subtitle = track.subtitle, subtitle < 1 || subtitle > subtitleStreams {
                throw BadBinding(
                    reason:
                        "feature \(track.feature) is mapped to subtitle \(subtitle), which the joined media does not have"
                )
            }
        }
        return Entry(kind: item.type, extra: inSequence == nil, roles: roles, joined: joined, lineage: lineage)
    }
}

extension BindingService {
    /// Discards a resolved recipe. One the silo discarded, as its record of what it deleted holds, is
    /// discarded already.
    package func discard(_ id: String) throws {
        do {
            guard try recipes.discard(id) != nil else {
                guard deleted.holds(.recipe, id) else { throw NoSuchRecipe() }
                return
            }
        } catch let error as RecipeStoreError {
            throw CommittedRecipe(reason: error.description)
        }
        do { try deleted.record(.recipe, id) } catch {
            logger.warning("recipe \(id) is not on the deleted record: \(error)")
        }
    }

    /// The facts a binding gives one output, its item read from the lineage given rather than the
    /// containers the binding was made with: the background check's, with the lineage as the
    /// library holds it now. Refused with `BadBinding` when the lineage no longer holds the binding.
    package func facts(of binding: Binding, in lineage: [SmdKit.Container], profile: String?) throws -> SourceFacts {
        let entry = try entry(of: binding, lineage: lineage)
        return SourceFacts(
            input: entry.joined.spec,
            roles: entry.roles,
            kind: entry.kind,
            extra: entry.extra,
            profile: profile,
            duration: entry.joined.duration,
            originalLanguage: binding.originalLanguage
        )
    }
}

extension BadBinding {
    /// The original language a request gives, refused as an input spec's languages are.
    static func originalLanguage(_ text: String?) throws(BadBinding) -> LanguageTag? {
        guard let text else { return nil }
        do { return try LanguageTag(canonical: text) } catch {
            throw BadBinding(reason: "originalLanguage: \(error.description)")
        }
    }
}
