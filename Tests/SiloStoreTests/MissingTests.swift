// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloLibrary
import SmdKit
import SmdSidecar
import Testing

@testable import SiloStore

/// A container the walk no longer reaches is kept and marked missing, rather than removed, until a walk
/// reaches it again or the operator forgets it. `Attention.md`.
struct MissingTests {
    typealias Sandbox = IndexTests.Sandbox

    static let seasonSidecar = "Doctor Who (1963)/01 - Season 13/container.smd"
    static let serialSidecar = "Doctor Who (1963)/01 - Season 13/01 - Pyramids of Mars/container.smd"

    /// A sandbox holding the series, its season and the serial, scanned once.
    static func placed() throws -> (Sandbox, Index) {
        let sandbox = try Sandbox()
        try sandbox.place([IndexTests.series, IndexTests.season, IndexTests.serial], item: "part1")
        let index = try Index(at: nil)
        _ = try Indexer.scan(sandbox.library, into: index)
        return (sandbox, index)
    }

    /// The season's sidecar taken away and put back: the walk keeps both containers while it is gone,
    /// the serial beneath the missing season `unreached`, and finds both again when it returns.
    @Test func aMissingContainerComesBack() throws {
        let (sandbox, index) = try Self.placed()
        defer { sandbox.remove() }
        let season = sandbox.library.root.appendingPathComponent(Self.seasonSidecar)
        let bytes = try Data(contentsOf: season)
        try FileManager.default.removeItem(at: season)

        let gone = try Indexer.scan(sandbox.library, into: index)
        #expect(gone.missing == 2)
        #expect(gone.removed == 0)
        let missing = try index.missing(in: "main")
        #expect(missing.map(\.id) == [IndexTests.season.id.value, IndexTests.serial.id.value])
        #expect(missing.map(\.reason) == ["gone", "unreached"])
        #expect(missing.map(\.path) == [Self.seasonSidecar, Self.serialSidecar])

        let again = try Indexer.scan(sandbox.library, into: index)
        #expect(again.missing == 0, "counted once, when first missed")
        #expect(try index.missing(in: "main").map(\.since) == missing.map(\.since), "and kept since then")

        try bytes.write(to: season)
        let back = try Indexer.scan(sandbox.library, into: index)
        #expect(back.found == 2)
        #expect(try index.missing(in: "main").isEmpty)
        #expect(index.missingStore.records(in: "main").isEmpty)
        #expect(try index.children(of: IndexTests.season.id, in: "main").map(\.id) == [IndexTests.serial.id.value])
    }

