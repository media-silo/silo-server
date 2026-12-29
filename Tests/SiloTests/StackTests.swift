// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloKit
import SiloLibrary
import SiloStore
import SmdKit
import SmdSidecar
import Testing

@testable import SiloApp

/// An application resolved through the rules a library keeps beside its sidecars, and a placement
/// that records in the sidecar what it was made from and by.
struct StackTests {
    /// The serial's folder once a file of it has been placed, and the index told of it.
    static func placeSerial(in bench: JobServiceTests.Bench) throws -> URL {
        let library = bench.library
        let file = bench.root.appendingPathComponent("part1.mkv")
        try Data("video".utf8).write(to: file)
        try Placer.apply(
            try Placer.compute(
                PlacementRequest(
                    library: library.root,
                    lineage: [Fixture.series, Fixture.serial],
                    item: "part1",
                    presentation: Presentation(file: ""),
                    source: file
                )
            )
        )
        _ = try Indexer.scan(library, into: bench.index)
        return library.root.appendingPathComponent("Doctor Who (1963)/01 - Pyramids of Mars")
    }

    /// Gives the serial rules at `version`, and tells the index.
    static func serialRules(_ document: String, version: Int, in folder: URL, bench: JobServiceTests.Bench) throws {
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("rules"),
            withIntermediateDirectories: true
        )
        try Data(document.utf8).write(to: folder.appendingPathComponent("rules/\(version).xml"))
        let sidecar = folder.appendingPathComponent(SidecarFile.fileName)
        try SidecarFile.data(settingRules: SidecarRules(activeVersion: version), in: Data(contentsOf: sidecar)).write(
            to: sidecar
        )
        _ = try Indexer.scan(bench.library, into: bench.index)
    }

    @Test func anApplicationResolvesThroughTheLineagesRulesInForce() throws {
        let bench = try JobServiceTests.Bench()
        defer { bench.remove() }
        let folder = try Self.placeSerial(in: bench)
        let document = #"<rules><audio id="keep-every-mix"><copy/></audio></rules>"#
        try Self.serialRules(document, version: 1, in: folder, bench: bench)

        let resolved = try bench.resolved(copy: try bench.copy())
        #expect(
            resolved.recipe.audio.allSatisfy {
                $0.rule == "keep-every-mix" && $0.layer == .layer(.container(Fixture.serial.id.value))
            },
            "the serial's rule speaks first"
        )
        #expect(resolved.recipe.video?.layer == .ruleset("household"), "and what it does not decide falls through")
        #expect(
            resolved.recipe.layers == [
                RecipeLayer(
                    subject: .container(Fixture.serial.id.value),
                    version: 1,
                    digest: RulesLayerFile.digest(of: Data(document.utf8))
                )
            ]
        )

        // The rules move on; a recipe already resolved keeps what it was resolved through.
        try Self.serialRules(#"<rules><audio><drop/></audio></rules>"#, version: 2, in: folder, bench: bench)
        #expect(bench.recipes.recipe(resolved.id)?.recipe.layers.first?.version == 1)
        #expect(try bench.resolved(copy: try bench.copy("again.mkv")).recipe.layers.first?.version == 2)
    }

    @Test func aContainersRulesThatCannotBeReadRefuseTheApplication() throws {
        let bench = try JobServiceTests.Bench()
        defer { bench.remove() }
        let folder = try Self.placeSerial(in: bench)
        try Self.serialRules(#"<rules><audio><copy/></audio></rules>"#, version: 1, in: folder, bench: bench)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("rules/1.xml"))
        let refusal = #expect(throws: Unresolvable.self) { try bench.resolved(copy: try bench.copy()) }
        #expect(refusal?.reason == "the rules of container \(Fixture.serial.id.value): rules version 1 is not there")
    }

    @Test func anApplicationNamingNoRulesetTakesTheLibrarysStandard() throws {
        let bench = try JobServiceTests.Bench()
        defer { bench.remove() }
        let source = try bench.sources.register(
            JobServiceTests.Bench.input,
            key: JobServiceTests.Bench.key(),
            copy: try bench.copy()
        ).source
        let binding = try bench.bindingService.make(
            Binding(
                library: "main",
                containers: JobServiceTests.Bench.containers,
                item: "part3",
                segments: [Binding.Segment(source: source.id)]
            )
        ).binding

        let none = #expect(throws: BadApplication.self) {
            try bench.bindingService.apply(Application(), to: binding.id).recipes
        }
        #expect(none?.reason == "the application names no ruleset, and library main has none of its own")

        try bench.settings.update { $0.libraries[0].ruleset = "household" }
        let resolved = try bench.bindingService.apply(Application(), to: binding.id).recipes
        #expect(
            resolved.map(\.recipe.ruleset) == [
                RulesetRef(name: "household", version: 1), RulesetRef(name: "household", version: 1),
            ],
            "both of its outputs"
        )
    }

    @Test func aPlacedPresentationRecordsItsBindingAndTheRulesThatMadeIt() async throws {
        let bench = try JobServiceTests.Bench()
        defer { bench.remove() }
        let folder = try Self.placeSerial(in: bench)
        let document = #"<rules><audio><copy/></audio></rules>"#
        try Self.serialRules(document, version: 3, in: folder, bench: bench)

        let key = SiloKit.NaturalKey(scheme: "discTitle", value: "3F1AC2E9/00004.mpls")
        let source = try bench.sources.register(JobServiceTests.Bench.input, key: key, copy: try bench.copy()).source
        let binding = try bench.bindingService.make(
            Binding(
                library: "main",
                containers: JobServiceTests.Bench.containers,
                item: "part3",
                segments: [Binding.Segment(source: source.id, chapters: Binding.ChapterSpan(from: 2, to: 3))]
            )
        ).binding
        let resolved = try #require(
            try bench.bindingService.apply(Application(ruleset: "household"), to: binding.id).recipes.first
        )
        let job = try bench.service.make(from: resolved.id).job
        _ = try #require(try await bench.service.claim(node: "box", capabilities: Set(job.requirements)))
        let output = bench.root.appendingPathComponent("encoded.mkv")
        try Fixture.mediaBytes.write(to: output)
        _ = try await bench.service.complete(
            job.id,
            output: FileRef(holder: "box", url: output, path: output.path, secret: ""),
            result: EncodeResult(streams: [], layoutMatched: true)
        )
        _ = try await bench.service.place(job.id)

        let sidecar = try SidecarFile.sidecar(
            from: Data(contentsOf: folder.appendingPathComponent(SidecarFile.fileName))
        )
        let presentation = try #require(sidecar.presentations["part3"]?.first)
        #expect(
            presentation.source
                == PresentationSource(
                    binding: binding.id,
                    segments: [
                        .init(
                            key: SmdSidecar.NaturalKey(scheme: "discTitle", value: "3F1AC2E9/00004.mpls"),
                            chapters: SmdSidecar.ChapterSpan(from: 2, to: 3)
                        )
                    ]
                )
        )
        #expect(
            presentation.transform
                == Transform(
                    ruleset: "household",
                    version: 1,
                    layers: [
                        Transform.Layer(
                            .container(Fixture.serial.id),
                            version: 3,
                            digest: RulesLayerFile.digest(of: Data(document.utf8))
                        )
                    ]
                )
        )
        #expect(sidecar.rules == SidecarRules(activeVersion: 3), "and the serial's own rules as they were")
    }

    /// A person's choice of default track: a season's for its episodes, and one episode's ahead of it.
    @Test func aBindingsDefaultAudioIsAheadOfItsContainers() async throws {
        let bench = try JobServiceTests.Bench()
        defer { bench.remove() }
        let folder = try Self.placeSerial(in: bench)
        try Self.serialRules(#"<rules><default audio="2"/></rules>"#, version: 1, in: folder, bench: bench)

        let season = try bench.resolved(copy: try bench.copy())
        #expect(season.recipe.defaultAudio == 2)
        #expect(season.recipe.output.defaultAudio == nil, "though the output asks for none")

        let document = Data(#"<rules><default audio="1"/></rules>"#.utf8)
        _ = try await bench.bindingService.setRules(document, of: season.binding)
        let episode = try #require(
            try bench.bindingService.apply(Application(ruleset: "household"), to: season.binding).recipes.first
        )
        #expect(episode.recipe.defaultAudio == 1)
        #expect(try bench.resolved(copy: try bench.copy("other.mkv")).recipe.defaultAudio == 2, "another episode's")

        let twice = Data(#"<rules><default audio="1"/><default audio="2"/></rules>"#.utf8)
        let refused = await #expect(throws: BadBindingRules.self) {
            try await bench.bindingService.setRules(twice, of: season.binding)
        }
        #expect(refused?.reason == "the default audio is named twice")
    }

    /// Naming another default for an entry already placed puts its presentation out of date.
    @Test func aDefaultAudioNamedLaterLeavesThePresentationOutOfDate() async throws {
        let bench = try JobServiceTests.Bench()
        defer { bench.remove() }
        let job = try await CheckTests.placed(bench)
        _ = try bench.checkService.pass()
        #expect(bench.checks.check(of: job.id)?.outcome == .current)
        let binding = try #require(bench.recipes.recipe(job.recipe)?.binding)
        _ = try await bench.bindingService.setRules(Data(#"<rules><default audio="2"/></rules>"#.utf8), of: binding)
        #expect(try bench.checkService.pass() == 1)
        #expect(bench.checks.check(of: job.id)?.reason == "default audio: source → 2")
    }
}
