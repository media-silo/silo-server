// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloAPI
import SiloClient
import SiloKit
import SiloLibrary
import SiloStore
import SmdKit
import SmdSidecar
import Testing

@testable import SiloApp

/// The background check: each placed presentation resolved again through the rules in force, and
/// what that found recorded; out of date about decisions, not versions.
struct CheckTests {
    typealias Bench = JobServiceTests.Bench

    /// The household ruleset with its commentaries at 96k.
    static let speech96k = Bench.household.replacingOccurrences(of: #"bitrate="160k""#, with: #"bitrate="96k""#)

    /// A film of its own, at the library's root: a lineage that holds none of the serial's rules.
    static let film: Container = {
        var film = Container(id: ContainerID("00000000000000f1")!, type: .movie, title: Title("The Brain of Morbius")!)
        film.sequences = [
            Sequence(id: "feature", items: [.leaf(Entry.Leaf(id: ItemID("feature")!, type: .movie, title: "Feature"))])
        ]
        return film
    }()

    /// Binds an item to a source of its own, applies the household ruleset's unqualified output as
    /// `application` says, and places a job made from its recipe. Answers the job.
    @discardableResult
    static func placed(
        _ bench: Bench,
        item: String = "part3",
        containers: [String] = Bench.containers,
        application: Application = Application(ruleset: "household"),
        profile: String? = nil,
        name: String = UUID().uuidString
    ) async throws -> Job {
        let source = try bench.sources.register(
            Bench.input,
            key: JobServiceTests.Bench.key(),
            copy: try bench.copy("\(name).mkv")
        ).source
        // Audio 2 is the serial's commentary; a film has no such feature.
        let tracks = containers == Bench.containers ? [TrackMapping(feature: "commentary1", audio: 2)] : []
        let binding = try bench.bindingService.make(
            Binding(
                library: "main",
                containers: containers,
                item: item,
                tracks: tracks,
                segments: [Binding.Segment(source: source.id)]
            )
        ).binding
        var unqualified = application
        unqualified.outputs = [Application.OutputChoice(profile: profile)]
        let resolved = try #require(try bench.bindingService.apply(unqualified, to: binding.id).recipes.first)
        let job = try bench.service.make(from: resolved.id).job
        _ = try #require(try await bench.service.claim(node: "box", capabilities: Set(job.requirements)))
        let output = bench.root.appendingPathComponent("encoded-\(name).mkv")
        try Fixture.mediaBytes.write(to: output)
        _ = try await bench.service.complete(
            job.id,
            output: FileRef(holder: "box", url: output, path: output.path, secret: ""),
            result: EncodeResult(streams: [], layoutMatched: true)
        )
        return try await bench.service.place(job.id)
    }

    /// The check run as the silo runs it: a pass at start, and another when the signal asks for one,
    /// as placing a presentation does.
    @Test func theRunningCheckPassesAtStartAndWhenAsked() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let before = try await Self.placed(bench)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { await bench.checkService.run() }
            defer { group.cancelAll() }
            #expect(await Self.checked(before.id, in: bench), "the pass at start")
            let after = try await Self.placed(bench, item: "part2")
            #expect(await Self.checked(after.id, in: bench), "the pass its placing asked for")
        }
    }

    /// A pass that fails, here because one presentation's record cannot be written, is logged, and the
    /// running check carries on: the next request gets a pass of its own, and that pass checks the
    /// presentation the failed one could not record, since a record not written is not held.
    @Test func aPassThatFailsLeavesTheCheckRunning() async throws {
        let bench = try Bench(checksOnDisk: true)
        defer { bench.remove() }
        let folder = Bench.checksFolder(in: bench.root)
        let first = try await Self.placed(bench)
        let blocked = try await Self.placed(bench, item: "part2")
        // A folder where the record's file would go, which no write of a file replaces.
        let obstacle = Self.file(of: blocked.id, in: folder)
        try FileManager.default.createDirectory(at: obstacle, withIntermediateDirectories: true)
        try Data().write(to: obstacle.appendingPathComponent("held"))
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { await bench.checkService.run() }
            defer { group.cancelAll() }
            #expect(await Self.onDisk(first.id, in: folder), "the pass at start, which goes on to the blocked one")
            #expect(bench.checks.check(of: blocked.id) == nil, "a record that could not be written")
            try FileManager.default.removeItem(at: obstacle)
            let after = try await Self.placed(bench, item: "part1")
            #expect(await Self.onDisk(after.id, in: folder), "the pass its placing asked for")
            #expect(await Self.onDisk(blocked.id, in: folder), "which checks what the failed pass left")
        }
    }

    private static func file(of job: String, in folder: URL) -> URL { folder.appendingPathComponent("\(job).json") }

    /// Whether a presentation's job gets a check record written within five seconds.
    private static func onDisk(_ job: String, in folder: URL) async -> Bool {
        for _ in 0..<500 {
            if FileManager.default.fileExists(atPath: file(of: job, in: folder).path) { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    /// Whether a presentation's job gets a check record within five seconds.
    private static func checked(_ job: String, in bench: Bench) async -> Bool {
        for _ in 0..<500 {
            if bench.checks.check(of: job) != nil { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    /// Edits the serial in the library's index and on disk, as the container route does.
    private static func editSerial(_ bench: Bench, _ change: (inout Container) -> Void) async throws {
        let library = try #require(bench.libraries.library("main"))
        let row = try #require(try bench.index.container(Fixture.serial.id, in: "main"))
        var serial = try #require(try bench.index.sidecar(Fixture.serial.id, in: "main")).container
        change(&serial)
        let outcome = try await ContainerEditor.edit(
            Fixture.serial.id,
            in: library,
            document: String(decoding: ContainerFile.data(for: serial), as: UTF8.self),
            basedOn: row.digest,
            dryRun: false,
            libraries: bench.libraries,
            index: bench.index
        )
        #expect(outcome.applied)
    }

    /// The item is read from its container as the library holds it now, not as it was when the
    /// recipe was committed: a feature retyped moves its audio from one rule to another, and the
    /// check says what moved.
    @Test func aContainerEditThatChangesADecisionLeavesThePresentationOutOfDate() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let job = try await Self.placed(bench)
        #expect(try bench.checkService.pass() == 1)
        #expect(bench.checks.check(of: job.id)?.outcome == .current)

        try await Self.editSerial(bench) { $0.features[0].type = .isolatedMusic }
        #expect(try bench.checkService.pass() == 1, "the stack is as it was, but the item is not")
        let check = try #require(bench.checks.check(of: job.id))
        #expect(check.outcome == .outOfDate)
        #expect(check.changes.map(\.index) == [2], "the commentary, now isolated music, is lossless and kept so")
        #expect(check.reason == "audio 2 role: commentary → isolatedMusic")
        #expect(try bench.checkService.pass() == 0, "and nothing is checked twice")
    }

    /// An edit of a container asks the running check for a pass, as a walk that read something does.
    @Test func aContainerEditAsksTheRunningCheckForAPass() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let job = try await Self.placed(bench)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { await bench.checkService.run() }
            defer { group.cancelAll() }
            #expect(await Self.checked(job.id, in: bench))
            try await Self.editSerial(bench) { $0.features[0].type = .isolatedMusic }
            var outcome = bench.checks.check(of: job.id)?.outcome
            for _ in 0..<500 where outcome != .outOfDate {
                try await Task.sleep(for: .milliseconds(10))
                outcome = bench.checks.check(of: job.id)?.outcome
            }
            #expect(outcome == .outOfDate, "checked again without anything else asking")
        }
    }

    /// A change the rules decide nothing by is read, and leaves the presentation current, saying
    /// nothing of it.
    @Test func aContainerEditTheRulesDoNotReadLeavesThePresentationCurrent() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let job = try await Self.placed(bench)
        _ = try bench.checkService.pass()

        try await Self.editSerial(bench) { serial in
            serial.sequences[0].items[2] = .leaf(
                Entry.Leaf(id: ItemID("part3")!, type: .featurette, title: "Part Three")
            )
        }
        #expect(try bench.checkService.pass() == 1)
        let check = try #require(bench.checks.check(of: job.id))
        #expect(check.outcome == .current && check.reason == nil)
        #expect(check.item?.kind == .featurette, "read as it is now")
        #expect(try bench.checkService.pass() == 0)
    }

    /// An item its container no longer holds makes no recipe, so its presentation is recorded
    /// unresolvable, saying so.
    @Test func anItemGoneFromItsContainerIsUnresolvable() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let job = try await Self.placed(bench)
        _ = try bench.checkService.pass()

        // The container route refuses to take away an item with presentations, so only a sidecar
        // edited by hand, and read by a walk, can do this.
        let library = try #require(bench.libraries.library("main"))
        let row = try #require(try bench.index.container(Fixture.serial.id, in: "main"))
        let file = library.root.appendingPathComponent(row.folder).appendingPathComponent("container.smd")
        var serial = try #require(try bench.index.sidecar(Fixture.serial.id, in: "main")).container
        serial.sequences[0].items.removeLast()
        try SidecarFile.data(settingContainer: serial, in: try Data(contentsOf: file)).write(to: file)
        try await bench.libraries.walk(library)
        #expect(try bench.checkService.pass() == 1)
        let check = try #require(bench.checks.check(of: job.id))
        #expect(check.outcome == .unresolvable)
        #expect(check.reason == "Pyramids of Mars has no item part3")
        #expect(try bench.checkService.pass() == 0, "and is not checked again until something changes")
    }

    /// The item's container taken out of the library, and the library walked: there is no longer an
    /// item to read the facts of.
    @Test func anItemsContainerGoneFromTheLibraryLeavesItsPresentationUnresolvable() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let job = try await Self.placed(bench)
        _ = try bench.checkService.pass()
        let library = try #require(bench.libraries.library("main"))
        let row = try #require(try bench.index.container(Fixture.serial.id, in: "main"))
        try FileManager.default.removeItem(at: library.root.appendingPathComponent(row.folder))
        try await bench.libraries.walk(library)
        #expect(try bench.checkService.pass() == 1)
        let check = try #require(bench.checks.check(of: job.id))
        #expect(check.outcome == .unresolvable)
        #expect(check.reason == "Pyramids of Mars is no longer in the library")
        #expect(try bench.checkService.pass() == 0, "and is not checked again until something changes")
    }

    /// The item's container moved to the library's root, and the container it was below deleted: the
    /// binding still names that container, which the walk keeps as missing and which no longer decides
    /// any of the item's facts, so the check reads it as the binding recorded it, and nothing moves.
    @Test func aContainerAboveTheItemGoneFromTheLibraryChangesNothing() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let job = try await Self.placed(bench)
        _ = try bench.checkService.pass()
        let library = try #require(bench.libraries.library("main"))
        let series = try #require(try bench.index.container(Fixture.series.id, in: "main"))
        let serial = try #require(try bench.index.container(Fixture.serial.id, in: "main"))
        let moved = library.root.appendingPathComponent(serial.folder)
        try FileManager.default.moveItem(
            at: moved,
            to: library.root.appendingPathComponent(moved.lastPathComponent)
        )
        try FileManager.default.removeItem(at: library.root.appendingPathComponent(series.folder))
        try await bench.libraries.walk(library)
        #expect(try bench.index.missing(Fixture.series.id, in: "main")?.reason == "gone")
        #expect(try bench.index.sidecar(Fixture.serial.id, in: "main") != nil)
        #expect(try bench.checkService.pass() == 0)
        #expect(bench.checks.check(of: job.id)?.outcome == .current)
    }

    /// A version of the rules in force that leaves a stream undecided: the check records the
    /// resolver's reason, with the item it read, so the next pass does not check it again.
    @Test func aStreamTheRulesNoLongerDecideLeavesThePresentationUnresolvable() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let job = try await Self.placed(bench)
        _ = try bench.checkService.pass()
        let undecided = Bench.household.replacingOccurrences(of: "<video><copy/></video>", with: "")
        #expect(undecided != Bench.household)
        _ = try bench.rulesets.store(Data(undecided.utf8), as: "household", basedOn: 1)
        #expect(try bench.checkService.pass() == 1)
        let check = try #require(bench.checks.check(of: job.id))
        #expect(check.outcome == .unresolvable)
        #expect(check.reason == "no rule decides video 1 (h264 320x240)")
        #expect(check.item != nil)
        #expect(try bench.checkService.pass() == 0, "and is not checked again until something changes")
    }

    /// A version of the rules in force that no longer makes the presentation's output profile.
    @Test func anOutputTheRulesNoLongerMakeLeavesThePresentationUnresolvable() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let job = try await Self.placed(bench, profile: "mobile")
        _ = try bench.checkService.pass()
        #expect(bench.checks.check(of: job.id)?.outcome == .current)
        _ = try bench.rulesets.store(Data(Fixture.household.utf8), as: "household", basedOn: 1)
        #expect(try bench.checkService.pass() == 1)
        let check = try #require(bench.checks.check(of: job.id))
        #expect(check.outcome == .unresolvable)
        #expect(check.reason == "the rules make no mobile output")
        #expect(check.item != nil)
        #expect(try bench.checkService.pass() == 0, "and is not checked again until something changes")
    }

    /// The stream chosen is compared, and not whether the output asks for a choice.
    @Test func anotherDefaultAudioLeavesThePresentationOutOfDate() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let before = try await Self.placed(bench)
        let asking = Bench.household.replacingOccurrences(
            of: #"<output container="mkv"/>"#,
            with: #"<output container="mkv" defaultAudio="best"/>"#
        )
        #expect(asking != Bench.household)
        _ = try bench.rulesets.store(Data(asking.utf8), as: "household", basedOn: 1)
        let after = try await Self.placed(bench, item: "part2")
        _ = try bench.checkService.pass()
        let check = try #require(bench.checks.check(of: before.id))
        #expect(check.outcome == .outOfDate)
        #expect(check.reason == "default audio: source → 1")
        #expect(check.changes.isEmpty)
        #expect(bench.checks.check(of: after.id)?.outcome == .current, "the same choice")

        _ = try bench.rulesets.store(Data(Bench.household.utf8), as: "household", basedOn: 2)
        #expect(try bench.checkService.pass() == 2)
        #expect(bench.checks.check(of: after.id)?.outcome == .current, "an output that no longer asks")
    }

    /// Each fact from the lineage that moved, a line each, with `none` for one the item did not have.
    @Test func whatMovedInAnItemIsSaidALineEach() {
        let was = CheckedItem(kind: .featurette, extra: false, roles: [.main, .commentary])
        #expect(was.moves(to: was).isEmpty)
        #expect(
            was.moves(to: CheckedItem(kind: .trailer, extra: true, roles: [.main, .isolatedMusic])) == [
                "kind: featurette → trailer", "extra: false → true", "audio 2 role: commentary → isolatedMusic",
            ]
        )
        #expect(
            was.moves(to: CheckedItem(kind: nil, extra: nil, roles: [.main, .commentary])) == [
                "kind: featurette → none", "extra: false → none",
            ]
        )
    }

    @Test func aPromotionThatChangesADecisionLeavesThePresentationOutOfDate() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let job = try await Self.placed(bench)
        #expect(try bench.checkService.pass() == 1)
        #expect(bench.checks.check(of: job.id)?.outcome == .current, "checked against the rules that made it")
        #expect(bench.checks.check(of: job.id)?.checkedAgainst.ruleset == RulesetRef(name: "household", version: 1))

        _ = try bench.rulesets.startBranch("speech-96k", of: "household", from: 1)
        _ = try bench.rulesets.store(Data(Self.speech96k.utf8), as: "household", branch: "speech-96k", basedOn: 1)
        let impact = try bench.checkService.impact(of: "speech-96k", of: "household")
        #expect(impact.map(\.recipe.id) == [job.recipe], "what promotion would change, before it does")
        #expect(try bench.checkService.pass() == 0, "a store on a branch changes no stack in force")

        #expect(try bench.rulesets.promote("speech-96k", of: "household").version == 3)
        #expect(try bench.checkService.pass() == 1)
        let check = try #require(bench.checks.check(of: job.id))
        #expect(check.outcome == .outOfDate)
        #expect(check.checkedAgainst.ruleset == RulesetRef(name: "household", version: 3))
        #expect(
            check.changes == [
                StreamChange(
                    kind: .audio,
                    index: 2,
                    was: .encode(EncodeSettings(codec: "aac", bitrate: "160k", channels: 2)),
                    now: .encode(EncodeSettings(codec: "aac", bitrate: "96k", channels: 2))
                )
            ],
            "the commentary, from 160k to 96k"
        )
        let report = try bench.checkService.report(library: "main")
        #expect(report.outOfDate.map(\.recipe.id) == impact.map(\.recipe.id), "the impact was the outcome")
        #expect(report.pending == 0)
        #expect(report.outOfDate.first?.sources.first?.copies.count == 1, "with its sources and their copies")
        #expect(try bench.checkService.pass() == 0, "and nothing is checked twice")
    }

    @Test func aPromotionThatChangesNothingForAPresentationLeavesItCurrent() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        _ = try bench.rulesets.startBranch("speech-96k", of: "household", from: 1)
        _ = try bench.rulesets.store(Data(Self.speech96k.utf8), as: "household", branch: "speech-96k", basedOn: 1)
        let job = try await Self.placed(bench, application: Application(ruleset: "household", branch: "speech-96k"))
        _ = try bench.checkService.pass()
        _ = try bench.rulesets.promote("speech-96k", of: "household")
        #expect(
            try bench.checkService.pass() == 1,
            "the branch is promoted, so its presentations meet the standard's head"
        )
        let check = try #require(bench.checks.check(of: job.id))
        #expect(check.outcome == .current)
        #expect(
            check.checkedAgainst.ruleset == RulesetRef(name: "household", version: 3),
            "made by version 2, checked against version 3"
        )
    }

    @Test func aContainersRulesReachThePresentationsBelowItAndNoOthers() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let folder = try StackTests.placeSerial(in: bench)
        let below = try await Self.placed(bench, name: "below")
        let elsewhere = try await Self.placed(
            bench,
            item: "feature",
            containers: [String(decoding: ContainerFile.data(for: Self.film), as: UTF8.self)],
            name: "elsewhere"
        )
        #expect(try bench.checkService.pass() == 2)
        let before = try #require(bench.checks.check(of: elsewhere.id))

        try StackTests.serialRules(#"<rules><audio><copy/></audio></rules>"#, version: 1, in: folder, bench: bench)
        #expect(try bench.checkService.pass() == 1, "only the presentation below the serial")
        #expect(bench.checks.check(of: below.id)?.outcome == .outOfDate)
        #expect(
            bench.checks.check(of: below.id)?.checkedAgainst.layers.map(\.subject) == [
                .container(Fixture.serial.id.value)
            ]
        )
        #expect(bench.checks.check(of: elsewhere.id) == before, "and the film's check is as it was")
        #expect(
            try bench.checkService.report(library: "main").placedWithoutJob == 1,
            "the serial's part one was placed by hand"
        )
    }

    @Test func aPersonsDecisionStandsWhenTheRulesBeneathItChange() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let source = try bench.sources.register(Bench.input, key: JobServiceTests.Bench.key(), copy: try bench.copy())
            .source
        let binding = try bench.bindingService.make(
            Binding(
                library: "main",
                containers: Bench.containers,
                item: "part3",
                tracks: [TrackMapping(feature: "commentary1", audio: 2)],
                segments: [Binding.Segment(source: source.id)]
            )
        ).binding
        _ = try await bench.bindingService.setRules(
            Data(#"<rules><audio><when fact="audio.index" is="2"/><copy/></audio></rules>"#.utf8),
            of: binding.id
        )
        let resolved = try #require(
            try bench.bindingService.apply(
                Application(ruleset: "household", outputs: [Application.OutputChoice()]),
                to: binding.id
            ).recipes.first
        )
        let job = try bench.service.make(from: resolved.id).job
        _ = try await bench.service.claim(node: "box", capabilities: Set(job.requirements))
        let output = bench.root.appendingPathComponent("encoded.mkv")
        try Fixture.mediaBytes.write(to: output)
        _ = try await bench.service.complete(
            job.id,
            output: FileRef(holder: "box", url: output, path: output.path, secret: ""),
            result: EncodeResult(streams: [], layoutMatched: true)
        )
        _ = try await bench.service.place(job.id)
        _ = try bench.checkService.pass()

        #expect(
            resolved.recipe.audio[1].layer == .layer(.binding(binding.id)),
            "the commentary is the binding's rule's to decide"
        )
        _ = try bench.rulesets.store(Data(Self.speech96k.utf8), as: "household", basedOn: 1)
        #expect(try bench.checkService.pass() == 1)
        #expect(
            bench.checks.check(of: job.id)?.outcome == .current,
            "and still decided so, whatever the ruleset says of commentaries"
        )
    }

    @Test func aCheckStoppedHalfWayResumesWithWhatIsLeft() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        for item in ["part1", "part2", "part3"] { try await Self.placed(bench, item: item, name: item) }
        _ = try bench.checkService.pass()
        _ = try bench.rulesets.store(Data(Self.speech96k.utf8), as: "household", basedOn: 1)

        var checked = 0
        #expect(
            try bench.checkService.pass(stop: {
                defer { checked += 1 }
                return checked == 1
            }) == 1,
            "stopped after one"
        )
        #expect(try bench.checkService.report(library: "main").pending == 2)
        #expect(try bench.checkService.pass() == 2, "the rest, and not the one already done")
        #expect(try bench.checkService.report(library: "main").pending == 0)
        #expect(try bench.checkService.report(library: "main").outOfDate.count == 3)
    }

    @Test func aDraftsImpactIsWhatTheCheckFindsOnceItIsInForce() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let changed = try await Self.placed(bench, name: "changed")
        _ = try await Self.placed(
            bench,
            item: "feature",
            containers: [String(decoding: ContainerFile.data(for: Self.film), as: UTF8.self)],
            name: "unchanged"
        )
        _ = try bench.checkService.pass()

        let draft = try bench.rulesets.read(Data(Self.speech96k.utf8), as: "household")
        let impact = try bench.checkService.impact(ofDraft: draft, basedOn: 1, of: "household")
        #expect(impact.map(\.recipe.id) == [changed.recipe], "the film has no commentary for the draft to change")
        #expect(impact.first?.check.changes.map(\.index) == [2])
        #expect(try bench.rulesets.versions(of: "household") == [1], "and nothing is stored")
        #expect(throws: NoSuchRuleset.self) {
            try bench.checkService.impact(ofDraft: draft, basedOn: 9, of: "household")
        }

        _ = try bench.rulesets.store(Data(Self.speech96k.utf8), as: "household", basedOn: 1)
        #expect(try bench.checkService.pass() == 2)
        let report = try bench.checkService.report(library: "main")
        #expect(report.outOfDate.map(\.recipe.id) == impact.map(\.recipe.id), "the impact was the outcome")
        #expect(report.outOfDate.first?.check.changes == impact.first?.check.changes)

        // As the console reads it: the route's rendering decodes into SiloClient's own type whole.
        let wire = try JSONEncoder().encode(try Mapping.outOfDate(try #require(report.outOfDate.first)))
        let read = try SiloClient.decoder.decode(SiloClient.OutOfDatePresentation.self, from: wire)
        #expect(read.recipe == changed.recipe && read.outcome == .outOfDate)
        #expect(read.changes == report.outOfDate.first?.check.changes)
        #expect(read.madeBy.ruleset == RulesetRef(name: "household", version: 1))
        #expect(read.checkedAgainst.ruleset == RulesetRef(name: "household", version: 2))
        #expect(read.everySourceHasACopyOnTheWire)
    }

    @Test func eachVersionReportsThePresentationsItMade() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        for item in ["part1", "part2", "part3"] { try await Self.placed(bench, item: item, name: item) }
        _ = try bench.rulesets.store(Data(Self.speech96k.utf8), as: "household", basedOn: 1)
        #expect(bench.checkService.made(by: "household") == [1: 3])

        let summary = try #require(
            try await RulesetController(store: bench.rulesets, checks: bench.checkService).listRulesets().first {
                $0.name == "household"
            }
        )
        #expect(summary.versions?.map(\.presentations) == [3, 0], "three made by version 1, none by version 2")
        #expect(summary.versions?.map(\.parent) == [nil, 1])
        #expect(summary.standard == 2)
    }
}

extension SiloClient.OutOfDatePresentation {
    /// Whether every source arrived with a copy, read off the wire's own shape.
    fileprivate var everySourceHasACopyOnTheWire: Bool { !sources.isEmpty && sources.allSatisfy { !$0.copies.isEmpty } }
}