    /// The series' folder renamed by hand: the walk reaches the same containers at their new paths, and
    /// nothing is missing.
    @Test func aFolderMovedWithinTheLibraryIsFollowed() throws {
        let (sandbox, index) = try Self.placed()
        defer { sandbox.remove() }
        try FileManager.default.moveItem(
            at: sandbox.library.root.appendingPathComponent("Doctor Who (1963)"),
            to: sandbox.library.root.appendingPathComponent("Doctor Who")
        )
        let moved = try Indexer.scan(sandbox.library, into: index)
        #expect(moved.missing == 0)
        #expect(moved.removed == 0)
        #expect(try index.missing(in: "main").isEmpty)
        #expect(
            try index.container(IndexTests.serial.id, in: "main")?.folder
                == "Doctor Who/01 - Season 13/01 - Pyramids of Mars"
        )
    }

    /// A row a read before #259 left: the index holds a container at a folder whose sidecar names another
    /// container, with no sidecar record of its own. The walk forgets it rather than keeping it missing.
    @Test func aRowAReadBeforeTheFixLeftIsForgotten() throws {
        let (sandbox, index) = try Self.placed()
        defer { sandbox.remove() }
        let stale = ContainerID("00000000000000a3")!
        let read = try String(
            contentsOf: sandbox.library.root.appendingPathComponent(Self.serialSidecar),
            encoding: .utf8
        )
        let document = Data(
            read.replacingOccurrences(of: "id=\"\(IndexTests.serial.id)\"", with: "id=\"\(stale)\"").utf8
        )
        try index.store(
            IndexEntry(
                sidecar: try SidecarFile.sidecar(from: document),
                document: document,
                library: "main",
                folder: String(Self.serialSidecar.dropLast("/container.smd".count)),
                parent: IndexTests.season.id,
                modified: nil,
                size: nil
            ),
            recordingSidecar: false
        )
        #expect(try index.children(of: IndexTests.season.id, in: "main").count == 2, "held twice, as The Legacy was")

        let report = try Indexer.scan(sandbox.library, into: index)
        #expect(report.removed == 1)
        #expect(report.missing == 0)
        #expect(try index.container(stale, in: "main") == nil)
        #expect(try index.children(of: IndexTests.season.id, in: "main").map(\.id) == [IndexTests.serial.id.value])
    }

    /// The index thrown away and opened again over the same record of what is missing: the scan holds
    /// the missing season again, with the reason and the time it was first missed.
    @Test func aRebuiltIndexKeepsWhatIsMissing() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        try sandbox.place([IndexTests.series, IndexTests.season, IndexTests.serial], item: "part1")
        let file = sandbox.root.appendingPathComponent("State/missing.json")
        let index = try Index(at: nil, missing: MissingStore(file: file))
        _ = try Indexer.scan(sandbox.library, into: index)
        try FileManager.default.removeItem(
            at: sandbox.library.root.appendingPathComponent("Doctor Who (1963)/01 - Season 13")
        )
        _ = try Indexer.scan(sandbox.library, into: index)
        let before = try index.missing(in: "main")
        #expect(before.map(\.reason) == ["gone", "unreached"], "the serial went with its season's folder")

        let rebuilt = try Index(at: nil, missing: MissingStore(file: file))
        let report = try Indexer.scan(sandbox.library, into: rebuilt)
        #expect(report.missing == 0, "nothing newly missed")
        #expect(try rebuilt.missing(in: "main") == before)
        #expect(try rebuilt.presentations(of: IndexTests.serial.id, in: "main").map(\.item) == ["part1"])
    }

    /// A library's folder empty, as an unmounted drive's is: the walk is not applied, and judges nothing.
    @Test func aWalkNotAppliedJudgesNothing() throws {
        let (sandbox, index) = try Self.placed()
        defer { sandbox.remove() }
        let aside = sandbox.root.appendingPathComponent("Library (unmounted)")
        try FileManager.default.moveItem(at: sandbox.library.root, to: aside)
        try FileManager.default.createDirectory(at: sandbox.library.root, withIntermediateDirectories: true)
        #expect(throws: LibraryUnavailable.empty) { try Indexer.scan(sandbox.library, into: index) }
        #expect(try index.missing(in: "main").isEmpty)
    }

    /// The operator forgets a missing season: the serial missing beneath it goes with it; a container
    /// the walk reached cannot be forgotten so, and one the library does not hold is nothing.
    @Test func aMissingContainerIsForgottenWithWhatIsMissingBeneathIt() throws {
        let (sandbox, index) = try Self.placed()
        defer { sandbox.remove() }
        try FileManager.default.removeItem(at: sandbox.library.root.appendingPathComponent(Self.seasonSidecar))
        _ = try Indexer.scan(sandbox.library, into: index)

        #expect(throws: ContainerNotMissing.self) { try index.forgetMissing(IndexTests.series.id, in: "main") }
        #expect(try index.forgetMissing(ContainerID("00000000000000ff")!, in: "main") == nil)
        let forgotten = try index.forgetMissing(IndexTests.season.id, in: "main")
        #expect(forgotten == [IndexTests.season.id.value, IndexTests.serial.id.value])
        #expect(try index.count() == (containers: 1, presentations: 0))
        #expect(try index.missing(in: "main").isEmpty)
        #expect(index.missingStore.records(in: "main").isEmpty)
    }

    /// What other clients browse leaves a missing container out unless asked for it, and a summary's
    /// children count it only where it is listed; within the library it is there, marked.
    @Test func browsingLeavesAMissingContainerOut() throws {
        let (sandbox, index) = try Self.placed()
        defer { sandbox.remove() }
        try FileManager.default.removeItem(at: sandbox.library.root.appendingPathComponent(Self.seasonSidecar))
        _ = try Indexer.scan(sandbox.library, into: index)

        let series = IndexTests.series.id
        #expect(try index.children(of: series, in: "main", includeMissing: false).isEmpty)
        #expect(try index.children(of: series, in: "main").map(\.id) == [IndexTests.season.id.value])
        let root = try #require(try index.roots(in: "main").first)
        #expect(try index.summaries(of: [root], includeMissing: false).first?.hasChildren == false)
        #expect(try index.summaries(of: [root]).first?.hasChildren == true)
        let season = try #require(try index.container(IndexTests.season.id, in: "main"))
        #expect(try index.summaries(of: [season]).first?.missing?.reason == "gone")
        #expect(try index.search("Pyramids", includeMissing: false).isEmpty)
        #expect(!(try index.search("Pyramids")).isEmpty)
    }

    /// The walk's findings say what they are and which container they are about.
    @Test func findingsCarryTheirKindAndContainer() throws {
        let (sandbox, index) = try Self.placed()
        defer { sandbox.remove() }
        try FileManager.default.removeItem(at: sandbox.library.root.appendingPathComponent(Self.seasonSidecar))
        let report = try Indexer.scan(sandbox.library, into: index)
        #expect(report.findings.map(\.kind) == [.childNotThere, .unreferenced])
        #expect(report.findings.map(\.container) == [IndexTests.series.id.value, IndexTests.serial.id.value])
    }
}
