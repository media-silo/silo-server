// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import FileServing
import Foundation
import HTTPTypes
import SiloClient
import SiloKit
import SiloLibrary
import SiloStore
import SmdKit
import SmdSidecar
import Testing
import WireMVCTesting

@testable import SiloApp

/// A library on disk and a state directory that names it: real files, the real index, no doubles. The
/// silo arrives configured the way an owner would configure it before a first boot — the library in
/// `settings.json`, the operator's token in `operator-credential.reset` — and its environment is
/// `SILO_STATE_DIR` alone.
enum Fixture {
    static let series: Container = {
        var series = Container(
            id: ContainerID("0000000000000001")!,
            type: .series,
            title: Title("Doctor Who")!,
            year: 1963,
            yearInTitle: true,
            externalRefs: [ExternalRef(provider: .tvdb, value: "76107")]
        )
        series.sequences = [
            Sequence(id: "seasons", items: [.child(Entry.Child(id: ItemID("s13")!, container: serial.id))])
        ]
        return series
    }()
    static let serial: Container = {
        var serial = Container(
            id: ContainerID("0000000000000003")!,
            type: .serial,
            typeLabel: "Story",
            title: Title("Pyramids of Mars")!
        )
        serial.alternatives = [Alternative(id: "broadcast", sequence: "parts", title: "Broadcast version")]
        serial.defaultAlternative = "broadcast"
        serial.features = [Feature(id: "commentary1", type: .commentary, title: "Commentary")]
        serial.sequences = [
            Sequence(
                id: "parts",
                items: [
                    .leaf(Entry.Leaf(id: ItemID("part1")!, type: .episode, title: "Part One")),
                    .leaf(Entry.Leaf(id: ItemID("part2")!, type: .episode, title: "Part Two")),
                    .leaf(Entry.Leaf(id: ItemID("part3")!, type: .episode, title: "Part Three")),
                ]
            )
        ]
        return serial
    }()
    static let unlisted = Container(
        id: ContainerID("0000000000000004")!,
        type: .series,
        title: Title("Behind the Sofa")!,
        listed: false
    )
    /// The films of a second library, `away`, whose folder the tests take away and bring back.
    static let thirdMan = film("0000000000000010", "The Third Man", 1949)
    static let brief = film("0000000000000011", "Brief Encounter", 1945)
    /// A film both libraries hold, each with a presentation of its own.
    static let notorious = film("0000000000000013", "Notorious", 1946)
    /// A film filed under the wrong year, with its feature and its trailer each presented in the
    /// theatrical cut, which the tests edit.
    static let alien: Container = {
        var alien = film("0000000000000014", "Alien", 1997)
        alien.alternatives = [
            Alternative(id: "theatrical", sequence: "main", title: "Theatrical"),
            Alternative(id: "directors", sequence: "main", title: "Director's Cut"),
        ]
        alien.extras = [.leaf(Entry.Leaf(id: ItemID("trailer")!, type: .trailer, title: "Trailer"))]
        return alien
    }()
    /// A film in a folder within the suite's one library root, which the tests add and remove.
    static let casablanca = film("0000000000000012", "Casablanca", 1942)

    static func film(_ id: String, _ title: String, _ year: Int) -> Container {
        var film = Container(id: ContainerID(id)!, type: .movie, title: Title(title)!, year: year, yearInTitle: true)
        film.sequences = [
            Sequence(id: "main", items: [.leaf(Entry.Leaf(id: ItemID("feature")!, type: .movie, title: title))])
        ]
        return film
    }

    static let mediaBytes = Data((0..<3000).map { UInt8($0 % 251) })

    /// One library for the one suite: the environment the harness applies is the process's, so
    /// a second suite with its own paths would race the first for what the app reads at boot.
    static let root = build()

    static func build() -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("silo-server-\(UUID().uuidString)")
        let library = root.appendingPathComponent("Library")
        let away = root.appendingPathComponent("Away")
        try! FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try! FileManager.default.createDirectory(
            at: root.appendingPathComponent("State"),
            withIntermediateDirectories: true
        )
        func place(
            _ lineage: [Container],
            item: String,
            alternative: String? = nil,
            profile: String? = nil,
            tracks: [TrackMapping] = [],
            into library: URL = library
        ) {
            let source = root.appendingPathComponent("\(UUID().uuidString).mkv")
            try! mediaBytes.write(to: source)
            let presentation = Presentation(alternative: alternative, profile: profile, file: "", tracks: tracks)
            try! Placer.apply(
                try! Placer.compute(
                    PlacementRequest(
                        library: library,
                        lineage: lineage,
                        item: item,
                        presentation: presentation,
                        source: source
                    )
                )
            )
        }
        place([series, serial], item: "part1", tracks: [TrackMapping(feature: "commentary1", audio: 3)])
        place(
            [series, serial],
            item: "part1",
            profile: "mobile",
            tracks: [TrackMapping(feature: "commentary1", audio: 2)]
        )
        place([thirdMan], item: "feature", into: away)
        place([brief], item: "feature", into: away)
        place([notorious], item: "feature", into: away)
        place([notorious], item: "feature", profile: "mobile")
        place([alien], item: "feature", alternative: "theatrical")
        place([alien], item: "trailer", alternative: "theatrical")
        // The library root: a folder of films to add, and a link inside it that leads outside.
        let media = root.appendingPathComponent("Media")
        place([casablanca], item: "feature", into: media.appendingPathComponent("films"))
        try! FileManager.default.createDirectory(
            at: root.appendingPathComponent("Outside"),
            withIntermediateDirectories: true
        )
        try! FileManager.default.createSymbolicLink(
            at: media.appendingPathComponent("escape"),
            withDestinationURL: root.appendingPathComponent("Outside")
        )
        try! SidecarFile.data(for: Sidecar(container: unlisted)).write(
            to: {
                let folder = library.appendingPathComponent("Behind the Sofa")
                try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                return folder.appendingPathComponent("container.smd")
            }()
        )
        let state = root.appendingPathComponent("State")
        try! Data(
            """
            {"libraryRoots": ["\(media.path)"]}
            """.utf8
        ).write(to: state.appendingPathComponent("silo.json"))
        try! Data(
            """
            {"libraries": [{"id": "main", "path": "\(library.path)"}, {"id": "away", "path": "\(away.path)"}]}
            """.utf8
        ).write(to: state.appendingPathComponent("settings.json"))
        try! Data("secret\n".utf8).write(to: state.appendingPathComponent("operator-credential.reset"))
        return root
    }

    static func environment(_ root: URL) -> [String: String] {
        ["SILO_STATE_DIR": root.appendingPathComponent("State").path]
    }

    static let household = try! String(
        contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Examples/household.xml"),
        encoding: .utf8
    )
}

struct RulesetDocumentBody: Codable {
    var name: String
    var version: Int?
    var document: String?
}

@Suite(.wiremvc(.inProcess, environment: { Fixture.environment(Fixture.root) }), .serialized)
struct ServerTests {
    @Test func theLibraryIsBrowsable() async throws {
        try await withClient { client in
            let libraries = try await client.get("/v1/libraries")
            #expect(libraries.status == 200)
            let main = try #require(try libraries.json([LibraryBody].self).first { $0.id == "main" })
            #expect(main.presentations == 5)
            #expect(main.available)

            let roots = try await client.get("/v1/containers")
            #expect(roots.status == 200)
            #expect(roots.bodyText.contains("Doctor Who (1963)"))
            #expect(!roots.bodyText.contains("Behind the Sofa"), "unlisted containers are not roots")

            let serial = try await client.get("/v1/containers/0000000000000003")
            #expect(serial.status == 200)
            let text = serial.bodyText
            #expect(text.contains("\"typeLabel\":\"Story\""))
            #expect(text.contains("\"parent\":\"0000000000000001\""))
            #expect(text.contains("\"displayName\":\"mobile\""))
            #expect(text.contains("\"file\":\"Part One.mkv\""))
            #expect(text.contains("\"audio\":3"))

            let mobile = try await client.get("/v1/containers/0000000000000003?profile=mobile")
            #expect(mobile.bodyText.contains("Part One - mobile.mkv"))
            #expect(!mobile.bodyText.contains("\"file\":\"Part One.mkv\""), "a profile filters; it never substitutes")

            let unlisted = try await client.get("/v1/containers/0000000000000004")
            #expect(unlisted.status == 200, "unlisted, but reachable by id")
            #expect(try await client.get("/v1/containers/00000000000000ff").status == 404)
            #expect(try await client.get("/v1/containers/not-an-id").status == 404)

            let lookup = try await client.get("/v1/lookup?provider=tvdb&value=76107")
            #expect(lookup.bodyText.contains("0000000000000001"))
            let search = try await client.get("/v1/search?q=part")
            #expect(search.bodyText.contains("Part Two"))
            #expect(try await client.get("/health").status == 200)
            #expect(try await client.get("/nowhere").status == 404)
        }
    }

    @Test func theSidecarIsServedAsItIs() async throws {
        try await withClient { client in
            let response = try await client.get("/v1/containers/0000000000000003/smd")
            #expect(response.status == 200)
            #expect(response.head?.headerFields[.contentType]?.hasPrefix("application/xml") == true)
            let onDisk = try Data(
                contentsOf: Fixture.root.appendingPathComponent(
                    "Library/Doctor Who (1963)/01 - Pyramids of Mars/container.smd"
                )
            )
            #expect(response.body == onDisk)
            #expect(try await client.get("/v1/containers/00000000000000ff/smd").status == 404)
        }
    }

    /// One container in two libraries is each library's, read within it; the global route answers from
    /// the first library `settings.json` lists that holds it, and says which.
    @Test func aLibrarysContainersAreReadWithinIt() async throws {
        struct LibraryContainerJSON: Decodable {
            var library: String
            var path: String
            var container: ContainerJSON
        }
        struct SummaryJSON: Decodable {
            var id: String
            var library: String
            var listed: Bool
        }
        func files(_ container: ContainerJSON) -> [String] {
            container.sequences.flatMap(\.items).flatMap(\.presentations).map(\.file)
        }
        let film = Fixture.notorious.id
        try await withClient { client in
            let global = try await client.get("/v1/containers/\(film)").json(ContainerJSON.self)
            #expect(global.library == "main", "main is listed before away")
            #expect(files(global) == ["Notorious - mobile.mkv"])

            let main = try await client.get("/v1/libraries/main/containers/\(film)")
            #expect(main.status == 200)
            let inMain = try main.json(LibraryContainerJSON.self)
            #expect(inMain.library == "main")
            #expect(files(inMain.container) == ["Notorious - mobile.mkv"])
            let inAway = try await client.get("/v1/libraries/away/containers/\(film)").json(LibraryContainerJSON.self)
            #expect(inAway.library == "away")
            #expect(inAway.container.library == "away")
            #expect(inAway.path == "Notorious (1946)/container.smd")
            #expect(files(inAway.container) == ["Notorious.mkv"])

            let roots = try await client.get("/v1/libraries/main/containers").json([SummaryJSON].self)
            #expect(roots.map(\.id).contains(Fixture.unlisted.id.value), "an unlisted root is the library's")
            #expect(roots.allSatisfy { $0.library == "main" })
            #expect(try await client.get("/v1/containers?library=main").json([SummaryJSON].self).allSatisfy(\.listed))

            #expect(
                try await client.get("/v1/libraries/main/containers/\(Fixture.thirdMan.id)").status == 404,
                "away holds it; main does not"
            )
            #expect(try await client.get("/v1/libraries/nowhere/containers").status == 404)
            #expect(try await client.get("/v1/libraries/nowhere/containers/\(film)").status == 404)

            let sidecar = try await client.get("/v1/libraries/away/containers/\(film)/smd")
            #expect(sidecar.status == 200)
            #expect(
                sidecar.body
                    == (try Data(contentsOf: Fixture.root.appendingPathComponent("Away/Notorious (1946)/container.smd")))
            )
            #expect(
                try await client.get("/v1/containers/\(film)/smd").body
                    == (try Data(
                        contentsOf: Fixture.root.appendingPathComponent("Library/Notorious (1946)/container.smd")
                    ))
            )
            #expect(try await client.get("/v1/libraries/main/containers/\(Fixture.thirdMan.id)/smd").status == 404)
        }
    }

    /// A container's own fields are edited in one library, onto the sidecar the editor read, and no
    /// library fact changes; an edit from a sidecar changed since, or one that would take away what a
    /// presentation names, writes nothing.
    @Test func aContainersOwnFieldsAreEditedOntoTheSidecarRead() async throws {
        struct Edit: Encodable {
            var document: String
            var basedOn: String
            var dryRun: Bool?
        }
        struct Result: Decodable {
            struct Finding: Decodable {
                var severity: String
                var path: String?
                var text: String
            }
            struct Move: Decodable, Equatable {
                var from: String
                var to: String
            }
            var applied: Bool
            var sidecar: String
            var digest: String
            var findings: [Finding]
            var moves: [Move]
        }
        struct Problem: Decodable { var detail: String }
        struct Read: Decodable {
            struct Container: Decodable {
                struct Sequence: Decodable { var items: [ContainerJSON.Item] }
                var year: Int?
                var outline: String?
                var sequences: [Sequence]
                var children: [ContainerJSON.Summary]
            }
            var digest: String
            var container: Container
        }
        let operatorHeaders = ["Content-Type": "application/json", "Authorization": "Bearer secret"]
        let path = "/v1/libraries/main/containers/\(Fixture.alien.id)"
        let folder = Fixture.root.appendingPathComponent("Library/Alien (1997)")
        let sidecar = folder.appendingPathComponent("container.smd")
        let moved = Fixture.root.appendingPathComponent("Library/Alien (1979)/container.smd")
        let move = Result.Move(from: "Alien (1997)", to: "Alien (1979)")
        func ids(_ read: Read) -> [String] {
            read.container.sequences.flatMap(\.items).flatMap(\.presentations).map(\.id)
        }
        func document(_ change: (inout Container) -> Void) -> String {
            var container = Fixture.alien
            change(&container)
            return String(decoding: ContainerFile.data(for: container), as: UTF8.self)
        }
        func files(_ read: Read) -> [String] {
            read.container.sequences.flatMap(\.items).flatMap(\.presentations).map(\.file)
        }
        let corrected = document { $0.year = 1979 }

        try await withClient { client in
            let before = try await client.get(path).json(Read.self)
            #expect(before.container.year == 1997)
            #expect(
                before.digest == IndexedContainer.digest(of: try Data(contentsOf: sidecar)),
                "the digest is of the sidecar's bytes"
            )
            let onDisk = try Data(contentsOf: sidecar)

            let unauthorised = try await client.send(
                "PUT",
                path,
                body: try JSONEncoder().encode(Edit(document: corrected, basedOn: before.digest)),
                headers: ["Content-Type": "application/json"]
            )
            #expect(unauthorised.status == 401)

            let dry = try await client.send(
                "PUT",
                path,
                body: try JSONEncoder().encode(Edit(document: corrected, basedOn: before.digest, dryRun: true)),
                headers: operatorHeaders
            )
            #expect(dry.status == 200)
            let dryResult = try dry.json(Result.self)
            #expect(!dryResult.applied)
            #expect(dryResult.sidecar.contains("1979"))
            #expect(dryResult.findings.isEmpty)
            #expect(dryResult.moves == [move], "the folder it would move")
            #expect(try Data(contentsOf: sidecar) == onDisk, "a dry run writes nothing, and moves nothing")

            let stored = try await client.send(
                "PUT",
                path,
                body: try JSONEncoder().encode(Edit(document: corrected, basedOn: before.digest)),
                headers: operatorHeaders
            )
            #expect(stored.status == 200)
            let result = try stored.json(Result.self)
            #expect(result.applied)
            #expect(result.moves == [move])
            let after = try await client.get(path).json(Read.self)
            #expect(after.container.year == 1979, "read back at once")
            #expect(after.digest == result.digest)
            #expect(files(after) == files(before), "its presentations are as they were")
            #expect(ids(after) == ids(before), "keeping their ids")
            #expect(FileManager.default.fileExists(atPath: moved.path), "in the folder the layout gives it")
            #expect(!FileManager.default.fileExists(atPath: folder.path))

            // Sent again, its first answer lost, the edit is answered as made, and writes and moves nothing.
            let written = try Data(contentsOf: moved)
            let again = try await client.send(
                "PUT",
                path,
                body: try JSONEncoder().encode(Edit(document: corrected, basedOn: before.digest)),
                headers: operatorHeaders
            )
            #expect(again.status == 200)
            let repeated = try again.json(Result.self)
            #expect(repeated.applied)
            #expect(repeated.moves.isEmpty)
            #expect(repeated.digest == result.digest)
            #expect(try Data(contentsOf: moved) == written)

            let stale = try await client.send(
                "PUT",
                path,
                body: try JSONEncoder().encode(Edit(document: document { $0.year = 1980 }, basedOn: before.digest)),
                headers: operatorHeaders
            )
            #expect(stale.status == 409)
            #expect(try stale.json(Problem.self).detail.contains(result.digest), "naming the digest it holds")
            let held = try Data(contentsOf: moved)

            let noTheatrical = document {
                $0.year = 1979
                $0.alternatives.removeAll { $0.id == "theatrical" }
            }
            let refused = try await client.send(
                "PUT",
                path,
                body: try JSONEncoder().encode(Edit(document: noTheatrical, basedOn: result.digest)),
                headers: operatorHeaders
            )
            #expect(refused.status == 422)
            let refusal = try refused.json(Result.self)
            #expect(!refusal.applied)
            #expect(
                refusal.findings.filter { $0.severity == "error" }.map(\.text) == [
                    "item feature: presentation names alternative theatrical, which is not there",
                    "item trailer: presentation names alternative theatrical, which is not there",
                ]
            )

            let noFeature = document {
                $0.year = 1979
                $0.sequences = [Sequence(id: "main", items: [])]
            }
            let taken = try await client.send(
                "PUT",
                path,
                body: try JSONEncoder().encode(Edit(document: noFeature, basedOn: result.digest)),
                headers: operatorHeaders
            )
            #expect(taken.status == 422)
            #expect(
                try taken.json(Result.self).findings.map(\.text).contains(
                    "item feature has presentations in this library"
                )
            )
            #expect(try Data(contentsOf: moved) == held, "a refusal writes nothing")

            let other = String(decoding: ContainerFile.data(for: Fixture.brief), as: UTF8.self)
            #expect(
                try await client.send(
                    "PUT",
                    path,
                    body: try JSONEncoder().encode(Edit(document: other, basedOn: result.digest)),
                    headers: operatorHeaders
                ).status == 400
            )
            #expect(
                try await client.send(
                    "PUT",
                    path,
                    body: try JSONEncoder().encode(Edit(document: "<container", basedOn: result.digest)),
                    headers: operatorHeaders
                ).status == 400
            )
            #expect(
                try await client.send(
                    "PUT",
                    "/v1/libraries/away/containers/\(Fixture.alien.id)",
                    body: try JSONEncoder().encode(Edit(document: corrected, basedOn: result.digest)),
                    headers: operatorHeaders
                ).status == 404
            )

            // A sidecar changed behind the index's back is read when an edit on it is refused, so the
            // next read names the digest the refusal did; put back as it was, it is read again.
            func refusedBehind(_ bytes: Data) async throws {
                try bytes.write(to: moved)
                let unseen = try await client.send(
                    "PUT",
                    path,
                    body: try JSONEncoder().encode(Edit(document: document { $0.year = 1981 }, basedOn: "elsewhere")),
                    headers: operatorHeaders
                )
                #expect(unseen.status == 409)
                let now = IndexedContainer.digest(of: bytes)
                #expect(try unseen.json(Problem.self).detail.contains(now), "naming the digest on disk")
                #expect(try await client.get(path).json(Read.self).digest == now, "which the next read names")
            }
            let kept = try Data(contentsOf: moved)
            try await refusedBehind(kept + Data("\n".utf8))
            try await refusedBehind(kept)

            // A container with children keeps their paths through an edit of its own fields.
            let seriesPath = "/v1/libraries/main/containers/\(Fixture.series.id)"
            let series = try await client.get(seriesPath).json(Read.self)
            var outlined = Fixture.series
            outlined.outline = "A time traveller and companions."
            let edited = try await client.send(
                "PUT",
                seriesPath,
                body: try JSONEncoder().encode(
                    Edit(
                        document: String(decoding: ContainerFile.data(for: outlined), as: UTF8.self),
                        basedOn: series.digest
                    )
                ),
                headers: operatorHeaders
            )
            #expect(edited.status == 200)
            #expect(try edited.json(Result.self).sidecar.contains("smd=\"01 - Pyramids of Mars/container.smd\""))
            let reread = try await client.get(seriesPath).json(Read.self)
            #expect(reread.container.outline == "A time traveller and companions.")
            #expect(
                reread.container.children.map(\.id) == series.container.children.map(\.id),
                "its children are as they were"
            )
        }
    }

    /// A folder follows its container: an edit naming a child before the serial renumbers the serial's
    /// folder and records its new path, and an edit taking it away numbers it back; the serial's
    /// presentations keep their ids.
    @Test func anEditMovesTheFoldersItRenames() async throws {
        struct Edit: Encodable {
            var document: String
            var basedOn: String
            var dryRun: Bool?
        }
        struct Move: Decodable, Equatable {
            var from: String
            var to: String
        }
        struct Result: Decodable { var moves: [Move] }
        struct Read: Decodable { var digest: String }
        let seriesPath = "/v1/libraries/main/containers/\(Fixture.series.id)"
        let library = Fixture.root.appendingPathComponent("Library")
        let seriesSidecar = library.appendingPathComponent("Doctor Who (1963)/container.smd")
        func put(_ series: Container, dryRun: Bool? = nil) async throws -> Result {
            try await withClient { client in
                let digest = try await client.get(seriesPath).json(Read.self).digest
                let answer = try await client.send(
                    "PUT",
                    seriesPath,
                    body: try JSONEncoder().encode(
                        Edit(
                            document: String(decoding: ContainerFile.data(for: series), as: UTF8.self),
                            basedOn: digest,
                            dryRun: dryRun
                        )
                    ),
                    headers: Self.operatorHeaders
                )
                #expect(answer.status == 200)
                return try answer.json(Result.self)
            }
        }
        func ids() async throws -> [String] {
            try await withClient { client in
                let serial = try await client.get("/v1/containers/\(Fixture.serial.id)")
                return try serial.json(ContainerJSON.self).sequences.flatMap(\.items).flatMap(\.presentations).map(\.id)
            }
        }
        let before = try await ids()
        var inserted = Fixture.series
        inserted.sequences[0].items.insert(
            .child(Entry.Child(id: ItemID("s12")!, container: ContainerID("00000000000000a0")!)),
            at: 0
        )
        let renumbered = Move(
            from: "Doctor Who (1963)/01 - Pyramids of Mars",
            to: "Doctor Who (1963)/02 - Pyramids of Mars"
        )
        #expect(try await put(inserted, dryRun: true).moves == [renumbered])
        #expect(FileManager.default.fileExists(atPath: library.appendingPathComponent(renumbered.from).path))

        #expect(try await put(inserted).moves == [renumbered])
        #expect(FileManager.default.fileExists(atPath: library.appendingPathComponent(renumbered.to).path))
        #expect(
            try SidecarFile.sidecar(from: Data(contentsOf: seriesSidecar)).children[Fixture.serial.id]
                == "02 - Pyramids of Mars/container.smd"
        )
        #expect(try await ids() == before, "the presentations beneath keep their ids")

        #expect(try await put(Fixture.series).moves == [Move(from: renumbered.to, to: renumbered.from)])
        #expect(
            try SidecarFile.sidecar(from: Data(contentsOf: seriesSidecar)).children[Fixture.serial.id]
                == "01 - Pyramids of Mars/container.smd"
        )
        #expect(try await ids() == before)
    }

    /// A library whose folders were renamed by hand is laid out again on request: a dry run moves
    /// nothing, a folder whose new name is taken is a warning, and the layout renames the rest and
    /// records their paths, the ids as they were.
    @Test func aLibraryIsLaidOutAgain() async throws {
        struct Request: Encodable { var dryRun: Bool? }
        struct Move: Decodable, Equatable {
            var from: String
            var to: String
        }
        struct Finding: Decodable { var text: String }
        struct Result: Decodable {
            var applied: Bool
            var moves: [Move]
            var findings: [Finding]
        }
        let library = Fixture.root.appendingPathComponent("Library")
        let series = library.appendingPathComponent("Doctor Who (1963)")
        let seriesSidecar = series.appendingPathComponent("container.smd")
        let existing = try Data(contentsOf: seriesSidecar)
        var held = try SidecarFile.sidecar(from: existing)
        held.children[Fixture.serial.id] = "Pyramids of Mars/container.smd"
        try FileManager.default.moveItem(
            at: series.appendingPathComponent("01 - Pyramids of Mars"),
            to: series.appendingPathComponent("Pyramids of Mars")
        )
        try SidecarFile.data(for: held, updating: existing).write(to: seriesSidecar)
        let move = Move(from: "Doctor Who (1963)/Pyramids of Mars", to: "Doctor Who (1963)/01 - Pyramids of Mars")

        try await withClient { client in
            func ids() async throws -> [String] {
                let serial = try await client.get("/v1/containers/\(Fixture.serial.id)")
                return try serial.json(ContainerJSON.self).sequences.flatMap(\.items).flatMap(\.presentations).map(\.id)
            }
            func layOut(_ request: Request, headers: [String: String] = Self.operatorHeaders) async throws -> Result {
                let answer = try await client.post("/v1/libraries/main/layout", json: request, headers: headers)
                #expect(answer.status == 200)
                return try answer.json(Result.self)
            }
            let before = try await ids()
            #expect(
                try await client.post(
                    "/v1/libraries/main/layout",
                    json: Request(),
                    headers: ["Content-Type": "application/json"]
                ).status == 401
            )
            #expect(
                try await client.post("/v1/libraries/nowhere/layout", json: Request(), headers: Self.operatorHeaders)
                    .status == 404
            )

            let dry = try await layOut(Request(dryRun: true))
            #expect(!dry.applied)
            #expect(dry.moves.contains(move))
            #expect(FileManager.default.fileExists(atPath: library.appendingPathComponent(move.from).path))

            let blocker = library.appendingPathComponent(move.to)
            try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: true)
            let blocked = try await layOut(Request())
            #expect(!blocked.moves.contains(move))
            #expect(
                blocked.findings.map(\.text).contains(
                    "folder \"\(move.from)\" could not be renamed \"\(move.to)\": something is already there"
                )
            )
            try FileManager.default.removeItem(at: blocker)

            let laid = try await layOut(Request())
            #expect(laid.applied)
            #expect(laid.moves == [move])
            #expect(laid.findings.isEmpty)
            #expect(
                try SidecarFile.sidecar(from: Data(contentsOf: seriesSidecar)).children[Fixture.serial.id]
                    == "01 - Pyramids of Mars/container.smd"
            )
            #expect(
                !LibraryWalker.walk(library).findings.contains { $0.text.contains("is not the name the layout") },
                "the walk warns of nothing"
            )
            #expect(try await ids() == before, "each presentation has the id it had")
            #expect(try await layOut(Request()).moves.isEmpty, "and a library laid out has nothing to move")
        }
    }

    /// A container's artwork is a file beside its sidecar named for its kind: put as a JPEG or a PNG,
    /// told by its bytes, served with its content type, and removed.
    /// Containers made with no file, in a library of their own so the counts the other tests make of
    /// `main` stay as they are: a series, a season and a serial at the top, then a second season
    /// beneath the series, each refusal writing nothing, and a placement that finds the serial there.
    @Test func containersAreMadeInALibraryWithoutAFile() async throws {
        struct Create: Encodable {
            var documents: [String]
            var parent: String?
            var dryRun: Bool?
        }
        struct Result: Decodable {
            struct Write: Decodable, Equatable {
                var path: String
                var creates: Bool
            }
            struct Finding: Decodable {
                var severity: String
                var text: String
            }
            var applied: Bool
            var writes: [Write]
            var findings: [Finding]
        }
        struct NewLibrary: Encodable {
            var id: String
            var path: String
        }
        struct Read: Decodable {
            struct Container: Decodable {
                struct Sequence: Decodable { var items: [ContainerJSON.Item] }
                var title: String
                var outline: String?
                var sequences: [Sequence]
                var children: [ContainerJSON.Summary]
            }
            var container: Container
        }
        func xml(_ container: Container) -> String {
            String(decoding: ContainerFile.data(for: container), as: UTF8.self)
        }
        let serial: Container = {
            var serial = Container(
                id: ContainerID("0000000000000053")!,
                type: .serial,
                title: Title("The Ark in Space")!
            )
            serial.sequences = [
                Sequence(
                    id: "parts",
                    items: [
                        .leaf(Entry.Leaf(id: ItemID("part1")!, type: .episode, title: "Part One")),
                        .leaf(Entry.Leaf(id: ItemID("part2")!, type: .episode, title: "Part Two")),
                    ]
                )
            ]
            return serial
        }()
        let season12 = Container(id: ContainerID("0000000000000052")!, type: .season, title: Title("Season 12")!)
        let season14 = Container(id: ContainerID("0000000000000054")!, type: .season, title: Title("Season 14")!)
        var season = season12
        season.sequences = [
            Sequence(id: "stories", items: [.child(Entry.Child(id: ItemID("ark")!, container: serial.id))])
        ]
        let series: Container = {
            var series = Container(id: ContainerID("0000000000000051")!, type: .series, title: Title("Doctor Who")!)
            series.sequences = [
                Sequence(
                    id: "seasons",
                    items: [
                        .child(Entry.Child(id: ItemID("s12")!, container: season12.id)),
                        .child(Entry.Child(id: ItemID("s14")!, container: season14.id)),
                    ]
                )
            ]
            return series
        }()
        let folder = Fixture.root.appendingPathComponent("Media/structure")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let route = "/v1/libraries/structure/containers"
        func create(_ body: Create, headers: [String: String] = Self.operatorHeaders) async throws -> TestResponse {
            try await withClient { client in
                try await client.send("POST", route, body: try JSONEncoder().encode(body), headers: headers)
            }
        }

        try await withClient { client in
            let library = NewLibrary(id: "structure", path: folder.path)
            let added = try await client.post("/v1/libraries", json: library, headers: Self.operatorHeaders)
            #expect(added.status == 201)
        }
        let tree = Create(documents: [xml(serial), xml(series), xml(season)])
        #expect(try await create(tree, headers: ["Content-Type": "application/json"]).status == 401)

        let dry = try await create(Create(documents: tree.documents, dryRun: true))
        #expect(dry.status == 200)
        let dryResult = try dry.json(Result.self)
        #expect(!dryResult.applied)
        #expect(
            dryResult.writes == [
                Result.Write(path: "Doctor Who/container.smd", creates: true),
                Result.Write(path: "Doctor Who/01 - Season 12/container.smd", creates: true),
                Result.Write(path: "Doctor Who/01 - Season 12/01 - The Ark in Space/container.smd", creates: true),
            ],
            "the documents in any order, written from the top down"
        )
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty, "a dry run writes nothing")

        let made = try await create(tree)
        #expect(made.status == 200)
        #expect(try made.json(Result.self).applied)
        try await withClient { client in
            let roots = try await client.get(route).json([ContainerJSON.Summary].self)
            #expect(roots.map(\.id) == [series.id.value])
            let read = try await client.get("\(route)/\(serial.id)").json(Read.self)
            #expect(read.container.sequences.flatMap(\.items).map(\.presentations.count) == [0, 0])
            let seasonRead = try await client.get("\(route)/\(season12.id)").json(Read.self)
            #expect(seasonRead.container.children.map(\.id) == [serial.id.value], "read without a walk")
        }

        // Sent again, its first answer lost, the tree is answered as made, and nothing is written.
        let topBefore = try Data(contentsOf: folder.appendingPathComponent("Doctor Who/container.smd"))
        let again = try await create(tree)
        #expect(again.status == 200)
        let repeated = try again.json(Result.self)
        #expect(repeated.applied)
        #expect(repeated.writes.isEmpty)
        #expect(try Data(contentsOf: folder.appendingPathComponent("Doctor Who/container.smd")) == topBefore)

        // A container the library holds, filed anywhere but where it is, is refused.
        let elsewhere = try await create(Create(documents: [xml(serial)]))
        #expect(elsewhere.status == 422)
        #expect(
            try elsewhere.json(Result.self).findings.map(\.text).contains(
                "container \(serial.id) is already at \"Doctor Who/01 - Season 12/01 - The Ark in Space\""
            )
        )

        // A season beneath the series, which names it: the series' sidecar gains its path and nothing else.
        let seriesSidecar = folder.appendingPathComponent("Doctor Who/container.smd")
        let seriesBefore = try SidecarFile.sidecar(from: Data(contentsOf: seriesSidecar))
        let beneath = try await create(Create(documents: [xml(season14)], parent: series.id.value))
        #expect(beneath.status == 200)
        #expect(
            try beneath.json(Result.self).writes == [
                Result.Write(path: "Doctor Who/02 - Season 14/container.smd", creates: true),
                Result.Write(path: "Doctor Who/container.smd", creates: false),
            ]
        )
        let seriesAfter = try SidecarFile.sidecar(from: Data(contentsOf: seriesSidecar))
        #expect(seriesAfter.container == seriesBefore.container)
        #expect(seriesAfter.children[season14.id] == "02 - Season 14/container.smd")

        // One the series does not name is refused, and writes nothing.
        let season15 = Container(id: ContainerID("0000000000000055")!, type: .season, title: Title("Season 15")!)
        let unnamed = try await create(Create(documents: [xml(season15)], parent: series.id.value))
        #expect(unnamed.status == 422)
        #expect(
            try unnamed.json(Result.self).findings.map(\.text) == [
                "\(series.id) does not name \(season15.id) as a child"
            ]
        )
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("Doctor Who/Season 15").path))

        #expect(try await create(Create(documents: [xml(season15)], parent: "00000000000000ff")).status == 404)
        #expect(try await create(Create(documents: ["<nope/>"])).status == 400)
        #expect(try await create(Create(documents: [xml(season15), xml(season14)])).status == 400, "two tops")

        // A placement into the serial finds it there, and keeps the own fields it was made with.
        var retitled = serial
        retitled.outline = "Nerva Beacon, ten thousand years on"
        let source = Fixture.root.appendingPathComponent("\(UUID().uuidString).mkv")
        try Fixture.mediaBytes.write(to: source)
        try await withClient { client in
            let placed = try await client.send(
                "POST",
                "/v1/libraries/structure/place",
                body: try JSONEncoder().encode(
                    PlaceBody(containers: [series, season, retitled].map(xml), item: "part1", file: source.path)
                ),
                headers: Self.operatorHeaders
            )
            #expect(placed.status == 200)
            let read = try await client.get("\(route)/\(serial.id)").json(Read.self)
            #expect(read.container.outline == nil)
            #expect(read.container.sequences.flatMap(\.items).map(\.presentations.count) == [1, 0])
            #expect(
                try await client.send("DELETE", "/v1/libraries/structure", headers: Self.operatorHeaders).status == 204
            )
        }
        try FileManager.default.removeItem(at: folder)
    }

    @Test func aContainersArtworkIsPutServedAndRemoved() async throws {
        struct Read: Decodable { var artwork: [String] }
        struct Put: Decodable {
            var kind: String
            var format: String
        }
        let operatorHeaders = ["Authorization": "Bearer secret"]
        let container = "/v1/libraries/main/containers/\(Fixture.notorious.id)"
        let poster = "\(container)/artwork/poster"
        let folder = Fixture.root.appendingPathComponent("Library/Notorious (1946)")
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0] + Array(repeating: 0x11, count: 64))
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + Array(repeating: 0x22, count: 64))
        func held() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("poster") }.sorted()
        }
        try await withClient { client in
            #expect(try await client.get(container).json(Read.self).artwork.isEmpty)
            #expect(try await client.get(poster).status == 404)
            #expect(try await client.send("PUT", poster, body: jpeg).status == 401)

            let put = try await client.send("PUT", poster, body: jpeg, headers: operatorHeaders)
            #expect(put.status == 200)
            let answer = try put.json(Put.self)
            #expect(answer.kind == "poster" && answer.format == "jpg")
            #expect(try await client.get(container).json(Read.self).artwork == ["poster"])
            let served = try await client.get(poster)
            #expect(served.status == 200)
            #expect(served.head?.headerFields[.contentType] == "image/jpeg")
            #expect(served.body == jpeg)

            #expect(try await client.send("PUT", poster, body: png, headers: operatorHeaders).status == 200)
            #expect(try held() == ["poster.png"], "a PNG replaces the JPEG")
            #expect(try await client.get(poster).head?.headerFields[.contentType] == "image/png")

            #expect(
                try await client.send("PUT", poster, body: Data("not an image".utf8), headers: operatorHeaders).status
                    == 415
            )
            let huge = Data([0xFF, 0xD8, 0xFF] + Array(repeating: 0, count: Artwork.maximumSize))
            #expect(try await client.send("PUT", poster, body: huge, headers: operatorHeaders).status == 413)
            #expect(try held() == ["poster.png"], "and a refusal changes nothing")
            #expect(
                try await client.send("PUT", "\(container)/artwork/wallpaper", body: jpeg, headers: operatorHeaders)
                    .status == 404
            )
            #expect(
                try await client.send(
                    "PUT",
                    "/v1/libraries/away/containers/\(Fixture.alien.id)/artwork/poster",
                    body: jpeg,
                    headers: operatorHeaders
                ).status == 404
            )

            #expect(try await client.send("DELETE", poster).status == 401)
            #expect(try await client.send("DELETE", poster, headers: operatorHeaders).status == 204)
            #expect(try held().isEmpty)
            #expect(try await client.get(poster).status == 404)
            #expect(
                try await client.send("DELETE", poster, headers: operatorHeaders).status == 204,
                "a removal sent again is answered as the first was"
            )
            #expect(try held().isEmpty)
        }
    }

    @Test func anImageIsHeldByItsDigestForAStoreToPut() async throws {
        struct Held: Decodable {
            var digest: String
            var size: Int
        }
        let operatorHeaders = ["Authorization": "Bearer secret"]
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0] + Array(repeating: 0x33, count: 64))
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + Array(repeating: 0x44, count: 64))
        let digest = BlobStore.digest(of: jpeg)
        let route = "/v1/blobs/\(digest)"
        let blobs = Fixture.root.appendingPathComponent("State/blobs")
        try await withClient { client in
            #expect(try await client.send("PUT", route, body: jpeg).status == 401)
            #expect(try await client.send("GET", route).status == 401)
            #expect(try await client.send("GET", route, headers: operatorHeaders).status == 404)

            let wrong = "/v1/blobs/\(BlobStore.digest(of: png))"
            #expect(try await client.send("PUT", wrong, body: jpeg, headers: operatorHeaders).status == 400)
            #expect(try await client.send("GET", wrong, headers: operatorHeaders).status == 404)
            #expect(try await client.send("GET", route, headers: operatorHeaders).status == 404)

            #expect(try await client.send("PUT", route, body: jpeg, headers: operatorHeaders).status == 204)
            let held = try await client.send("GET", route, headers: operatorHeaders)
            #expect(held.status == 200)
            #expect(try held.json(Held.self).size == jpeg.count)

            #expect(
                try await client.send("PUT", route, body: jpeg, headers: operatorHeaders).status == 204,
                "an image put again is answered as put"
            )
            #expect(try FileManager.default.contentsOfDirectory(atPath: blobs.path) == [digest], "and held once")

            #expect(try await client.send("PUT", "/v1/blobs/nope", body: jpeg, headers: operatorHeaders).status == 400)
            let text = Data("not an image".utf8)
            #expect(
                try await client.send(
                    "PUT",
                    "/v1/blobs/\(BlobStore.digest(of: text))",
                    body: text,
                    headers: operatorHeaders
                )
                .status == 415
            )
            let huge = Data([0xFF, 0xD8, 0xFF] + Array(repeating: 0, count: Artwork.maximumSize))
            #expect(
                try await client.send(
                    "PUT",
                    "/v1/blobs/\(BlobStore.digest(of: huge))",
                    body: huge,
                    headers: operatorHeaders
                )
                .status == 413
            )

            // Put more than a day ago, and named by no store, a blob is no longer held.
            try FileManager.default.setAttributes(
                [.modificationDate: Date().addingTimeInterval(-2 * BlobStore.lifetime)],
                ofItemAtPath: blobs.appendingPathComponent(digest).path
            )
            #expect(try await client.send("GET", route, headers: operatorHeaders).status == 404)
            #expect(try FileManager.default.contentsOfDirectory(atPath: blobs.path).isEmpty)
        }
    }

    @Test func aStoreIsTakenAtOnceAndSaidAtARouteOfItsOwn() async throws {
        struct Record: Decodable {
            var key: String
            var state: String
            var made: Int
            var steps: Int
            var step: Int?
            var reason: String?
        }
        let operatorHeaders = ["Authorization": "Bearer secret"]
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0] + Array(repeating: 0x66, count: 64))
        let digest = BlobStore.digest(of: jpeg)
        let container = Fixture.notorious.id.value
        func body(key: String, kinds: [String]) throws -> Data {
            let steps = kinds.map { kind in
                ["putArtwork": ["container": container, "kind": kind, "image": digest]]
            }
            return try JSONSerialization.data(withJSONObject: ["key": key, "steps": steps])
        }
        func post(
            _ client: TestClient,
            _ path: String,
            _ body: Data,
            _ headers: [String: String] = [:]
        ) async throws -> TestResponse {
            try await client.send(
                "POST",
                path,
                body: body,
                headers: headers.merging(["Content-Type": "application/json"]) { $1 }
            )
        }
        let route = "/v1/libraries/main/stores"
        try await withClient { client in
            #expect(
                try await client.send("PUT", "/v1/blobs/\(digest)", body: jpeg, headers: operatorHeaders).status == 204
            )
            let store = try body(key: "walk-1", kinds: ["poster", "fanart"])
            #expect(try await post(client, route, store, [:]).status == 401)
            let away = try await post(client, "/v1/libraries/nowhere/stores", store, Self.operatorHeaders)
            #expect(away.status == 404, "\(away.status) \(away.bodyText)")
            #expect(
                try await post(client, route, try body(key: "a key", kinds: ["poster"]), Self.operatorHeaders)
                    .status == 400
            )
            // A step of two kinds, or of none, is no step, and nothing is taken.
            let artwork = ["container": container, "kind": "poster", "image": digest]
            for step in [["putArtwork": artwork, "removeArtwork": artwork], [:]] {
                let notOne = try JSONSerialization.data(withJSONObject: ["key": "not-one", "steps": [step]])
                let refused = try await post(client, route, notOne, Self.operatorHeaders)
                #expect(refused.status == 400, "\(refused.status) \(refused.bodyText)")
            }
            #expect(try await client.send("GET", "\(route)/not-one", headers: operatorHeaders).status == 404)

            let taken = try await post(client, route, store, Self.operatorHeaders)
            #expect(taken.status == 202)
            #expect(try taken.json(Record.self).steps == 2)
            // Made by the silo's making of stores, which this suite does not run: the store is said
            // under way at its route, and sent again it is answered, not taken twice.
            let record = try await client.send("GET", "\(route)/walk-1", headers: operatorHeaders).json(Record.self)
            #expect(record.key == "walk-1" && record.state == "underWay" && record.made == 0 && record.step == 0)

            let again = try await post(client, route, store, Self.operatorHeaders)
            #expect(again.status == 200, "the same key and steps answer the store")
            #expect(try again.json(Record.self).state == "underWay")
            let other = try await post(
                client,
                route,
                try body(key: "walk-1", kinds: ["poster"]),
                Self.operatorHeaders
            )
            #expect(other.status == 409)
            #expect(try await client.send("GET", "\(route)/never", headers: operatorHeaders).status == 404)
            #expect(try await client.send("GET", "\(route)/walk-1").status == 401)
        }
    }

    @Test func mediaIsServedWholeAndByRange() async throws {
        try await withClient { client in
            let serial = try await client.get("/v1/containers/0000000000000003")
            let id = try #require(Self.presentationID(in: serial.bodyText, file: "Part One.mkv"))

            let whole = try await client.get("/v1/media/\(id)")
            #expect(whole.status == 200)
            #expect(whole.body == Fixture.mediaBytes)
            #expect(whole.head?.headerFields[.acceptRanges] == "bytes")
            #expect(whole.head?.headerFields[.contentType] == "video/x-matroska")
            #expect(whole.head?.headerFields[.eTag] != nil)

            let part = try await client.get("/v1/media/\(id)", headers: ["Range": "bytes=100-199"])
            #expect(part.status == 206)
            #expect(part.head?.headerFields[.contentRange] == "bytes 100-199/3000")
            #expect(part.body == Fixture.mediaBytes[100...199])

            let tail = try await client.get("/v1/media/\(id)", headers: ["Range": "bytes=2900-"])
            #expect(tail.status == 206)
            #expect(tail.body == Fixture.mediaBytes[2900...])

            let suffix = try await client.get("/v1/media/\(id)", headers: ["Range": "bytes=-10"])
            #expect(suffix.head?.headerFields[.contentRange] == "bytes 2990-2999/3000")

            let beyond = try await client.get("/v1/media/\(id)", headers: ["Range": "bytes=5000-"])
            #expect(beyond.status == 416)
            #expect(beyond.head?.headerFields[.contentRange] == "bytes */3000")

            #expect(try await client.get("/v1/media/0000000000000000").status == 404)
        }
    }

    @Test func rulesetsAreVersionedAndTheOperatorGateHolds() async throws {
        try await withClient { client in
            let body = RulesetDocumentBody(name: "household", document: Fixture.household)
            let refused = try await client.send(
                "PUT",
                "/v1/rulesets/household",
                body: try JSONEncoder().encode(body),
                headers: ["Content-Type": "application/json"]
            )
            #expect(refused.status == 401)
            let wrongToken = try await client.send(
                "PUT",
                "/v1/rulesets/household",
                body: try JSONEncoder().encode(body),
                headers: ["Content-Type": "application/json", "Authorization": "Bearer wrong"]
            )
            #expect(wrongToken.status == 401)

            let operatorHeaders = ["Content-Type": "application/json", "Authorization": "Bearer secret"]
            let first = try await client.send(
                "PUT",
                "/v1/rulesets/household",
                body: try JSONEncoder().encode(body),
                headers: operatorHeaders
            )
            #expect(first.status == 201)
            #expect(try first.json(RulesetDocumentBody.self).version == 1)
            struct Based: Encodable {
                var name = "household"
                var basedOn: Int
                var document: String
            }
            let next = Based(
                basedOn: 1,
                document: Fixture.household.replacingOccurrences(of: "</ruleset>", with: "<!-- next --></ruleset>")
            )
            let second = try await client.send(
                "PUT",
                "/v1/rulesets/household",
                body: try JSONEncoder().encode(next),
                headers: operatorHeaders
            )
            #expect(second.status == 201)
            #expect(try second.json(RulesetDocumentBody.self).version == 2)
            let resent = try await client.send(
                "PUT",
                "/v1/rulesets/household",
                body: try JSONEncoder().encode(next),
                headers: operatorHeaders
            )
            #expect(resent.status == 200, "a store sent again")
            #expect(try resent.json(RulesetDocumentBody.self).version == 2, "is the version the first made")

            let bad = try await client.send(
                "PUT",
                "/v1/rulesets/broken",
                body: try JSONEncoder().encode(
                    RulesetDocumentBody(
                        name: "broken",
                        document:
                            "<ruleset format=\"1\" name=\"b\"><audio><when fact=\"nope\" is=\"1\"/><copy/></audio></ruleset>"
                    )
                ),
                headers: operatorHeaders
            )
            #expect(bad.status == 400)
            #expect(bad.bodyText.contains("not a fact a rule can test"))

            let list = try await client.get("/v1/rulesets")
            #expect(
                try list.json([RulesetDocumentBody].self).filter { $0.name == "household" }
                    .map { "\($0.name)@\($0.version ?? 0)" } == ["household@2"]
            )
            let latest = try await client.get("/v1/rulesets/household")
            #expect(try latest.json(RulesetDocumentBody.self).version == 2)
            let v1 = try await client.get("/v1/rulesets/household?version=1")
            #expect(try v1.json(RulesetDocumentBody.self).document == Fixture.household)
            #expect(try await client.get("/v1/rulesets/household?version=9").status == 404)
            #expect(try await client.get("/v1/rulesets/nothing").status == 404)

            let featurette = InputSpec(streams: [
                InputSpec.Stream(index: 0, kind: .video, codec: "mpeg2video", width: 352, height: 288),
                InputSpec.Stream(index: 1, kind: .audio, codec: "flac", channels: 2),
                InputSpec.Stream(index: 2, kind: .audio, codec: "ac3", channels: 2, marks: [.commentary]),
            ])
            struct Resolve: Encodable {
                var inputs: [InputSpec]
                var kind: String?
                var extra: Bool?
                var mappings: [TrackMapping]
            }
            let resolved = try await client.post(
                "/v1/rulesets/household/resolve",
                json: Resolve(
                    inputs: [featurette],
                    kind: "featurette",
                    extra: true,
                    mappings: [TrackMapping(feature: "c", audio: 2)]
                )
            )
            #expect(resolved.status == 200)
            let recipes = try resolved.json([Recipe].self)
            #expect(recipes.count == 1, "a recipe for each of the ruleset's outputs")
            #expect(recipes[0].decisions.map(\.rule) == ["small-extras", "lossless-main", "commentary"])
            #expect(recipes[0].ruleset.description == "household@2")
            let newer = try await client.send(
                "POST",
                "/v1/rulesets/household/resolve",
                body: Data(#"{ "inputs": [ { "format": 2, "streams": [] } ] }"#.utf8),
                headers: ["Content-Type": "application/json"]
            )
            #expect(newer.status == 400)
            #expect(newer.bodyText.contains("input 1: input spec format 2 is newer than this silo reads (1)"))

            let strict = RulesetDocumentBody(
                name: "strict",
                document: "<ruleset format=\"1\" name=\"strict\"><video><copy/></video></ruleset>"
            )
            _ = try await client.send(
                "PUT",
                "/v1/rulesets/strict",
                body: try JSONEncoder().encode(strict),
                headers: operatorHeaders
            )
            let undecided = try await client.post(
                "/v1/rulesets/strict/resolve",
                json: Resolve(inputs: [featurette], kind: "featurette", mappings: [])
            )
            #expect(undecided.status == 422)
            #expect(undecided.bodyText.contains("no rule decides audio 1"))
        }
    }

    @Test func theDryRunTakesWhetherTheItemIsAnExtra() async throws {
        // After the household ruleset is stored, whose first video rule holds for an extra's
        // narrow video.
        try await withClient { client in
            let narrow = InputSpec(streams: [
                InputSpec.Stream(index: 0, kind: .video, codec: "mpeg2video", width: 352, height: 288),
                InputSpec.Stream(index: 1, kind: .audio, codec: "ac3", channels: 2),
            ])
            struct Resolve: Encodable {
                var inputs: [InputSpec]
                var kind: String?
                var extra: Bool?
            }
            var rules: [String?] = []
            for extra in [true, false, nil] as [Bool?] {
                let resolved = try await client.post(
                    "/v1/rulesets/household/resolve",
                    json: Resolve(inputs: [narrow], kind: "movie", extra: extra)
                )
                #expect(resolved.status == 200)
                rules.append(try resolved.json([Recipe].self).first?.video?.rule)
            }
            #expect(rules == ["small-extras", "#4", "#4"], "left out, the fact is absent and the rule does not hold")
        }
    }

    /// A ruleset that keeps every stream but a dub's, whose audio it makes small.
    static let smallDubs = #"""
        <ruleset format="1" name="dubs"><video><copy/></video><audio id="dub"><when fact="audio.original" is="false"/>\#
        <encode codec="aac" bitrate="160k"/></audio><audio id="rest"><copy/></audio><output container="mkv" defaultAudio="best"/></ruleset>
        """#

    /// The language a title was made in tells an original from a dub, in the dry run and in a binding's
    /// recipe alike, and without it nothing is called a dub.
    @Test func theOriginalLanguageTellsADubFromAnOriginal() async throws {
        try await withClient { client in
            let stored = try await client.send(
                "PUT",
                "/v1/rulesets/dubs",
                body: try JSONEncoder().encode(RulesetDocumentBody(name: "dubs", document: Self.smallDubs)),
                headers: Self.operatorHeaders
            )
            #expect(stored.status == 201)
            let input = #"""
                { "format": 1, "duration": 60, "streams": [
                  { "index": 0, "kind": "video", "codec": "h264", "width": 1920, "height": 1080 },
                  { "index": 1, "kind": "audio", "codec": "ac3", "channels": 2, "language": "ja" },
                  { "index": 2, "kind": "audio", "codec": "ac3", "channels": 2, "language": "en" } ] }
                """#
            func dryRun(_ language: String) async throws -> TestResponse {
                try await client.send(
                    "POST",
                    "/v1/rulesets/dubs/resolve",
                    body: Data(#"{ "inputs": [ \#(input) ]\#(language) }"#.utf8),
                    headers: ["Content-Type": "application/json"]
                )
            }
            let told = try await dryRun(#", "originalLanguage": "ja""#).json([Recipe].self)
            #expect(told.first?.audio.map(\.rule) == ["rest", "dub"])
            #expect(told.first?.defaultAudio == 1, "the choice is in the recipe as the API gives it")
            #expect(told.first?.output.defaultAudio == .best)
            let untold = try await dryRun("").json([Recipe].self)
            #expect(untold.first?.audio.map(\.rule) == ["rest", "rest"])
            let refusedRun = try await dryRun(#", "originalLanguage": "jpn""#)
            #expect(refusedRun.status == 400)
            #expect(refusedRun.bodyText.contains("jpn"))

            let source = try await client.send(
                "POST",
                "/v1/sources",
                body: Data(#"{ "input": \#(input), "key": { "scheme": "discTitle", "value": "a dub" } }"#.utf8),
                headers: Self.operatorHeaders
            ).json(SourceBody.self)
            func bind(_ language: String) async throws -> TestResponse {
                try await client.send(
                    "POST",
                    "/v1/bindings",
                    body: Self.bindingBody(source: source.id, originalLanguage: language),
                    headers: Self.operatorHeaders
                )
            }
            let refused = try await bind("jpn")
            #expect(refused.status == 400)
            #expect(refused.bodyText.contains("jpn"), "named in the refusal")

            let made = try await bind("ja")
            #expect(made.status == 201)
            let binding = try made.json(BindingBody.self)
            let read = try await client.get("/v1/bindings/\(binding.id)").json(BindingBody.self)
            #expect(read.originalLanguage == "ja")
            let applied = try await client.send(
                "POST",
                "/v1/bindings/\(binding.id)/recipes",
                body: Self.application("dubs"),
                headers: Self.operatorHeaders
            )
            let recipe = try SiloClient.decoder.decode([StoredRecipe].self, from: applied.body).first
            #expect(recipe?.facts.audio.map(\.original) == [true, false])
        }
    }

    /// The last walk is read behind the gate, since its findings name paths inside the library, and
    /// nothing starts a walk on request.
    @Test func aScanIsAnOperatorsToo() async throws {
        struct LastWalk: Decodable {
            struct Report: Decodable {
                var read: Int
                var unchanged: Int
                var removed: Int
            }
            var walkedAt: Date
            var available: Bool
            var report: Report
        }
        try await withClient { client in
            #expect(try await client.get("/v1/libraries/main/scan").status == 401)
            #expect(
                try await client.get("/v1/libraries/main/scan", headers: ["Authorization": "Bearer wrong"]).status
                    == 401
            )
            let scan = try await client.get("/v1/libraries/main/scan", headers: ["Authorization": "Bearer secret"])
            #expect(scan.status == 200)
            let walk = try SiloClient.decoder.decode(LastWalk.self, from: scan.body)
            #expect(walk.available)
            #expect(walk.walkedAt <= .now)
            #expect(walk.report.read + walk.report.unchanged == 5, "the boot's walk, whatever has walked since")
            #expect(
                try await client.get("/v1/libraries/other/scan", headers: ["Authorization": "Bearer secret"]).status
                    == 404
            )
            #expect(
                try await client.send("POST", "/v1/libraries/main/scan", headers: ["Authorization": "Bearer secret"])
                    .status != 200,
                "no route walks on request"
            )
        }
    }

    /// A file found gone re-reads its container before the 404, so a file moved is found the first
    /// time anyone trips over it. A container whose sidecar went with it is kept, for the walk to judge
    /// missing.
    @Test func aMissingFileRefreshesItsContainer() async throws {
        try await withClient { client in
            let film = try await client.get("/v1/containers/\(Fixture.brief.id)")
            #expect(film.status == 200)
            let id = try #require(
                try film.json(ContainerJSON.self).sequences.first?.items.first?.presentations.first?.id
            )
            let folder = Fixture.root.appendingPathComponent("Away/Brief Encounter (1945)")
            try FileManager.default.removeItem(at: folder)
            #expect(try await client.get("/v1/media/\(id)").status == 404)
            #expect(
                try await client.get("/v1/containers/\(Fixture.brief.id)").status == 200,
                "the container is kept until the walk judges it"
            )
        }
    }

    /// A presentation's id is what it is: a file moved within its container's folder, its sidecar
    /// edited to name it there, is served by the id it had.
    @Test func aMovedFileIsServedByTheIdItHad() async throws {
        let folder = Fixture.root.appendingPathComponent("Library/Notorious (1946)")
        let sidecar = folder.appendingPathComponent("container.smd")
        let original = try Data(contentsOf: sidecar)
        let (from, to) = ("Notorious - mobile.mkv", "Notorious (moved) - mobile.mkv")
        try await withClient { client in
            let film = try await client.get("/v1/containers/\(Fixture.notorious.id)")
            let id = try #require(Self.presentationID(in: film.bodyText, file: from), "main's, listed first")
            try FileManager.default.moveItem(
                at: folder.appendingPathComponent(from),
                to: folder.appendingPathComponent(to)
            )
            try Data(String(decoding: original, as: UTF8.self).replacingOccurrences(of: from, with: to).utf8)
                .write(to: sidecar)
            let moved = try await client.get("/v1/media/\(id)")
            #expect(moved.status == 200)
            #expect(moved.body == Fixture.mediaBytes)

            try FileManager.default.moveItem(
                at: folder.appendingPathComponent(to),
                to: folder.appendingPathComponent(from)
            )
            try original.write(to: sidecar)
            #expect(try await client.get("/v1/media/\(id)").status == 200, "and back again")
        }
    }

    /// A library whose folder goes is unavailable, not forgotten: its containers stay browsable, its
    /// media answer 503 rather than 404, and when the folder comes back the next request that
    /// reaches for it walks it and is served.
    @Test func aLibraryWhoseFolderGoesIsKeptAndSaysSo() async throws {
        let away = Fixture.root.appendingPathComponent("Away")
        let aside = Fixture.root.appendingPathComponent("Away (unplugged)")
        try await withClient { client in
            let film = try await client.get("/v1/containers/\(Fixture.thirdMan.id)")
            let id = try #require(
                try film.json(ContainerJSON.self).sequences.first?.items.first?.presentations.first?.id
            )
            #expect(try await client.get("/v1/media/\(id)").status == 200)
            let held = try await client.get("/v1/libraries").json([LibraryBody].self).first { $0.id == "away" }?
                .presentations

            try FileManager.default.moveItem(at: away, to: aside)
            var restored = false
            defer { if !restored { try? FileManager.default.moveItem(at: aside, to: away) } }
            #expect(try await client.get("/v1/media/\(id)").status == 503, "not now, rather than not ever")
            let listed = try await client.get("/v1/libraries").json([LibraryBody].self)
            #expect(listed.first { $0.id == "away" }?.available == false)
            #expect(listed.first { $0.id == "away" }?.presentations == held, "its index rows are kept")
            #expect(listed.first { $0.id == "main" }?.available == true, "and the other library is untouched")
            #expect(try await client.get("/v1/containers/\(Fixture.thirdMan.id)").status == 200, "still browsable")

            try FileManager.default.moveItem(at: aside, to: away)
            restored = true
            #expect(try await client.get("/v1/media/\(id)").status == 200, "walked again when it returns")
            #expect(
                try await client.get("/v1/libraries").json([LibraryBody].self).first { $0.id == "away" }?.available
                    == true
            )
        }
    }

    /// A library added over the network lies within the roots `silo.json` names, is walked before the
    /// answer and served without a restart; removed, it is forgotten, and its files stay.
    @Test func aLibraryIsAddedWithinTheRootsAndRemovedLeavingItsFiles() async throws {
        struct NewLibrary: Encodable {
            var id: String
            var path: String
        }
        let media = Fixture.root.appendingPathComponent("Media")
        let settingsFile = Fixture.root.appendingPathComponent("State/settings.json")
        try await withClient { client in
            let films = NewLibrary(id: "films", path: media.appendingPathComponent("films").path)
            #expect(try await client.post("/v1/libraries", json: films).status == 401)

            let added = try await client.post("/v1/libraries", json: films, headers: Self.operatorHeaders)
            #expect(added.status == 201)
            let library = try added.json(LibraryBody.self)
            #expect(library.id == "films")
            #expect(library.available)
            #expect(library.presentations == 1, "walked before the answer")
            #expect(
                try await client.get("/v1/libraries").json([LibraryBody].self).map(\.id).contains("films"),
                "listed without a restart"
            )
            let film = try await client.get("/v1/containers/\(Fixture.casablanca.id)")
            let id = try #require(
                try film.json(ContainerJSON.self).sequences.first?.items.first?.presentations.first?.id
            )
            #expect(try await client.get("/v1/media/\(id)").status == 200, "and served")
            #expect(
                try String(contentsOf: settingsFile, encoding: .utf8).contains(films.path),
                "written to settings.json"
            )

            let before = try Data(contentsOf: settingsFile)
            let again = try await client.post("/v1/libraries", json: films, headers: Self.operatorHeaders)
            #expect(again.status == 200, "an add sent again")
            #expect(try again.json(LibraryBody.self).id == "films", "is the library the first added")
            let elsewhere = NewLibrary(id: "films", path: media.appendingPathComponent("films/Casablanca (1942)").path)
            let taken = try await client.post("/v1/libraries", json: elsewhere, headers: Self.operatorHeaders)
            #expect(taken.status == 409, "the id at another path")
            #expect(taken.bodyText.contains("there is already a library films"))
            let escape = try await client.post(
                "/v1/libraries",
                json: NewLibrary(id: "escape", path: media.appendingPathComponent("escape").path),
                headers: Self.operatorHeaders
            )
            #expect(escape.status == 403, "a link inside a root that leads outside it")
            #expect(escape.bodyText.contains("lies within none of the library roots"))
            #expect(
                try await client.post(
                    "/v1/libraries",
                    json: NewLibrary(id: "outside", path: Fixture.root.appendingPathComponent("Outside").path),
                    headers: Self.operatorHeaders
                ).status == 403
            )
            #expect(
                try await client.post(
                    "/v1/libraries",
                    json: NewLibrary(id: "gone", path: media.appendingPathComponent("gone").path),
                    headers: Self.operatorHeaders
                ).status == 422
            )
            #expect(
                try await client.post(
                    "/v1/libraries",
                    json: NewLibrary(id: "relative", path: "Media/films"),
                    headers: Self.operatorHeaders
                ).status == 422
            )
            #expect(try Data(contentsOf: settingsFile) == before, "nothing refused is written")

            #expect(try await client.send("DELETE", "/v1/libraries/films").status == 401)
            #expect(try await client.send("DELETE", "/v1/libraries/films", headers: Self.operatorHeaders).status == 204)
            #expect(!(try await client.get("/v1/libraries").json([LibraryBody].self).map(\.id).contains("films")))
            #expect(
                try await client.get("/v1/containers/\(Fixture.casablanca.id)").status == 404,
                "its rows leave the index"
            )
            #expect(!(try String(contentsOf: settingsFile, encoding: .utf8).contains(films.path)))
            #expect(
                FileManager.default.fileExists(
                    atPath: media.appendingPathComponent("films/Casablanca (1942)/container.smd").path
                ),
                "and its files stay"
            )
            #expect(
                try await client.send("DELETE", "/v1/libraries/films", headers: Self.operatorHeaders).status == 204,
                "a removal sent again"
            )
            #expect(
                try await client.send("DELETE", "/v1/libraries/never", headers: Self.operatorHeaders).status == 404,
                "and one the silo never served"
            )
        }
    }

    @Test func aLibrarysPathIsCheckedAndItsMissingFoldersMade() async throws {
        struct NewLibrary: Encodable {
            var id: String
            var path: String
            var create: Bool?
        }
        struct Check: Decodable {
            struct Component: Decodable {
                var path: String
                var state: String
            }
            struct Refusal: Decodable {
                var status: Int
                var detail: String
            }
            var path: String
            var components: [Component]
            var root: String?
            var creates: [String]
            var refusal: Refusal?
        }
        let media = Fixture.root.appendingPathComponent("Media")
        let wanted = media.appendingPathComponent("Made/Films")
        try await withClient { client in
            let made = NewLibrary(id: "made", path: wanted.path)
            #expect(try await client.post("/v1/libraries/check", json: made).status == 401)

            let checked = try await client.post("/v1/libraries/check", json: made, headers: Self.operatorHeaders)
            #expect(checked.status == 200)
            let check = try checked.json(Check.self)
            #expect(check.components.suffix(3).map(\.state) == ["folder", "missing", "missing"])
            #expect(check.root == media.path)
            #expect(check.creates == [media.appendingPathComponent("Made").path, wanted.path])
            #expect(check.refusal?.status == 422, "without create, the addition would be refused")
            #expect(
                !FileManager.default.fileExists(atPath: media.appendingPathComponent("Made").path),
                "and checking made nothing"
            )
            let escaping = try await client.post(
                "/v1/libraries/check",
                json: NewLibrary(id: "out", path: media.appendingPathComponent("escape/New").path, create: true),
                headers: Self.operatorHeaders
            )
            #expect(
                try escaping.json(Check.self).refusal?.status == 403,
                "a link that leads outside leads the folders made outside"
            )

            #expect(try await client.post("/v1/libraries", json: made, headers: Self.operatorHeaders).status == 422)
            #expect(
                !FileManager.default.fileExists(atPath: media.appendingPathComponent("Made").path),
                "nothing is made unasked"
            )
            let added = try await client.post(
                "/v1/libraries",
                json: NewLibrary(id: "made", path: wanted.path, create: true),
                headers: Self.operatorHeaders
            )
            #expect(added.status == 201)
            #expect(try added.json(LibraryBody.self).available, "made, added and walked")
            #expect(
                try await client.post(
                    "/v1/libraries",
                    json: NewLibrary(id: "out", path: media.appendingPathComponent("escape/New").path, create: true),
                    headers: Self.operatorHeaders
                ).status == 403
            )
            #expect(
                !FileManager.default.fileExists(atPath: Fixture.root.appendingPathComponent("Outside/New").path),
                "nothing is made outside"
            )
            #expect(try await client.send("DELETE", "/v1/libraries/made", headers: Self.operatorHeaders).status == 204)
        }
    }

    @Test func rangesAreParsedAsTheSpecificationSays() {
        #expect(ByteRange.parse(nil, size: 100) == .whole)
        #expect(ByteRange.parse("bytes=0-49", size: 100) == .part(0, 49))
        #expect(ByteRange.parse("bytes=50-", size: 100) == .part(50, 99))
        #expect(ByteRange.parse("bytes=-10", size: 100) == .part(90, 99))
        #expect(ByteRange.parse("bytes=0-500", size: 100) == .part(0, 99), "an end past the file is clipped")
        #expect(ByteRange.parse("bytes=100-", size: 100) == .unsatisfiable)
        #expect(ByteRange.parse("bytes=0-1,5-6", size: 100) == .whole, "several ranges are served as the whole")
        #expect(ByteRange.parse("items=0-1", size: 100) == .whole)
    }

    struct ContainerJSON: Decodable {
        struct Sequence: Decodable { var items: [Item] }
        struct Item: Decodable { var presentations: [Presentation] }
        struct Presentation: Decodable {
            var id: String
            var file: String
        }
        struct Summary: Decodable { var id: String }
        var library: String
        var sequences: [Sequence]
    }

    private static func presentationID(in json: String, file: String) -> String? {
        let container = try? JSONDecoder().decode(ContainerJSON.self, from: Data(json.utf8))
        return container?.sequences.flatMap(\.items).flatMap(\.presentations).first { $0.file == file }?.id
    }
}

struct LibraryBody: Decodable {
    var id: String
    var containers: Int
    var presentations: Int
    var available: Bool
}

struct PlaceBody: Encodable {
    var containers: [String]
    var item: String
    var alternative: String?
    var profile: String?
    var tracks: [TrackMapping] = []
    var chapters: [Chapter] = []
    var file: String
    var copy: Bool = false
    var dryRun: Bool = false
}

struct PlacementResultBody: Decodable {
    struct Finding: Decodable {
        var severity: String
        var text: String
    }
    var applied: Bool
    var destination: String
    var presentation: String?
    var writes: [String]
    var findings: [Finding]
}

extension ServerTests {
    static let documents = [Fixture.series, Fixture.serial].map {
        String(decoding: ContainerFile.data(for: $0), as: UTF8.self)
    }
    static let operatorHeaders = ["Content-Type": "application/json", "Authorization": "Bearer secret"]

    /// Last in the suite on purpose: it changes the library the tests above count.
    @Test func zPlacementIsShownThenAppliedAndRefusedTheSecondTime() async throws {
        let file = Fixture.root.appendingPathComponent("part2.mkv")
        try Fixture.mediaBytes.write(to: file)
        try await withClient { client in
            var body = PlaceBody(
                containers: Self.documents,
                item: "part2",
                tracks: [TrackMapping(feature: "commentary1", audio: 2)],
                chapters: [Chapter(index: 1, title: "Opening")],
                file: file.path,
                dryRun: true
            )
            #expect(
                try await client.send("POST", "/v1/libraries/main/place", body: try JSONEncoder().encode(body)).status
                    == 401
            )

            let shown = try await client.send(
                "POST",
                "/v1/libraries/main/place",
                body: try JSONEncoder().encode(body),
                headers: Self.operatorHeaders
            )
            #expect(shown.status == 200)
            let dry = try shown.json(PlacementResultBody.self)
            #expect(dry.applied == false)
            #expect(dry.presentation == nil)
            #expect(dry.destination == "Doctor Who (1963)/01 - Pyramids of Mars/Part Two.mkv")
            #expect(dry.writes.last == "update   Doctor Who (1963)/01 - Pyramids of Mars/container.smd")
            #expect(FileManager.default.fileExists(atPath: file.path), "a dry run moves nothing")

            body.dryRun = false
            let placed = try await client.send(
                "POST",
                "/v1/libraries/main/place",
                body: try JSONEncoder().encode(body),
                headers: Self.operatorHeaders
            )
            #expect(placed.status == 200)
            let result = try placed.json(PlacementResultBody.self)
            #expect(result.applied == true)
            #expect(!FileManager.default.fileExists(atPath: file.path), "moved into place")
            let id = try #require(result.presentation)
            let media = try await client.get("/v1/media/\(id)", headers: ["Range": "bytes=0-9"])
            #expect(media.status == 206, "the index learned of it without a scan being asked for")
            let serial = try await client.get("/v1/containers/0000000000000003")
            #expect(serial.bodyText.contains("Part Two.mkv"))
            #expect(serial.bodyText.contains("\"title\":\"Opening\""))

            try Fixture.mediaBytes.write(to: file)
            let again = try await client.send(
                "POST",
                "/v1/libraries/main/place",
                body: try JSONEncoder().encode(body),
                headers: Self.operatorHeaders
            )
            #expect(again.status == 200, "a placement sent again")
            let resent = try again.json(PlacementResultBody.self)
            #expect(resent.applied && resent.presentation == id, "is answered as applied, with its presentation")
            #expect(resent.writes.isEmpty, "and writes nothing")
            #expect(FileManager.default.fileExists(atPath: file.path), "the file offered stays where it was")

            // A file at the destination that no presentation of the sidecar records is not one.
            let stray = Fixture.root.appendingPathComponent(
                "Library/Doctor Who (1963)/01 - Pyramids of Mars/Part Two - mobile.mkv"
            )
            try Fixture.mediaBytes.write(to: stray)
            defer { try? FileManager.default.removeItem(at: stray) }
            var mobile = body
            mobile.profile = "mobile"
            let collided = try await client.send(
                "POST",
                "/v1/libraries/main/place",
                body: try JSONEncoder().encode(mobile),
                headers: Self.operatorHeaders
            )
            #expect(collided.status == 409)
            let refused = try collided.json(PlacementResultBody.self)
            #expect(refused.applied == false)
            #expect(refused.findings.map(\.text).contains("already exists; nothing is overwritten"))
            #expect(FileManager.default.fileExists(atPath: file.path), "a refusal moves nothing")

            let unknownItem = PlaceBody(containers: Self.documents, item: "part9", file: file.path)
            let bad = try await client.send(
                "POST",
                "/v1/libraries/main/place",
                body: try JSONEncoder().encode(unknownItem),
                headers: Self.operatorHeaders
            )
            #expect(bad.status == 400)
            #expect(bad.bodyText.contains("has no item part9"))
            let unreadable = PlaceBody(containers: ["<nope/>"], item: "part2", file: file.path)
            #expect(
                try await client.send(
                    "POST",
                    "/v1/libraries/main/place",
                    body: try JSONEncoder().encode(unreadable),
                    headers: Self.operatorHeaders
                ).status == 400
            )
            #expect(
                try await client.send(
                    "POST",
                    "/v1/libraries/other/place",
                    body: try JSONEncoder().encode(body),
                    headers: Self.operatorHeaders
                ).status == 404
            )
        }
    }
}

/// The job routes, each reaching the transition the service tests cover, over the in-process
/// server and through the client every other participant uses.
extension ServerTests {
    @Test func yJobsAreMadeFromRecipesClaimedAndPlacedOverTheAPI() async throws {
        try await withClient { client in
            let rip = Fixture.root.appendingPathComponent("rip.mkv")
            try Fixture.mediaBytes.write(to: rip)
            let copy = FileRef(holder: "laptop", url: rip, path: rip.path, sizeBytes: 3000, secret: "s3cret")
            // The household ruleset with a mobile output, over whatever version earlier tests left as the head.
            struct Store: Encodable {
                var name = "household"
                var basedOn: Int
                var document = JobServiceTests.Bench.household
            }
            let head = try? await client.get("/v1/rulesets/household").json(RulesetDocumentBody.self).version
            _ = try await client.send(
                "PUT",
                "/v1/rulesets/household",
                body: try JSONEncoder().encode(Store(basedOn: head ?? 0)),
                headers: Self.operatorHeaders
            )

            /// A resolved recipe for part three of the serial, made from a source with the copy given.
            func resolved(copy: FileRef?) async throws -> StoredRecipeBody {
                let source = try await client.post(
                    "/v1/sources",
                    json: SiloClient.NewSource(
                        input: JobServiceTests.Bench.input,
                        key: JobServiceTests.Bench.key(),
                        copy: copy
                    ),
                    headers: Self.operatorHeaders
                ).json(SourceBody.self)
                let binding = try await client.post(
                    "/v1/bindings",
                    json: SiloClient.NewBinding(
                        library: "main",
                        containers: Self.documents,
                        item: "part3",
                        tracks: [TrackMapping(feature: "commentary1", audio: 2)],
                        segments: [Binding.Segment(source: source.id)]
                    ),
                    headers: Self.operatorHeaders
                ).json(BindingBody.self)
                let application = Application(
                    ruleset: "household",
                    outputs: [Application.OutputChoice(profile: "mobile")]
                )
                return try #require(
                    try await client.post(
                        "/v1/bindings/\(binding.id)/recipes",
                        json: application,
                        headers: Self.operatorHeaders
                    ).json([StoredRecipeBody].self).first
                )
            }
            let recipe = try await resolved(copy: copy)
            struct NewJob: Encodable { var recipe: String }

            #expect(try await client.post("/v1/jobs", json: NewJob(recipe: recipe.id)).status == 401)
            #expect(
                try await client.post("/v1/jobs", json: NewJob(recipe: "nothing"), headers: Self.operatorHeaders).status
                    == 404
            )
            let created = try await client.post(
                "/v1/jobs",
                json: NewJob(recipe: recipe.id),
                headers: Self.operatorHeaders
            )
            #expect(created.status == 201)
            let job = try SiloClient.decoder.decode(Job.self, from: created.body)
            #expect(job.state == .pending)
            #expect(job.recipe == recipe.id)
            #expect(job.requirements == ["aac", "flac"])
            #expect(try await client.get("/v1/recipes/\(recipe.id)").json(StoredRecipeBody.self).state == "committed")
            let again = try await client.post(
                "/v1/jobs",
                json: NewJob(recipe: recipe.id),
                headers: Self.operatorHeaders
            )
            #expect(again.status == 200, "one recipe, one job")
            #expect(try SiloClient.decoder.decode(Job.self, from: again.body).id == job.id, "answered with the job")
            #expect(try await client.get("/v1/jobs?state=pending").bodyText.contains(job.id))
            let held = try await client.send("DELETE", "/v1/libraries/main", headers: Self.operatorHeaders)
            #expect(held.status == 409, "a live job files into the library")
            #expect(held.bodyText.contains(job.id))
            #expect(try await client.get("/v1/jobs?state=placed").bodyText == "[]")
            #expect(try await client.get("/v1/jobs/nothing").status == 404)

            let unheld = try await resolved(copy: nil)
            let refused = try await client.post(
                "/v1/jobs",
                json: NewJob(recipe: unheld.id),
                headers: Self.operatorHeaders
            )
            #expect(refused.status == 409)
            #expect(refused.bodyText.contains("has no copy; no node could fetch it"))
            #expect(try await client.get("/v1/recipes/\(unheld.id)").json(StoredRecipeBody.self).state == "resolved")

            struct Claim: Encodable {
                var node: String
                var capabilities: [String]
            }
            let nothing = try await client.post(
                "/v1/jobs/claim",
                json: Claim(node: "box", capabilities: ["flac"]),
                headers: ["Authorization": "Bearer secret"]
            )
            #expect(nothing.status == 200)
            #expect(nothing.bodyText == "{}")
            let claim = try await client.post(
                "/v1/jobs/claim",
                json: Claim(node: "box", capabilities: ["flac", "aac"]),
                headers: ["Authorization": "Bearer secret"]
            )
            #expect(claim.status == 200)
            #expect(claim.bodyText.contains("s3cret"), "the claiming node is handed the source's secret")
            struct ClaimBody: Decodable {
                var job: Job
                var recipe: StoredRecipeBody
                var segments: [ClaimedSegment]
            }
            let claimed = try SiloClient.decoder.decode(ClaimBody.self, from: claim.body)
            #expect(claimed.job.id == job.id)
            #expect(claimed.recipe.id == recipe.id)
            #expect(claimed.segments.map(\.copy) == [copy], "the segment's copy, whole")

            let progress = try await client.send(
                "POST",
                "/v1/jobs/\(job.id)/progress",
                body: try SiloClient.encoder.encode(JobProgress(fraction: 0.25)),
                headers: ["Content-Type": "application/json", "Authorization": "Bearer secret"]
            )
            #expect(progress.bodyText == "{\"state\":\"encoding\"}")
            #expect(
                try await client.send("POST", "/v1/jobs/\(job.id)/retry", headers: ["Authorization": "Bearer secret"])
                    .status == 409
            )

            let output = Fixture.root.appendingPathComponent("encoded-\(job.id).mkv")
            try Fixture.mediaBytes.write(to: output)
            struct Complete: Encodable {
                var output: FileRef
                var result: EncodeResult
            }
            let completed = try await client.post(
                "/v1/jobs/\(job.id)/complete",
                json: Complete(
                    output: FileRef(holder: "box", url: output, path: output.path, secret: ""),
                    result: EncodeResult(streams: ["video h264", "audio flac", "audio aac"], layoutMatched: true)
                ),
                headers: ["Authorization": "Bearer secret"]
            )
            #expect(completed.status == 200)
            #expect(try SiloClient.decoder.decode(Job.self, from: completed.body).state == .encoded)

            let placed = try await client.send(
                "POST",
                "/v1/jobs/\(job.id)/place",
                headers: ["Authorization": "Bearer secret"]
            )
            #expect(placed.status == 200)
            let done = try SiloClient.decoder.decode(Job.self, from: placed.body)
            #expect(done.state == .placed)
            #expect(done.placement?.destination == "Doctor Who (1963)/01 - Pyramids of Mars/Part Three - mobile.mkv")
            let id = try #require(done.placement?.presentation)
            #expect(try await client.get("/v1/media/\(id)", headers: ["Range": "bytes=0-9"]).status == 206)
            let placedAgain = try await client.send(
                "POST",
                "/v1/jobs/\(job.id)/place",
                headers: ["Authorization": "Bearer secret"]
            )
            #expect(placedAgain.status == 200, "a place sent again")
            #expect(try SiloClient.decoder.decode(Job.self, from: placedAgain.body) == done, "is the job as placed")
            #expect(
                try await client.send("POST", "/v1/jobs/\(job.id)/cancel", headers: ["Authorization": "Bearer secret"])
                    .status == 409
            )
        }
    }

    @Test func yTrialsAreListedServedAndDeletedOverTheAPI() async throws {
        try await withClient { client in
            let rip = Fixture.root.appendingPathComponent("trial-rip.mkv")
            try Fixture.mediaBytes.write(to: rip)
            let ruleset = RulesetDocumentBody(name: "household", document: JobServiceTests.Bench.household)
            _ = try await client.send(
                "PUT",
                "/v1/rulesets/household",
                body: try JSONEncoder().encode(ruleset),
                headers: Self.operatorHeaders
            )
            let source = try await client.post(
                "/v1/sources",
                json: SiloClient.NewSource(
                    input: JobServiceTests.Bench.input,
                    key: JobServiceTests.Bench.key(),
                    copy: FileRef(holder: "laptop", url: rip, path: rip.path, secret: "s")
                ),
                headers: Self.operatorHeaders
            ).json(SourceBody.self)
            let binding = try await client.post(
                "/v1/bindings",
                json: SiloClient.NewBinding(
                    library: "main",
                    containers: Self.documents,
                    item: "part3",
                    tracks: [TrackMapping(feature: "commentary1", audio: 2)],
                    segments: [Binding.Segment(source: source.id)]
                ),
                headers: Self.operatorHeaders
            ).json(BindingBody.self)
            let recipe = try #require(
                try await client.post(
                    "/v1/bindings/\(binding.id)/recipes",
                    json: Application(ruleset: "household"),
                    headers: Self.operatorHeaders
                ).json([StoredRecipeBody].self).first
            )

            struct NewJob: Encodable {
                var recipe: String
                var trial: Bool
            }
            let created = try await client.post(
                "/v1/jobs",
                json: NewJob(recipe: recipe.id, trial: true),
                headers: Self.operatorHeaders
            )
            #expect(created.status == 201)
            let job = try SiloClient.decoder.decode(Job.self, from: created.body)
            #expect(job.trial)

            struct Claim: Encodable {
                var node: String
                var capabilities: [String]
            }
            #expect(
                try await client.post(
                    "/v1/jobs/claim",
                    json: Claim(node: "box", capabilities: ["flac", "aac"]),
                    headers: ["Authorization": "Bearer secret"]
                ).bodyText.contains(job.id)
            )
            let output = Fixture.root.appendingPathComponent("trial-\(job.id).mkv")
            try Fixture.mediaBytes.write(to: output)
            struct Complete: Encodable {
                var output: FileRef
                var result: EncodeResult
            }
            _ = try await client.post(
                "/v1/jobs/\(job.id)/complete",
                json: Complete(
                    output: FileRef(holder: "box", url: output, path: output.path, secret: ""),
                    result: EncodeResult(streams: ["video h264"], layoutMatched: true)
                ),
                headers: ["Authorization": "Bearer secret"]
            )
            // The fetch follows the completion; asking again waits for it, or makes it.
            let fetched = try await client.send("POST", "/v1/trials/\(job.id)/fetch", headers: Self.operatorHeaders)
            #expect(fetched.status == 200)
            var trials = try await client.get("/v1/trials").bodyText
            for _ in 0..<100 where !trials.contains(job.id) {
                try await Task.sleep(for: .milliseconds(10))
                trials = try await client.get("/v1/trials").bodyText
            }
            struct Trial: Decodable {
                var job: String
                var ruleset: String
                var version: Int?
                var branch: String?
                var binding: String
            }
            let listed = try SiloClient.decoder.decode([Trial].self, from: Data(trials.utf8))
            #expect(listed.map(\.job) == [job.id])
            #expect(
                listed.first?.ruleset == "household" && listed.first?.branch == "standard"
                    && listed.first?.binding == binding.id
            )
            #expect(try await client.get("/v1/trials?branch=trial").bodyText == "[]", "filtered by branch")

            #expect(try await client.get("/v1/trials/\(job.id)/file", headers: ["Range": "bytes=0-9"]).status == 206)
            #expect(
                try await client.send("POST", "/v1/jobs/\(job.id)/place", headers: Self.operatorHeaders).bodyText
                    .contains("a trial is never placed")
            )
            #expect(try await client.send("DELETE", "/v1/trials/\(job.id)").status == 401)
            #expect(
                try await client.send("DELETE", "/v1/trials/\(job.id)", headers: Self.operatorHeaders).status == 204
            )
            #expect(try await client.get("/v1/trials").bodyText == "[]")
            #expect(try await client.get("/v1/trials/\(job.id)/file").status == 404)
            #expect(
                try await client.send("DELETE", "/v1/trials/\(job.id)", headers: Self.operatorHeaders).status == 204,
                "a trial deleted again"
            )
        }
    }
}

/// The node routes: a node's own two, the operator's three, and the node gate on the job routes.
extension ServerTests {
    @Test func xNodesRegisterAreApprovedAndTakeWorkWithTheirToken() async throws {
        try await withClient { client in
            let registration = NodeRegistration(
                id: "node-1",
                secret: "s3cret",
                name: "box",
                platform: "Linux",
                capabilities: ["flac", "aac"],
                ffmpegVersion: "ffmpeg 7",
                cores: 4
            )
            let registered = try await client.post("/v1/nodes", json: registration)
            #expect(registered.status == 201)
            #expect(try SiloClient.decoder.decode(Node.self, from: registered.body).state == .pending)
            #expect(
                try await client.post(
                    "/v1/nodes",
                    json: NodeRegistration(
                        id: "node-1",
                        secret: "wrong",
                        name: "box",
                        platform: "Linux",
                        capabilities: []
                    )
                ).status == 403
            )

            #expect(try await client.get("/v1/nodes").status == 401)
            let listed = try await client.get("/v1/nodes", headers: ["Authorization": "Bearer secret"])
            #expect(try SiloClient.decoder.decode([Node].self, from: listed.body).map(\.id).contains("node-1"))

            let pending = try await client.get("/v1/nodes/node-1", headers: ["x-silo-node-secret": "s3cret"])
            #expect(pending.status == 200)
            #expect(try SiloClient.decoder.decode(NodeStatus.self, from: pending.body).token == nil)
            #expect(try await client.get("/v1/nodes/node-1", headers: ["x-silo-node-secret": "wrong"]).status == 403)
            #expect(try await client.get("/v1/nodes/node-9", headers: ["x-silo-node-secret": "s3cret"]).status == 404)

            struct Claim: Encodable {
                var node: String
                var capabilities: [String]
            }
            #expect(
                try await client.post("/v1/jobs/claim", json: Claim(node: "node-1", capabilities: ["flac"])).status
                    == 401,
                "no token yet"
            )

            #expect(try await client.send("POST", "/v1/nodes/node-1/approve").status == 401)
            #expect(
                try await client.send("POST", "/v1/nodes/node-1/approve", headers: ["Authorization": "Bearer secret"])
                    .status == 200
            )
            let approved = try await client.get("/v1/nodes/node-1", headers: ["x-silo-node-secret": "s3cret"])
            let token = try #require(try SiloClient.decoder.decode(NodeStatus.self, from: approved.body).token)

            let claim = try await client.post(
                "/v1/jobs/claim",
                json: Claim(node: "node-1", capabilities: ["flac"]),
                headers: ["Authorization": "Bearer \(token)"]
            )
            #expect(claim.status == 200, "the node's token passes the node gate")
            #expect(
                try SiloClient.decoder.decode(
                    NodeStatus.self,
                    from: try await client.get("/v1/nodes/node-1", headers: ["x-silo-node-secret": "s3cret"]).body
                ).token == nil,
                "no token once the node has used one"
            )
            #expect(
                try await client.post(
                    "/v1/jobs/claim",
                    json: Claim(node: "node-1", capabilities: ["flac"]),
                    headers: ["Authorization": "Bearer nope"]
                ).status == 401
            )
            #expect(
                try await client.send("POST", "/v1/jobs/nothing/cancel", headers: ["Authorization": "Bearer \(token)"])
                    .status == 401,
                "a node's token does not pass the operator's gate"
            )

            #expect(
                try await client.send("POST", "/v1/nodes/node-1/revoke", headers: ["Authorization": "Bearer secret"])
                    .status == 200
            )
            #expect(
                try await client.post(
                    "/v1/jobs/claim",
                    json: Claim(node: "node-1", capabilities: ["flac"]),
                    headers: ["Authorization": "Bearer \(token)"]
                ).status == 401,
                "revoked at once"
            )
        }
    }
}

/// The server's own route, open to anything that asks: its id, its name and its bootstrap state.
extension ServerTests {
    @Test func theServerRouteAnswersOpenly() async throws {
        try await withClient { client in
            let server = try await client.get("/v1/server")
            #expect(server.status == 200)
            struct Info: Decodable, Equatable {
                var id: String
                var name: String
                var bootstrap: Bool
            }
            let info = try SiloClient.decoder.decode(Info.self, from: server.body)
            #expect(info.id == info.id.lowercased() && UUID(uuidString: info.id) != nil)
            #expect(info.name.hasPrefix("Silo on "))
            #expect(info.bootstrap == false, "the suite's state directory arrives with a credential")
            #expect(
                try SiloClient.decoder.decode(Info.self, from: server.body) == info,
                "the same boot answers the same"
            )
        }
    }

    @Test func theSettingsAreReportedAndPatchedWhole() async throws {
        struct Report: Decodable {
            struct Editable: Decodable, Equatable {
                var name: String
                var embeddedNode: Bool
                var advertise: Bool
                var libraries: [Library]
            }
            struct Library: Decodable, Equatable {
                var id: String
                var path: String
            }
            struct ReadOnly: Decodable {
                var serverID: String
                var host: String
                var port: Int
                var libraryRoots: [String]
                var stateDirectory: String
            }
            var editable: Editable
            var readOnly: ReadOnly
        }
        let state = Fixture.root.appendingPathComponent("State")
        try await withClient { client in
            #expect(try await client.get("/v1/settings").status == 401)
            let operatorHeaders = ["Content-Type": "application/json", "Authorization": "Bearer secret"]

            let read = try await client.send("GET", "/v1/settings", headers: operatorHeaders)
            #expect(read.status == 200)
            let before = try read.json(Report.self)
            #expect(before.editable.name.hasPrefix("Silo on "))
            #expect(before.editable.embeddedNode == false)
            #expect(before.readOnly.stateDirectory == state.path, "where the reset file goes")
            #expect(before.readOnly.port == 8742)
            struct Info: Decodable {
                var id: String
                var name: String
            }
            #expect(before.readOnly.serverID == (try await client.get("/v1/server").json(Info.self)).id)
            #expect(before.readOnly.libraryRoots == [Fixture.root.appendingPathComponent("Media").path])
            #expect(
                before.editable.libraries == [
                    Report.Library(id: "main", path: Fixture.root.appendingPathComponent("Library").path),
                    Report.Library(id: "away", path: Fixture.root.appendingPathComponent("Away").path),
                ]
            )

            let refused = try await client.send(
                "PATCH",
                "/v1/settings",
                body: Data(#"{"name": "  ", "advertise": false}"#.utf8),
                headers: operatorHeaders
            )
            #expect(refused.status == 400)
            #expect(refused.bodyText.contains("the name cannot be empty"))
            let unchanged = try await client.send("GET", "/v1/settings", headers: operatorHeaders).json(Report.self)
            #expect(unchanged.editable == before.editable, "a refused patch changes nothing")

            let patched = try await client.send(
                "PATCH",
                "/v1/settings",
                body: Data(#"{"name": "Living Room Silo"}"#.utf8),
                headers: operatorHeaders
            )
            #expect(patched.status == 200)
            #expect(
                try patched.json(Report.self).editable
                    == Report.Editable(
                        name: "Living Room Silo",
                        embeddedNode: false,
                        advertise: before.editable.advertise,
                        libraries: before.editable.libraries
                    )
            )
            #expect(
                try await client.get("/v1/server").json(Info.self).name == "Living Room Silo",
                "the server goes by it at once"
            )
            let onDisk = try JSONDecoder().decode(
                [String: JSONValue].self,
                from: Data(contentsOf: state.appendingPathComponent("settings.json"))
            )
            #expect(onDisk["name"] == .string("Living Room Silo"), "written to settings.json, so it survives a restart")

            let restored = try await client.send(
                "PATCH",
                "/v1/settings",
                body: try JSONEncoder().encode(["name": before.editable.name]),
                headers: operatorHeaders
            )
            #expect(restored.status == 200)
        }
    }
}

/// The verify-access route: it names what its bearer amounts to and nothing else — 401 for
/// anything that is neither, with an empty body, and never the id, the name, or the subsystem's
/// health. The suite's environment sets a token, so no staged passkey exists here to ask after:
/// the pending answer is pinned at the service in `SetupTests`.
extension ServerTests {
    @Test func theVerifyRouteAnswersOnlyTheOperator() async throws {
        try await withClient { client in
            let verified = try await client.get("/v1/operator", headers: ["Authorization": "Bearer secret"])
            #expect(verified.status == 200)
            #expect(verified.bodyText == #"{"phase":"active"}"#, "the bearer's standing, and none of the server's")

            let refused = try await client.get("/v1/operator")
            #expect(refused.status == 401, "no bearer is refused")
            #expect(refused.body.isEmpty, "a refusal tells nothing")
            let wrong = try await client.get("/v1/operator", headers: ["Authorization": "Bearer wrong"])
            #expect(wrong.status == 401, "a refused bearer is refused")
            #expect(wrong.body.isEmpty)
        }
    }
}

/// The setup pair, shut from the very first boot: the suite's environment sets a token, so the
/// server is never in bootstrap, staging is gone for good, and nothing is ever staged to confirm.
/// The open pair's life — six scenarios of it — is pinned at the service in `SetupTests`.
extension ServerTests {
    @Test func theSetupPairStaysShutWhereACredentialStands() async throws {
        try await withClient { client in
            struct Setup: Encodable { var passkey: String }
            let stage = try await client.post("/v1/setup", json: Setup(passkey: "horse-battery"))
            #expect(stage.status == 410, "a token in the environment means staging is gone")
            let confirm = try await client.send(
                "POST",
                "/v1/setup/confirm",
                headers: ["Authorization": "Bearer horse-battery"]
            )
            #expect(confirm.status == 404, "nothing was ever staged")
        }
    }
}

extension ServerTests {
    /// A source as the API renders it, enough to check what came back.
    struct SourceBody: Decodable {
        struct Copy: Decodable {
            var holder: String
            var url: String
            var secret: String?
        }
        var id: String
        var copies: [Copy]
    }

    static func registration(
        key: String?,
        scheme: String = "discTitle",
        copyOn node: String?,
        extraAudio: Bool = false
    ) -> Data {
        let audio = extraAudio ? #", { "index": 2, "kind": "audio", "codec": "ac3", "channels": 2 }"# : ""
        let keyJSON = key.map { #", "key": { "scheme": "\#(scheme)", "value": "\#($0)" }"# } ?? ""
        let copyJSON =
            node.map {
                #", "copy": { "holder": "\#($0)", "url": "http://\#($0).local:8743/files/t.mkv", "secret": "s-\#($0)" }"#
            } ?? ""
        return Data(
            """
            { "input": { "format": 1, "streams": [
                { "index": 0, "kind": "video", "codec": "h264", "width": 1920, "height": 1080, "frameRate": "24000/1001" },
                { "index": 1, "kind": "audio", "codec": "truehd", "channels": 8, "language": "en" }\(audio)
            ] }\(keyJSON)\(copyJSON) }
            """.utf8
        )
    }

    @Test func sourcesAreRegisteredOnceAndTheirCopiesKept() async throws {
        try await withClient { client in
            let json = ["Content-Type": "application/json"]
            let refused = try await client.send(
                "POST",
                "/v1/sources",
                body: Self.registration(key: "3F1AC2E9/00004", copyOn: nil),
                headers: json
            )
            #expect(refused.status == 401, "registering is the operator's")

            let registered = try await client.get("/v1/sources").json([SourceBody].self).count
            let keyless = try await client.send(
                "POST",
                "/v1/sources",
                body: Self.registration(key: nil, copyOn: "ripper"),
                headers: Self.operatorHeaders
            )
            #expect(keyless.status == 400)
            #expect(keyless.bodyText.contains("a source is registered with its natural key"))
            #expect(
                try await client.get("/v1/sources").json([SourceBody].self).count == registered,
                "and nothing is registered"
            )

            let first = try await client.send(
                "POST",
                "/v1/sources",
                body: Self.registration(key: "3F1AC2E9/00004", copyOn: "ripper"),
                headers: Self.operatorHeaders
            )
            #expect(first.status == 201)
            let source = try first.json(SourceBody.self)
            #expect(source.copies.map(\.holder) == ["ripper"])
            #expect(
                first.bodyText.contains("\"frameRate\":\"24000\\/1001\"")
                    || first.bodyText.contains("\"frameRate\":\"24000/1001\"")
            )

            let again = try await client.send(
                "POST",
                "/v1/sources",
                body: Self.registration(key: "3F1AC2E9/00004", copyOn: "laptop"),
                headers: Self.operatorHeaders
            )
            #expect(again.status == 200, "the natural key finds the source already registered")
            #expect(try again.json(SourceBody.self).id == source.id)
            #expect(Set(try again.json(SourceBody.self).copies.map(\.holder)) == ["ripper", "laptop"])

            let otherwise = try await client.send(
                "POST",
                "/v1/sources",
                body: Self.registration(key: "3F1AC2E9/00004", copyOn: nil, extraAudio: true),
                headers: Self.operatorHeaders
            )
            #expect(otherwise.status == 409)
            #expect(otherwise.bodyText.contains("with a different input spec"))

            let hash = String(repeating: "c", count: 64)
            let hashed = try await client.send(
                "POST",
                "/v1/sources",
                body: Self.registration(key: hash, scheme: "sha256", copyOn: "ripper"),
                headers: Self.operatorHeaders
            )
            let resent = try await client.send(
                "POST",
                "/v1/sources",
                body: Self.registration(key: hash, scheme: "sha256", copyOn: "ripper"),
                headers: Self.operatorHeaders
            )
            #expect(hashed.status == 201)
            #expect(resent.status == 200, "a registration sent again")
            #expect(
                try resent.json(SourceBody.self).id == hashed.json(SourceBody.self).id,
                "is the source the first made"
            )
            #expect(try resent.json(SourceBody.self).copies.map(\.holder) == ["ripper"])
            #expect(
                try await client.get("/v1/sources").json([SourceBody].self).count == registered + 2,
                "of the two files"
            )

            let misspelt = Data(
                #"{ "input": { "format": 1, "streams": [ { "index": 0, "kind": "video", "codec": "h264", "width": 1, "height": 1, "intelaced": true } ] }, "key": { "scheme": "discTitle", "value": "misspelt" } }"#
                    .utf8
            )
            let bad = try await client.send("POST", "/v1/sources", body: misspelt, headers: Self.operatorHeaders)
            #expect(bad.status == 400)
            #expect(bad.bodyText.contains("streams[0].intelaced is not a field of an input spec"))
            let newer = try await client.send(
                "POST",
                "/v1/sources",
                body: Data(
                    #"{ "input": { "format": 2, "streams": [], "segments": [] }, "key": { "scheme": "discTitle", "value": "newer" } }"#
                        .utf8
                ),
                headers: Self.operatorHeaders
            )
            #expect(newer.status == 400)
            #expect(
                newer.bodyText.contains("input spec format 2 is newer than this silo reads (1)"),
                "newer, not unknown field"
            )

            let read = try await client.get("/v1/sources/\(source.id)")
            #expect(read.status == 200, "sources are read openly")
            #expect(
                try read.json(SourceBody.self).copies.allSatisfy { $0.secret == nil },
                "and never with a copy's secret"
            )
            #expect(!read.bodyText.contains("s-ripper"))
            #expect(try await client.get("/v1/sources").json([SourceBody].self).contains { $0.id == source.id })
            #expect(try await client.get("/v1/sources/nothing").status == 404)

            let gone = try await client.send(
                "DELETE",
                "/v1/sources/\(source.id)/copies/ripper",
                headers: Self.operatorHeaders
            )
            #expect(gone.status == 200)
            #expect(try gone.json(SourceBody.self).copies.map(\.holder) == ["laptop"])
            let last = try await client.send(
                "DELETE",
                "/v1/sources/\(source.id)/copies/laptop",
                headers: Self.operatorHeaders
            )
            #expect(try last.json(SourceBody.self).copies.isEmpty)
            #expect(
                try await client.get("/v1/sources/\(source.id)").status == 200,
                "a source whose last copy goes is kept"
            )

            let copy = Data(
                #"{ "holder": "ripper", "url": "http://ripper.local:8743/files/t.mkv", "secret": "s2" }"#.utf8
            )
            let held = try await client.send(
                "POST",
                "/v1/sources/\(source.id)/copies",
                body: copy,
                headers: Self.operatorHeaders
            )
            #expect(held.status == 200)
            #expect(try held.json(SourceBody.self).copies.map(\.holder) == ["ripper"])
            #expect(
                try await client.send("POST", "/v1/sources/nothing/copies", body: copy, headers: Self.operatorHeaders)
                    .status == 404
            )
            #expect(
                try await client.send("POST", "/v1/sources/\(source.id)/copies", body: copy, headers: json).status
                    == 401
            )
        }
    }
}

extension ServerTests {
    struct BindingBody: Decodable {
        var id: String
        var segments: [Binding.Segment]
        var names: [TrackName]?
        var originalLanguage: String?
        var recipes: [String]
    }
    struct StoredRecipeBody: Decodable {
        var id: String
        var binding: String
        var state: String
        var recipe: Recipe
    }
    struct BindingRulesBody: Decodable {
        var activeVersion: Int?
        var document: String?
        var versions: [Int]
    }

    /// A ruleset of two outputs, whose mobile output scales its video.
    static let twoOutputs = """
        <ruleset format="1" name="two">
            <video id="mobile-video"><when fact="profile" is="mobile"/><encode codec="libx264"><scale height="720"/></encode></video>
            <video><copy/></video>
            <audio id="lossless-main"><when fact="audio.lossless" is="true"/><encode codec="flac"/></audio>
            <audio><copy/></audio>
            <output container="mkv"/>
            <output profile="mobile" container="matroska"/>
        </ruleset>
        """

    static func bindingBody(
        source: String,
        chapters: (Int, Int)? = nil,
        item: String = "part2",
        documents: [String] = Self.documents,
        names: String = "[]",
        trackNames: String? = nil,
        originalLanguage: String? = nil
    ) -> Data {
        let documents = String(decoding: try! JSONEncoder().encode(documents), as: UTF8.self)
        let span = chapters.map { #", "chapters": { "from": \#($0.0), "to": \#($0.1) }"# } ?? ""
        let language = originalLanguage.map { #""originalLanguage": "\#($0)","# } ?? ""
        let tracks = trackNames.map { #""names": \#($0),"# } ?? ""
        return Data(
            """
            { "library": "main", "containers": \(documents), "item": "\(item)", \(language) \(tracks)
              "tracks": [ { "feature": "commentary1", "audio": 2 } ], "chapters": \(names),
              "segments": [ { "source": "\(source)"\(span) } ] }
            """.utf8
        )
    }

    static func application(_ ruleset: String, version: Int? = nil, outputs: String? = nil) -> Data {
        Data(
            #"{ "ruleset": "\#(ruleset)"\#(version.map { ", \"version\": \($0)" } ?? "")\#(outputs.map { ", \"outputs\": \($0)" } ?? "") }"#
                .utf8
        )
    }

    @Test func entriesAreBoundAndRulesetsAppliedToThem() async throws {
        try await withClient { client in
            let ruleset = RulesetDocumentBody(name: "two", document: Self.twoOutputs)
            let stored = try await client.send(
                "PUT",
                "/v1/rulesets/two",
                body: try JSONEncoder().encode(ruleset),
                headers: Self.operatorHeaders
            )
            let version = try stored.json(RulesetDocumentBody.self).version!
            let spec = #"""
                { "input": { "format": 1, "duration": 5990.4,
                  "chapters": [ { "index": 1, "start": 0 }, { "index": 2, "start": 1497.6 }, { "index": 3, "start": 2995.2 } ],
                  "streams": [
                    { "index": 0, "kind": "video", "codec": "mpeg2video", "width": 720, "height": 576 },
                    { "index": 1, "kind": "audio", "codec": "pcm_s16le", "channels": 2, "language": "en" },
                    { "index": 2, "kind": "audio", "codec": "ac3", "channels": 2, "language": "en" } ] },
                  "key": { "scheme": "discTitle", "value": "two outputs" } }
                """#
            let source = try await client.send(
                "POST",
                "/v1/sources",
                body: Data(spec.utf8),
                headers: Self.operatorHeaders
            ).json(SourceBody.self)

            let refused = try await client.send(
                "POST",
                "/v1/bindings",
                body: Self.bindingBody(source: source.id, chapters: (2, 2)),
                headers: ["Content-Type": "application/json"]
            )
            #expect(refused.status == 401, "binding is the operator's")

            let made = try await client.send(
                "POST",
                "/v1/bindings",
                body: Self.bindingBody(source: source.id, chapters: (2, 2)),
                headers: Self.operatorHeaders
            )
            #expect(made.status == 201)
            let binding = try made.json(BindingBody.self)
            #expect(
                binding.segments == [Binding.Segment(source: source.id, chapters: Binding.ChapterSpan(from: 2, to: 2))]
            )
            #expect(binding.recipes.isEmpty, "making a binding resolves nothing")
            let remade = try await client.send(
                "POST",
                "/v1/bindings",
                body: Self.bindingBody(source: source.id, chapters: (2, 2)),
                headers: Self.operatorHeaders
            )
            #expect(remade.status == 200, "a binding sent again")
            #expect(try remade.json(BindingBody.self).id == binding.id, "is the binding the first made")

            let applied = try await client.send(
                "POST",
                "/v1/bindings/\(binding.id)/recipes",
                body: Self.application("two"),
                headers: Self.operatorHeaders
            )
            #expect(applied.status == 201)
            let resolved = try applied.json([StoredRecipeBody].self)
            #expect(resolved.map(\.state) == ["resolved", "resolved"])
            #expect(
                resolved.map(\.recipe.output) == [
                    OutputPolicy(container: "mkv"), OutputPolicy(profile: "mobile", container: "matroska"),
                ]
            )
            #expect(
                resolved.map(\.recipe.ruleset.description) == ["two@\(version)", "two@\(version)"],
                "each recipe records what made it"
            )
            #expect(resolved[0].recipe.video?.action == .copy)
            #expect(resolved[1].recipe.video?.rule == "mobile-video", "the mobile output is resolved with its profile")
            let reappliedAsIs = try await client.send(
                "POST",
                "/v1/bindings/\(binding.id)/recipes",
                body: Self.application("two"),
                headers: Self.operatorHeaders
            )
            #expect(reappliedAsIs.status == 200, "an application sent again")
            #expect(
                try reappliedAsIs.json([StoredRecipeBody].self).map(\.id) == resolved.map(\.id),
                "is answered with the recipes the first made"
            )

            let read = try await client.get("/v1/bindings/\(binding.id)")
            #expect(
                try read.json(BindingBody.self).recipes == resolved.map(\.id),
                "a binding is read with the ids of its recipes"
            )
            #expect(try await client.get("/v1/bindings/nothing").status == 404)
            #expect(
                try await client.get("/v1/recipes/\(resolved[0].id)").json(StoredRecipeBody.self).recipe.audio.first?
                    .rule == "lossless-main"
            )

            // The producer's last word: keep the PCM, not FLAC — as the binding's own rules.
            let keepPCM = Data(
                #"{ "document": "<rules><audio id=\"keep-the-pcm\"><when fact=\"audio.index\" is=\"1\"/><copy/></audio></rules>" }"#
                    .utf8
            )
            #expect(
                try await client.send(
                    "PUT",
                    "/v1/bindings/\(binding.id)/rules",
                    body: keepPCM,
                    headers: ["Content-Type": "application/json"]
                ).status == 401
            )
            #expect(
                try await client.send("PUT", "/v1/bindings/nothing/rules", body: keepPCM, headers: Self.operatorHeaders)
                    .status == 404
            )
            let refusedRules = try await client.send(
                "PUT",
                "/v1/bindings/\(binding.id)/rules",
                body: Data(#"{ "document": "<rules><output container=\"mp4\"/></rules>" }"#.utf8),
                headers: Self.operatorHeaders
            )
            #expect(refusedRules.status == 400)
            #expect(refusedRules.bodyText.contains("is not an element of a container's or a binding's rules"))
            let storedRules = try await client.send(
                "PUT",
                "/v1/bindings/\(binding.id)/rules",
                body: keepPCM,
                headers: Self.operatorHeaders
            )
            #expect(storedRules.status == 200)
            #expect(try storedRules.json(BindingRulesBody.self).activeVersion == 1)
            let rules = try await client.get("/v1/bindings/\(binding.id)/rules")
            #expect(rules.status == 200, "a binding's rules are read openly")
            #expect(try rules.json(BindingRulesBody.self).versions == [1])
            #expect(try rules.json(BindingRulesBody.self).document?.contains("keep-the-pcm") == true)
            #expect(
                try await client.get("/v1/recipes/\(resolved[0].id)").json(StoredRecipeBody.self).recipe.audio.first?
                    .rule == "lossless-main",
                "storing them changes no recipe"
            )
            #expect(
                try await client.send(
                    "PUT",
                    "/v1/recipes/\(resolved[0].id)/adjustments",
                    body: Data("[]".utf8),
                    headers: Self.operatorHeaders
                ).status != 200,
                "and a recipe is no longer adjusted"
            )
            let reapplied = try await client.send(
                "POST",
                "/v1/bindings/\(binding.id)/recipes",
                body: Self.application("two", version: version, outputs: #"[ {} ]"#),
                headers: Self.operatorHeaders
            )
            let decided = try #require(try reapplied.json([StoredRecipeBody].self).first?.recipe.audio.first)
            #expect(decided.action == .copy)
            #expect(decided.rule == "keep-the-pcm")
            #expect(decided.layer == .layer(.binding(binding.id)), "the decision names the binding's rules")

            #expect(
                try await client.send("DELETE", "/v1/recipes/\(resolved[1].id)", headers: Self.operatorHeaders).status
                    == 204
            )
            #expect(try await client.get("/v1/recipes/\(resolved[1].id)").status == 404)
            #expect(
                try await client.send("DELETE", "/v1/recipes/\(resolved[1].id)", headers: Self.operatorHeaders).status
                    == 204,
                "a discard sent again"
            )
            #expect(
                try await client.send("DELETE", "/v1/recipes/never", headers: Self.operatorHeaders).status == 404,
                "and one never held"
            )

            // The same ruleset again, and another: the same act, adding resolved recipes and leaving the rest.
            let mobileOnly = try await client.send(
                "POST",
                "/v1/bindings/\(binding.id)/recipes",
                body: Self.application("two", version: version, outputs: #"[ { "profile": "mobile" } ]"#),
                headers: Self.operatorHeaders
            )
            #expect(mobileOnly.status == 201)
            #expect(try mobileOnly.json([StoredRecipeBody].self).map(\.recipe.output.profile) == ["mobile"])
            let copyAll = RulesetDocumentBody(
                name: "copyall",
                document: #"<ruleset format="1" name="copyall"><video><copy/></video><audio><copy/></audio></ruleset>"#
            )
            _ = try await client.send(
                "PUT",
                "/v1/rulesets/copyall",
                body: try JSONEncoder().encode(copyAll),
                headers: Self.operatorHeaders
            )
            let other = try await client.send(
                "POST",
                "/v1/bindings/\(binding.id)/recipes",
                body: Self.application("copyall"),
                headers: Self.operatorHeaders
            )
            #expect(
                try other.json([StoredRecipeBody].self).map(\.recipe.ruleset.name) == ["copyall"],
                "another ruleset applied to the same binding"
            )
            #expect(
                try await client.get("/v1/recipes/\(resolved[0].id)").json(StoredRecipeBody.self).recipe.audio.first?
                    .rule == "lossless-main",
                "and the earlier recipe as it was"
            )
            #expect(try await client.get("/v1/bindings/\(binding.id)").json(BindingBody.self).recipes.count == 4)
        }
    }

    @Test func aBindingOrAnApplicationThatCannotBeMadeKeepsNothing() async throws {
        try await withClient { client in
            let ruleset = RulesetDocumentBody(name: "two", document: Self.twoOutputs)
            _ = try await client.send(
                "PUT",
                "/v1/rulesets/two",
                body: try JSONEncoder().encode(ruleset),
                headers: Self.operatorHeaders
            )
            let spec = #"""
                { "input": { "format": 1, "chapters": [ { "index": 1, "start": 0 }, { "index": 2, "start": 10 } ],
                  "streams": [ { "index": 0, "kind": "video", "codec": "h264", "width": 1, "height": 1 },
                               { "index": 1, "kind": "audio", "codec": "ac3", "channels": 2 }, { "index": 2, "kind": "audio", "codec": "ac3", "channels": 2 } ] },
                  "key": { "scheme": "discTitle", "value": "refused" } }
                """#
            let source = try await client.send(
                "POST",
                "/v1/sources",
                body: Data(spec.utf8),
                headers: Self.operatorHeaders
            ).json(SourceBody.self)

            func answer(_ path: String, _ body: Data) async throws -> (Int, String) {
                let answer = try await client.send("POST", path, body: body, headers: Self.operatorHeaders)
                return (answer.status, answer.bodyText)
            }
            let past = try await answer("/v1/bindings", Self.bindingBody(source: source.id, chapters: (2, 5)))
            #expect(past.0 == 400)
            #expect(past.1.contains("has no chapter 5"))
            let misnamed = try await answer(
                "/v1/bindings",
                Self.bindingBody(
                    source: source.id,
                    chapters: (2, 2),
                    names: #"[ { "index": 2, "title": "Opening" } ]"#
                )
            )
            #expect(misnamed.0 == 400)
            #expect(misnamed.1.contains("chapter 2 is named, which the joined media does not have"), "a span of one")
            let unnamable = [
                (
                    #"[ { "kind": "audio", "index": 3, "name": "Q&A" } ]"#, 400,
                    "audio 3 is named, which the joined media"
                ),
                (#"[ { "kind": "audio", "index": 2, "name": " " } ]"#, 400, "audio 2 is given an empty name"),
                (#"[ { "kind": "video", "index": 1, "name": "Film" } ]"#, 422, ""),
            ]
            for (names, status, reason) in unnamable {
                let refused = try await answer(
                    "/v1/bindings",
                    Self.bindingBody(source: source.id, trackNames: names)
                )
                #expect(refused.0 == status, "\(names)")
                #expect(reason.isEmpty || refused.1.contains(reason))
            }
            let titled = try await client.send(
                "POST",
                "/v1/bindings",
                body: Self.bindingBody(
                    source: source.id,
                    trackNames: #"[ { "kind": "audio", "index": 2, "name": "Q&A" } ]"#
                ),
                headers: Self.operatorHeaders
            ).json(BindingBody.self)
            #expect(titled.names == [TrackName(kind: .audio, index: 2, name: "Q&A")], "a name that can be, kept")
            #expect(
                try await answer("/v1/bindings", Self.bindingBody(source: "nothing")).1.contains("no source nothing")
            )
            #expect(
                try await answer("/v1/bindings", Self.bindingBody(source: source.id, item: "part9")).1.contains(
                    "has no item part9"
                )
            )
            let unreadable = try await answer(
                "/v1/bindings",
                Self.bindingBody(source: source.id, documents: [Self.documents[0], "not a container"])
            )
            #expect(unreadable.0 == 400)
            #expect(unreadable.1.contains("a container document cannot be read"))

            let binding = try await client.send(
                "POST",
                "/v1/bindings",
                body: Self.bindingBody(source: source.id),
                headers: Self.operatorHeaders
            ).json(BindingBody.self)
            let nope = try await answer("/v1/bindings/\(binding.id)/recipes", Self.application("nope"))
            #expect(nope.0 == 400)
            #expect(nope.1.contains("no ruleset nope"))
            #expect(
                try await answer(
                    "/v1/bindings/\(binding.id)/recipes",
                    Self.application("two", outputs: #"[ { "profile": "hdr" } ]"#)
                ).1.contains("two makes no output for the profile hdr")
            )
            #expect(try await answer("/v1/bindings/nothing/recipes", Self.application("two")).0 == 404)

            let videoOnly = RulesetDocumentBody(
                name: "videoonly",
                document: #"<ruleset format="1" name="videoonly"><video><copy/></video></ruleset>"#
            )
            _ = try await client.send(
                "PUT",
                "/v1/rulesets/videoonly",
                body: try JSONEncoder().encode(videoOnly),
                headers: Self.operatorHeaders
            )
            let undecided = try await answer("/v1/bindings/\(binding.id)/recipes", Self.application("videoonly"))
            #expect(undecided.0 == 422)
            #expect(undecided.1.contains("the unqualified output: no rule decides audio 1"))
            let kept = try await client.get("/v1/bindings/\(binding.id)")
            #expect(kept.status == 200, "the binding was never wrong; the rules were incomplete")
            #expect(try kept.json(BindingBody.self).recipes.isEmpty, "and nothing of the failed application is kept")
        }
    }
}

/// A library's standard, set over the API. Last, because it stores a ruleset of its own and the
/// listing of rulesets earlier in the suite counts them.
extension ServerTests {
    @Test func aLibraryNamesItsStandardRuleset() async throws {
        try await withClient { client in
            // A ruleset of its own, so that no other test's versions move.
            let document = Fixture.household.replacingOccurrences(of: #"name="household""#, with: #"name="standard""#)
            let ruleset = RulesetDocumentBody(name: "standard", document: document)
            _ = try await client.send(
                "PUT",
                "/v1/rulesets/standard",
                body: try JSONEncoder().encode(ruleset),
                headers: ["Content-Type": "application/json", "Authorization": "Bearer secret"]
            )
            let headers = ["Content-Type": "application/json", "Authorization": "Bearer secret"]

            #expect(
                try await client.send(
                    "PUT",
                    "/v1/libraries/main/ruleset",
                    body: Data(#"{"ruleset":"standard"}"#.utf8),
                    headers: ["Content-Type": "application/json"]
                ).status == 401
            )
            #expect(
                try await client.send(
                    "PUT",
                    "/v1/libraries/other/ruleset",
                    body: Data(#"{"ruleset":"standard"}"#.utf8),
                    headers: headers
                ).status == 404
            )
            let unknown = try await client.send(
                "PUT",
                "/v1/libraries/main/ruleset",
                body: Data(#"{"ruleset":"nothing"}"#.utf8),
                headers: headers
            )
            #expect(unknown.status == 404, "a ruleset the silo does not hold")
            #expect(!(try await client.get("/v1/libraries").bodyText.contains("\"ruleset\"")), "and nothing changed")

            let set = try await client.send(
                "PUT",
                "/v1/libraries/main/ruleset",
                body: Data(#"{"ruleset":"standard"}"#.utf8),
                headers: headers
            )
            #expect(set.status == 200)
            #expect(set.bodyText.contains("\"ruleset\":\"standard\""))
            #expect(
                try await client.get("/v1/libraries").bodyText.contains("\"ruleset\":\"standard\""),
                "the listing names it"
            )

            let cleared = try await client.send(
                "PUT",
                "/v1/libraries/main/ruleset",
                body: Data(#"{"ruleset":null}"#.utf8),
                headers: headers
            )
            #expect(cleared.status == 200)
            #expect(!(try await client.get("/v1/libraries").bodyText.contains("\"ruleset\"")))
        }
    }

    @Test func aBranchIsStartedStoredOnAndPromoted() async throws {
        try await withClient { client in
            let headers = ["Content-Type": "application/json", "Authorization": "Bearer secret"]
            let document = Fixture.household.replacingOccurrences(of: #"name="household""#, with: #"name="trialset""#)
            /// A store of an edition of the document of its own, based on the head given.
            func store(
                _ branch: String? = nil,
                upToDateWith: Int? = nil,
                basedOn: Int? = nil,
                edition: Int
            ) async throws -> (Int, Int?) {
                struct Body: Encodable {
                    var name: String
                    var branch: String?
                    var upToDateWith: Int?
                    var basedOn: Int?
                    var document: String
                }
                let edited = document.replacingOccurrences(of: "</ruleset>", with: "<!-- \(edition) --></ruleset>")
                let answer = try await client.send(
                    "PUT",
                    "/v1/rulesets/trialset",
                    body: try JSONEncoder().encode(
                        Body(
                            name: "trialset",
                            branch: branch,
                            upToDateWith: upToDateWith,
                            basedOn: basedOn,
                            document: edited
                        )
                    ),
                    headers: headers
                )
                return (answer.status, try? answer.json(RulesetDocumentBody.self).version)
            }
            #expect(try await store(edition: 1).1 == 1)

            #expect(
                try await client.send(
                    "POST",
                    "/v1/rulesets/trialset/branches",
                    body: Data(#"{"name":"trial","from":1}"#.utf8),
                    headers: ["Content-Type": "application/json"]
                ).status == 401
            )
            let started = try await client.send(
                "POST",
                "/v1/rulesets/trialset/branches",
                body: Data(#"{"name":"trial","from":1}"#.utf8),
                headers: headers
            )
            #expect(started.status == 201)
            let startedAgain = try await client.send(
                "POST",
                "/v1/rulesets/trialset/branches",
                body: Data(#"{"name":"trial","from":1}"#.utf8),
                headers: headers
            )
            #expect(startedAgain.status == 200, "a start sent again")
            #expect(
                startedAgain.bodyText.contains("\"name\":\"trial\"") && startedAgain.bodyText.contains("\"base\":1"),
                "is the branch as it stands"
            )
            #expect(
                try await client.send(
                    "POST",
                    "/v1/rulesets/trialset/branches",
                    body: Data(#"{"name":"other","from":9}"#.utf8),
                    headers: headers
                ).status == 400,
                "a version not on the standard"
            )
            #expect(try await store("trial", basedOn: 1, edition: 2).1 == 2)

            // The standard moves on; promotion would lose it, until the branch takes it in.
            #expect(try await store(basedOn: 1, edition: 3).1 == 3)
            let refused = try await client.send(
                "POST",
                "/v1/rulesets/trialset/branches/trial/promote",
                headers: headers
            )
            #expect(refused.status == 409)
            #expect(refused.bodyText.contains("has not taken in trialset@3"))
            #expect(try await store("trial", upToDateWith: 3, basedOn: 2, edition: 4).1 == 4)
            let promoted = try await client.send(
                "POST",
                "/v1/rulesets/trialset/branches/trial/promote",
                headers: headers
            )
            #expect(promoted.status == 201)
            #expect(promoted.bodyText.contains("\"version\":5"))
            let promotedAgain = try await client.send(
                "POST",
                "/v1/rulesets/trialset/branches/trial/promote",
                headers: headers
            )
            #expect(promotedAgain.status == 200, "a promotion sent again")
            #expect(promotedAgain.bodyText.contains("\"version\":5"), "is the version the first made")

            struct BranchBody: Decodable {
                var name: String
                var base: Int?
                var head: Int?
                var closed: Bool
            }
            let branches = try await client.get("/v1/rulesets/trialset/branches").json([BranchBody].self)
            #expect(branches.map(\.name) == ["standard", "trial"])
            #expect(branches[0].head == 5 && branches[1].closed && branches[1].base == 1)
            #expect(try await store("trial", basedOn: 4, edition: 6).0 == 409, "a closed branch takes no store")
            #expect(
                try await client.send(
                    "POST",
                    "/v1/rulesets/trialset/branches",
                    body: Data(#"{"name":"trial","from":3}"#.utf8),
                    headers: headers
                ).status == 409,
                "a name taken, from another version"
            )
            let source = try await client.post(
                "/v1/sources",
                json: SiloClient.NewSource(input: JobServiceTests.Bench.input, key: JobServiceTests.Bench.key()),
                headers: headers
            ).json(SourceBody.self)
            let binding = try await client.send(
                "POST",
                "/v1/bindings",
                body: Self.bindingBody(source: source.id),
                headers: headers
            ).json(BindingBody.self)
            let onClosed = try await client.send(
                "POST",
                "/v1/bindings/\(binding.id)/recipes",
                body: Data(#"{"ruleset":"trialset","branch":"trial"}"#.utf8),
                headers: headers
            )
            #expect(onClosed.status == 409, "a closed branch is applied to nothing")
            #expect(onClosed.bodyText.contains("has been promoted, and is closed"))
            #expect(
                try await client.send("POST", "/v1/rulesets/trialset/branches/nowhere/promote", headers: headers).status
                    == 404
            )
            #expect(try await client.get("/v1/rulesets/nothing/branches").status == 404)
        }
    }

    @Test func theOutOfDateReportAndABranchsImpactAreReadOpenly() async throws {
        try await withClient { client in
            let report = try await client.get("/v1/libraries/main/out-of-date")
            #expect(report.status == 200)
            struct ReportBody: Decodable {
                var presentations: [OutOfDateBody]
                var pending: Int
                var placedWithoutJob: Int
            }
            struct OutOfDateBody: Decodable {
                var recipe: String
                var outcome: String
            }
            let body = try report.json(ReportBody.self)
            #expect(body.placedWithoutJob >= 2, "the fixture's presentations were placed by hand")
            #expect(try await client.get("/v1/libraries/other/out-of-date").status == 404)
            #expect(try await client.get("/v1/rulesets/trialset/branches/trial/impact").status == 200)
            #expect(try await client.get("/v1/rulesets/trialset/branches/nowhere/impact").status == 404)
            #expect(try await client.get("/v1/rulesets/nothing/branches/trial/impact").status == 404)
        }
    }
}

extension ServerTests {
    /// Commentary first, then four rules, the fifth a condition-less copy: a ruleset read as a recipe
    /// names its rules.
    static let drafted = """
        <ruleset format="1" name="something-else">
          <video><copy/></video>
          <audio id="commentary"><when fact="audio.role" is="commentary"/><encode codec="aac" bitrate="96k" channels="2"/></audio>
          <audio><when fact="audio.lossless" is="true"/><when fact="audio.channels" ge="6"/><copy/></audio>
          <subtitle><when fact="subtitle.language" in="eng, fra"/><copy/></subtitle>
          <audio><copy/></audio>
          <subtitle><drop/></subtitle>
          <output container="mkv"/>
        </ruleset>
        """

    /// A ruleset's versions and reading, a draft checked without a store, and a store based on a head;
    /// under a name of their own, so that no other test's versions move.
    @Test func aRulesetIsReadWholeADraftCheckedAndAStoreBasedOnItsHead() async throws {
        try await withClient { client in
            struct Store: Encodable {
                var name = "drafted"
                var basedOn: Int?
                var document: String
            }
            func store(basedOn: Int?, _ document: String = Self.drafted) async throws -> (status: Int, text: String) {
                let answer = try await client.send(
                    "PUT",
                    "/v1/rulesets/drafted",
                    body: try JSONEncoder().encode(Store(basedOn: basedOn, document: document)),
                    headers: Self.operatorHeaders
                )
                return (Int(answer.status), answer.bodyText)
            }
            func edition(_ number: Int) -> String {
                Self.drafted.replacingOccurrences(of: "</ruleset>", with: "<!-- edition \(number) --></ruleset>")
            }
            #expect(try await store(basedOn: 0).status == 201, "a new name, based on zero")
            #expect(try await store(basedOn: 0, edition(2)).status == 409, "and the name is no longer new")
            #expect(try await store(basedOn: 1, edition(2)).status == 201)
            let stale = try await store(basedOn: 1, edition(3))
            #expect(stale.status == 409, "a second editor from the same base")
            #expect(stale.text.contains("drafted@2"), "naming the head")
            let again = try await store(basedOn: 1, edition(2))
            #expect(again.status == 200, "a store sent again, whatever its base")
            #expect(again.text.contains("\"version\":2"), "is the version the first made")
            let unbased = try await store(basedOn: nil, edition(3))
            #expect(unbased.status == 400, "a store that does not say its base")
            #expect(unbased.text.contains("says the head it was made from as basedOn"))
            #expect(try await store(basedOn: 2, edition(3)).status == 201)

            struct Version: Decodable, Equatable {
                var version: Int
                var branch: String
                var parent: Int?
                var presentations: Int
            }
            struct Summary: Decodable {
                var name: String
                var version: Int
                var standard: Int?
                var versions: [Version]?
            }
            let summary = try #require(
                try await client.get("/v1/rulesets").json([Summary].self).first { $0.name == "drafted" }
            )
            #expect(summary.version == 3 && summary.standard == 3)
            #expect(
                summary.versions == [
                    Version(version: 1, branch: "standard", parent: nil, presentations: 0),
                    Version(version: 2, branch: "standard", parent: 1, presentations: 0),
                    Version(version: 3, branch: "standard", parent: 2, presentations: 0),
                ]
            )

            struct Condition: Decodable, Equatable {
                var fact: String
                var test: String
                var value: String
            }
            struct Rule: Decodable {
                var name: String
                var scope: String
                var conditions: [Condition]
                var action: [String: Anything]
            }
            struct Anything: Decodable { init(from decoder: any Decoder) {} }
            struct Reading: Decodable {
                var name: String
                var rules: [Rule]
                var outputs: [[String: String]]
            }
            struct Document: Decodable {
                var version: Int
                var document: String
                var reading: Reading?
            }
            let read = try await client.get("/v1/rulesets/drafted?version=1").json(Document.self)
            #expect(read.document == Self.drafted, "the document as it was stored")
            let reading = try #require(read.reading)
            #expect(reading.name == "drafted", "named by where it is stored, not by its own name attribute")
            #expect(reading.rules.map(\.name) == ["#1", "commentary", "#3", "#4", "#5", "#6"])
            #expect(
                reading.rules[1].scope == "audio"
                    && reading.rules[1].conditions == [Condition(fact: "audio.role", test: "is", value: "commentary")]
            )
            #expect(reading.rules[1].action.keys.sorted() == ["encode"])
            #expect(reading.rules[2].conditions.map(\.test) == ["is", "ge"])
            #expect(reading.rules[3].conditions == [Condition(fact: "subtitle.language", test: "in", value: "eng,fra")])
            #expect(
                reading.rules[4].scope == "audio" && reading.rules[4].conditions.isEmpty
                    && reading.rules[4].action.keys.sorted() == ["copy"]
            )

            // A check reads as a store reads, refuses as a store refuses, and stores nothing.
            let mistyped = Self.drafted.replacingOccurrences(of: #"fact="audio.role""#, with: #"fact="subtitle.forcd""#)
            let checked = try await client.post("/v1/rulesets/drafted/check", json: Store(document: mistyped))
            #expect(checked.status == 400)
            let refusal = try await store(basedOn: nil, mistyped)
            #expect(refusal.status == 400)
            #expect(checked.bodyText == refusal.text, "the detail a store would give")
            let good = try await client.post("/v1/rulesets/drafted/check", json: Store(document: Self.drafted))
            #expect(good.status == 200)
            #expect(try good.json(Reading.self).rules.count == 6, "the reading a read of it would carry")
            #expect(
                try await client.get("/v1/rulesets").json([Summary].self).first { $0.name == "drafted" }?.version == 3,
                "no version is added"
            )

            // A draft's impact, openly: nothing placed was made by this ruleset, so nothing changes.
            struct Impact: Encodable {
                var document: String
                var basedOn: Int
            }
            let impact = try await client.post(
                "/v1/rulesets/drafted/impact",
                json: Impact(document: Self.drafted, basedOn: 3)
            )
            #expect(impact.status == 200)
            #expect(impact.bodyText == "[]")
            #expect(
                try await client.post("/v1/rulesets/drafted/impact", json: Impact(document: mistyped, basedOn: 3))
                    .status == 400
            )
            #expect(
                try await client.post("/v1/rulesets/drafted/impact", json: Impact(document: Self.drafted, basedOn: 9))
                    .status == 404
            )
            #expect(
                try await client.post("/v1/rulesets/nothing/impact", json: Impact(document: Self.drafted, basedOn: 1))
                    .status == 404
            )
        }
    }

    /// The console reads the silo through SiloClient's own types: the silo's answers decode into
    /// them whole, so that what the console shows is what the silo said.
    @Test func theConsolesTypesReadTheSilosAnswers() async throws {
        try await withClient { client in
            let stored = try await client.send(
                "PUT",
                "/v1/rulesets/console-read",
                body: try JSONEncoder().encode(RulesetDocumentBody(name: "console-read", document: Self.drafted)),
                headers: Self.operatorHeaders
            )
            #expect(stored.status == 201)
            let summaries = try SiloClient.decoder.decode(
                [SiloClient.RulesetSummary].self,
                from: try await client.get("/v1/rulesets").body
            )
            let read = try #require(summaries.first { $0.name == "console-read" })
            #expect(
                read.versions?.map {
                    "\($0.version) \($0.branch) \($0.parent.map(String.init) ?? "-") \($0.presentations)"
                } == ["1 standard - 0"]
            )
            let document = try SiloClient.decoder.decode(
                SiloClient.RulesetDocument.self,
                from: try await client.get("/v1/rulesets/console-read").body
            )
            let reading = try #require(document.reading)
            #expect(reading.rules.map(\.name) == ["#1", "commentary", "#3", "#4", "#5", "#6"])
            #expect(reading.rules[1].action == .encode(EncodeSettings(codec: "aac", bitrate: "96k", channels: 2)))
            #expect(reading.outputs == [OutputPolicy(container: "mkv")])
            let branches = try SiloClient.decoder.decode(
                [SiloClient.Branch].self,
                from: try await client.get("/v1/rulesets/console-read/branches").body
            )
            #expect(branches.map(\.name) == ["standard"])
            let report = try SiloClient.decoder.decode(
                SiloClient.OutOfDateReport.self,
                from: try await client.get("/v1/libraries/main/out-of-date").body
            )
            #expect(report.placedWithoutJob >= 2)
            struct Draft: Encodable {
                var name = "console-read"
                var document: String
                var basedOn: Int?
            }
            let checked = try SiloClient.decoder.decode(
                SiloClient.RulesetReading.self,
                from: try await client.post("/v1/rulesets/console-read/check", json: Draft(document: Self.drafted)).body
            )
            #expect(checked == reading, "a check reads as a read does")
            let impact = try SiloClient.decoder.decode(
                [SiloClient.OutOfDatePresentation].self,
                from: try await client.post(
                    "/v1/rulesets/console-read/impact",
                    json: Draft(document: Self.drafted, basedOn: 1)
                ).body
            )
            #expect(impact.isEmpty)
            let libraries = try SiloClient.decoder.decode(
                [SiloClient.Library].self,
                from: try await client.get("/v1/libraries").body
            )
            #expect(libraries.map(\.id).contains("main"))
            #expect(libraries.first { $0.id == "main" }?.available == true)
            let walk = try SiloClient.decoder.decode(
                SiloClient.LastWalk.self,
                from: try await client.get("/v1/libraries/main/scan", headers: Self.operatorHeaders).body
            )
            #expect(walk.available)
            let settings = try SiloClient.decoder.decode(
                SiloClient.SettingsReport.self,
                from: try await client.get("/v1/settings", headers: Self.operatorHeaders).body
            )
            #expect(settings.readOnly.libraryRoots == [Fixture.root.appendingPathComponent("Media").path])
            #expect(settings.editable.libraries.map(\.id).contains("main"))
            struct NewLibrary: Encodable {
                var id = "main"
                var path: String
            }
            let gone = Fixture.root.appendingPathComponent("Media/Read/Gone").path
            let check = try SiloClient.decoder.decode(
                SiloClient.LibraryCheck.self,
                from: try await client.post(
                    "/v1/libraries/check",
                    json: NewLibrary(path: gone),
                    headers: Self.operatorHeaders
                ).body
            )
            #expect(check.components.suffix(2).map(\.state) == [.missing, .missing])
            #expect(check.refusal?.status == 422)

            let roots = try SiloClient.decoder.decode(
                [SiloClient.ContainerSummary].self,
                from: try await client.get("/v1/libraries/main/containers").body
            )
            #expect(roots.contains { $0.id == Fixture.unlisted.id.value && !$0.listed })
            let opened = try SiloClient.decoder.decode(
                SiloClient.LibraryContainer.self,
                from: try await client.get("/v1/libraries/main/containers/\(Fixture.alien.id)").body
            )
            #expect(opened.path == "Alien (1979)/container.smd", "where the edit moved it")
            #expect(opened.container.extras.first?.presentations.first?.displayName == "Theatrical")
            let sidecar = try await client.get("/v1/libraries/main/containers/\(Fixture.alien.id)/smd").body
            struct Edit: Encodable {
                var document: String
                var basedOn: String
                var dryRun = true
            }
            let filmDocument = String(
                decoding: ContainerFile.data(for: try SidecarFile.sidecar(from: sidecar).container),
                as: UTF8.self
            )
            let dry = try SiloClient.decoder.decode(
                SiloClient.ContainerEditResult.self,
                from: try await client.send(
                    "PUT",
                    "/v1/libraries/main/containers/\(Fixture.alien.id)",
                    body: try JSONEncoder().encode(Edit(document: filmDocument, basedOn: opened.digest)),
                    headers: Self.operatorHeaders
                ).body
            )
            #expect(!dry.applied && dry.digest == opened.digest, "an edit that changes nothing writes the same sidecar")
            let refused = try SiloClient.decoder.decode(
                SiloClient.ContainerEditResult.self,
                from: try await client.send(
                    "PUT",
                    "/v1/libraries/main/containers/\(Fixture.alien.id)",
                    body: try JSONEncoder().encode(
                        Edit(
                            document: filmDocument.replacingOccurrences(of: "theatrical", with: "cinema"),
                            basedOn: opened.digest
                        )
                    ),
                    headers: Self.operatorHeaders
                ).body
            )
            #expect(refused.findings.contains { $0.severity == .error }, "a refusal decodes as the result it carries")
        }
    }
}

// MARK: - Attributions and declined references

/// Each test makes a library of its own in a folder of its own and removes both, so the suite's
/// library is as the tests above left it.
extension ServerTests {
    struct AttributionJSON: Codable, Equatable {
        var subject: String
        var provider: String
        var value: String
        var read: String
    }
    struct RefJSON: Codable, Equatable {
        var provider: String
        var value: String
    }
    struct AttributedRead: Decodable {
        struct Container: Decodable {
            var year: Int?
            var outline: String?
            var attributions: [AttributionJSON]
        }
        var digest: String
        var declined: [RefJSON]
        var container: Container
    }
    struct AttributedEdit: Encodable {
        var document: String
        var basedOn: String
        var attributions: [AttributionJSON]?
        var declined: [RefJSON]?
    }
    struct AttributedCreate: Encodable {
        struct Attribution: Encodable {
            var container: String
            var subject: String
            var provider: String
            var value: String
            var read: String
        }
        var documents: [String]
        var attributions: [Attribution]?
    }
    struct FindingsJSON: Decodable {
        struct Finding: Decodable { var text: String }
        var findings: [Finding]
    }

    /// The day the tests read what they attribute, so that no walk finds it older than its terms allow.
    static let today = CalendarDate.today.description
    static let tmdbOutline = AttributionJSON(subject: "outline", provider: "tmdb", value: "348", read: Self.today)

    /// A film with an outline, for the attribution tests to make.
    static func attributedFilm(_ id: String) -> Container {
        var film = Fixture.film(id, "Alien", 1979)
        film.outline = "In space no one can hear you scream."
        return film
    }

    static func xml(_ container: Container) -> String {
        String(decoding: ContainerFile.data(for: container), as: UTF8.self)
    }

    /// Adds a library of its own in a fresh folder, makes `film` in it — with its outline attributed
    /// when `attributed` — runs `body` with the library's container route, and removes the library
    /// and its folder.
    func withAttributionLibrary(
        _ id: String,
        film: Container,
        attributed: Bool = false,
        _ body: (TestClient, String) async throws -> Void
    ) async throws {
        struct NewLibrary: Encodable {
            var id: String
            var path: String
        }
        let folder = Fixture.root.appendingPathComponent("Media/\(id)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await withClient { client in
            let added = try await client.post(
                "/v1/libraries",
                json: NewLibrary(id: id, path: folder.path),
                headers: Self.operatorHeaders
            )
            #expect(added.status == 201)
            let create = AttributedCreate(
                documents: [Self.xml(film)],
                attributions: attributed
                    ? [
                        .init(
                            container: film.id.value,
                            subject: "outline",
                            provider: "tmdb",
                            value: "348",
                            read: Self.today
                        )
                    ] : nil
            )
            let made = try await client.send(
                "POST",
                "/v1/libraries/\(id)/containers",
                body: try JSONEncoder().encode(create),
                headers: Self.operatorHeaders
            )
            #expect(made.status == 200)
            try await body(client, "/v1/libraries/\(id)/containers/\(film.id)")
            #expect(try await client.send("DELETE", "/v1/libraries/\(id)", headers: Self.operatorHeaders).status == 204)
        }
    }

    struct CreditedRead: Decodable {
        struct Participant: Decodable, Equatable {
            var name: String
            var roles: [String]
            var externalRefs: [RefJSON]
        }
        struct Child: Decodable, Equatable {
            var title: String
            var premiered: String?
        }
        var premiered: String?
        var cast: [Participant]
        var crew: [Participant]
        var children: [Child]
    }

    /// Adds a library of its own in a fresh folder, makes `containers` in it in one create, runs
    /// `body`, and removes the library and its folder.
    func withLibrary(
        _ id: String,
        holding containers: [Container],
        _ body: (TestClient) async throws -> Void
    ) async throws {
        struct NewLibrary: Encodable {
            var id: String
            var path: String
        }
        let folder = Fixture.root.appendingPathComponent("Media/\(id)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await withClient { client in
            let added = try await client.post(
                "/v1/libraries",
                json: NewLibrary(id: id, path: folder.path),
                headers: Self.operatorHeaders
            )
            #expect(added.status == 201)
            let made = try await client.send(
                "POST",
                "/v1/libraries/\(id)/containers",
                body: try JSONEncoder().encode(AttributedCreate(documents: containers.map(Self.xml))),
                headers: Self.operatorHeaders
            )
            #expect(made.status == 200)
            try await body(client)
            #expect(try await client.send("DELETE", "/v1/libraries/\(id)", headers: Self.operatorHeaders).status == 204)
        }
    }

    /// An episode held as a container of its own, with its first date and credits.
    static func episode(_ id: String, _ title: String, premiered: String) -> Container {
        Container(
            id: ContainerID(id)!,
            type: .episode,
            title: Title(title)!,
            premiered: CalendarDate(premiered),
            cast: [Participant(name: "Diego Luna", roles: ["Cassian Andor"])],
            crew: [
                Participant(
                    name: "Toby Haynes",
                    roles: ["Director"],
                    externalRefs: [ExternalRef(provider: .wikidata, value: "Q7811842")]
                )
            ],
            sequences: [Sequence(id: "main", items: [.leaf(Entry.Leaf(id: ItemID("feature")!, type: .episode))])]
        )
    }

    @Test func aContainersFirstDateAndCreditsAreServed() async throws {
        let kassa = Self.episode("0000000000000071", "Kassa", premiered: "2022-09-21")
        try await withLibrary("credited", holding: [kassa]) { client in
            let read = try await client.get("/v1/containers/\(kassa.id)").json(CreditedRead.self)
            #expect(read.premiered == "2022-09-21")
            #expect(read.cast == [.init(name: "Diego Luna", roles: ["Cassian Andor"], externalRefs: [])])
            #expect(
                read.crew == [
                    .init(
                        name: "Toby Haynes",
                        roles: ["Director"],
                        externalRefs: [RefJSON(provider: "wikidata", value: "Q7811842")]
                    )
                ]
            )
        }
    }

    @Test func aSeasonListsItsEpisodesDates() async throws {
        let kassa = Self.episode("0000000000000072", "Kassa", premiered: "2022-09-21")
        let thatWouldBeMe = Self.episode("0000000000000073", "That Would Be Me", premiered: "2022-09-21")
        let season = Container(
            id: ContainerID("0000000000000074")!,
            type: .season,
            title: Title("Season 1")!,
            year: 2022,
            premiered: CalendarDate("2022-09-21"),
            sequences: [
                Sequence(
                    id: "episodes",
                    items: [
                        .child(Entry.Child(id: ItemID("kassa")!, container: kassa.id)),
                        .child(Entry.Child(id: ItemID("that-would-be-me")!, container: thatWouldBeMe.id)),
                    ]
                )
            ]
        )
        try await withLibrary("dated", holding: [season, kassa, thatWouldBeMe]) { client in
            let read = try await client.get("/v1/containers/\(season.id)").json(CreditedRead.self)
            #expect(read.premiered == "2022-09-21")
            #expect(
                read.children == [
                    .init(title: "Kassa", premiered: "2022-09-21"),
                    .init(title: "That Would Be Me", premiered: "2022-09-21"),
                ]
            )
        }
    }

    /// A season's answer lists its episodes as the season orders them, which here is not by title.
    @Test func aSeasonListsItsEpisodesInItsOwnOrder() async throws {
        let first = Self.episode("0000000000000077", "Reckoning", premiered: "2022-09-21")
        let second = Self.episode("0000000000000078", "Aldhani", premiered: "2022-09-28")
        let season = Container(
            id: ContainerID("0000000000000079")!,
            type: .season,
            title: Title("Season 1")!,
            year: 2022,
            sequences: [
                Sequence(
                    id: "episodes",
                    items: [
                        .child(Entry.Child(id: ItemID("reckoning")!, container: first.id)),
                        .child(Entry.Child(id: ItemID("aldhani")!, container: second.id)),
                    ]
                )
            ]
        )
        try await withLibrary("ordered", holding: [season, first, second]) { client in
            let read = try await client.get("/v1/containers/\(season.id)").json(CreditedRead.self)
            #expect(read.children.map(\.title) == ["Reckoning", "Aldhani"])
        }
    }

    /// Every list of summaries says which of its containers have children, through the client's own type.
    @Test func aSummarySaysWhetherItHasChildren() async throws {
        let episode = Self.episode("0000000000000075", "Aldhani", premiered: "2022-10-05")
        let season = Container(
            id: ContainerID("0000000000000076")!,
            type: .season,
            title: Title("Season 1")!,
            year: 2022,
            externalRefs: [ExternalRef(provider: .tvdb, value: "7600076")],
            sequences: [
                Sequence(
                    id: "episodes",
                    items: [.child(Entry.Child(id: ItemID("aldhani")!, container: episode.id))]
                )
            ]
        )
        try await withLibrary("summarised", holding: [season, episode]) { client in
            for route in [
                "/v1/libraries/summarised/containers", "/v1/containers?library=summarised",
                "/v1/lookup?provider=tvdb&value=7600076",
            ] {
                let summaries = try SiloClient.decoder.decode(
                    [SiloClient.ContainerSummary].self,
                    from: try await client.get(route).body
                )
                #expect(summaries.map(\.id) == [season.id.value], "\(route)")
                #expect(summaries.map(\.hasChildren) == [true], "\(route)")
            }
            let read = try SiloClient.decoder.decode(
                SiloClient.LibraryContainer.self,
                from: try await client.get("/v1/libraries/summarised/containers/\(season.id)").body
            )
            #expect(read.container.children.map(\.id) == [episode.id.value])
            #expect(read.container.children.map(\.hasChildren) == [false], "known before the episode is read")
        }
    }

    @Test func aCreateCarriesItsAttributions() async throws {
        let film = Self.attributedFilm("0000000000000061")
        try await withAttributionLibrary("attributed-create", film: film, attributed: true) { client, route in
            let read = try await client.get(route).json(AttributedRead.self)
            #expect(read.container.outline == film.outline)
            #expect(read.container.attributions == [Self.tmdbOutline])

            let elsewhere = AttributedCreate(
                documents: [Self.xml(Self.attributedFilm("0000000000000062"))],
                attributions: [
                    .init(
                        container: "00000000000000ee",
                        subject: "outline",
                        provider: "tmdb",
                        value: "1",
                        read: Self.today
                    )
                ]
            )
            let artwork = AttributedCreate(
                documents: [Self.xml(Self.attributedFilm("0000000000000062"))],
                attributions: [
                    .init(
                        container: "0000000000000062",
                        subject: "artwork/poster",
                        provider: "tmdb",
                        value: "1",
                        read: Self.today
                    )
                ]
            )
            let undated = AttributedCreate(
                documents: [Self.xml(Self.attributedFilm("0000000000000062"))],
                attributions: [
                    .init(
                        container: "0000000000000062",
                        subject: "outline",
                        provider: "tmdb",
                        value: "1",
                        read: "2026-02-30"
                    )
                ]
            )
            for refused in [elsewhere, artwork, undated] {
                let answer = try await client.send(
                    "POST",
                    "/v1/libraries/attributed-create/containers",
                    body: try JSONEncoder().encode(refused),
                    headers: Self.operatorHeaders
                )
                #expect(answer.status == 400)
            }
        }
    }

    @Test func attributionsAreServedWithTheContainer() async throws {
        let film = Self.attributedFilm("0000000000000063")
        try await withAttributionLibrary("attributed-read", film: film, attributed: true) { client, _ in
            let read = try await client.get("/v1/containers/\(film.id)").json(AttributedRead.Container.self)
            #expect(read.attributions == [Self.tmdbOutline])
        }
    }

    @Test func anEditCarriesTheAttributionsOfItsFields() async throws {
        var film = Self.attributedFilm("0000000000000064")
        film.outline = nil
        try await withAttributionLibrary("attributed-edit", film: film) { client, route in
            func edit(_ body: AttributedEdit) async throws -> TestResponse {
                try await client.send("PUT", route, body: try JSONEncoder().encode(body), headers: Self.operatorHeaders)
            }
            var outlined = film
            outlined.outline = "In space no one can hear you scream."
            var read = try await client.get(route).json(AttributedRead.self)
            let taken = try await edit(
                AttributedEdit(document: Self.xml(outlined), basedOn: read.digest, attributions: [Self.tmdbOutline])
            )
            #expect(taken.status == 200)
            read = try await client.get(route).json(AttributedRead.self)
            #expect(read.container.attributions == [Self.tmdbOutline])
            var undated = Self.tmdbOutline
            undated.read = "2026-02-30"
            let refused = try await edit(
                AttributedEdit(document: Self.xml(outlined), basedOn: read.digest, attributions: [undated])
            )
            #expect(refused.status == 400, "an attribution's read is a calendar date")

            var redated = outlined
            redated.year = 1980
            #expect(try await edit(AttributedEdit(document: Self.xml(redated), basedOn: read.digest)).status == 200)
            read = try await client.get(route).json(AttributedRead.self)
            #expect(read.container.year == 1980)
            #expect(read.container.attributions == [Self.tmdbOutline], "an edit without attributions keeps them")

            var bare = redated
            bare.outline = nil
            let removed = try await edit(AttributedEdit(document: Self.xml(bare), basedOn: read.digest))
            #expect(removed.status == 422)
            #expect(
                try removed.json(FindingsJSON.self).findings.map(\.text)
                    == ["outline is attributed to tmdb but the container has none"]
            )
            let artwork = AttributionJSON(subject: "artwork/poster", provider: "tmdb", value: "348", read: Self.today)
            #expect(
                try await edit(
                    AttributedEdit(document: Self.xml(redated), basedOn: read.digest, attributions: [artwork])
                ).status == 400
            )
            #expect(try await client.get(route).json(AttributedRead.self).digest == read.digest, "nothing written")
        }
    }

    @Test func anEditCarriesTheRefsItDeclines() async throws {
        let film = Self.attributedFilm("0000000000000065")
        try await withAttributionLibrary("declined-edit", film: film) { client, route in
            let before = try await client.get(route).json(AttributedRead.self)
            #expect(before.declined.isEmpty)
            let trailer = RefJSON(provider: "tmdb", value: "99")
            let declined = try await client.send(
                "PUT",
                route,
                body: try JSONEncoder().encode(
                    AttributedEdit(document: Self.xml(film), basedOn: before.digest, declined: [trailer])
                ),
                headers: Self.operatorHeaders
            )
            #expect(declined.status == 200)
            let after = try await client.get(route).json(AttributedRead.self)
            #expect(after.declined == [trailer])
            #expect(after.container.outline == film.outline && after.container.year == film.year)
        }
    }

    @Test func aLibrarysDeclinedRefsAreReadWithinIt() async throws {
        let film = Self.attributedFilm("0000000000000066")
        try await withAttributionLibrary("declined-read", film: film) { client, route in
            let before = try await client.get(route).json(AttributedRead.self)
            let trailer = RefJSON(provider: "tmdb", value: "99")
            _ = try await client.send(
                "PUT",
                route,
                body: try JSONEncoder().encode(
                    AttributedEdit(document: Self.xml(film), basedOn: before.digest, declined: [trailer])
                ),
                headers: Self.operatorHeaders
            )
            let library = try await client.get(route)
            #expect(try library.json(AttributedRead.self).declined == [trailer])
            let typed = try SiloClient.decoder.decode(SiloClient.LibraryContainer.self, from: library.body)
            #expect(
                typed.declined == [SiloClient.Container.ExternalRef(provider: "tmdb", value: "99")],
                "as the console reads it"
            )
            let global = try await client.get("/v1/containers/\(film.id)")
            #expect(global.status == 200)
            let object = try JSONSerialization.jsonObject(with: global.body) as? [String: Any]
            #expect(object?["declined"] == nil, "the global read carries none")
        }
    }

    @Test func aContainersArtworkIsPutWithItsAttribution() async throws {
        let film = Self.attributedFilm("0000000000000067")
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0] + Array(repeating: 0x11, count: 64))
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + Array(repeating: 0x22, count: 64))
        let headers = ["Authorization": "Bearer secret"]
        let poster = AttributionJSON(subject: "artwork/poster", provider: "tmdb", value: "348", read: Self.today)
        try await withAttributionLibrary("attributed-artwork", film: film) { client, route in
            let put = try await client.send(
                "PUT",
                "\(route)/artwork/poster?provider=tmdb&value=348&read=\(Self.today)",
                body: jpeg,
                headers: headers
            )
            #expect(put.status == 200)
            var read = try await client.get(route).json(AttributedRead.self)
            #expect(read.container.attributions == [poster])

            #expect(try await client.send("PUT", "\(route)/artwork/poster", body: png, headers: headers).status == 200)
            read = try await client.get(route).json(AttributedRead.self)
            #expect(read.container.attributions.isEmpty, "the operator's own image is credited to no one")

            let half = try await client.send(
                "PUT",
                "\(route)/artwork/poster?provider=tmdb",
                body: jpeg,
                headers: headers
            )
            #expect(half.status == 400)
            for query in ["provider=tmdb&value=348", "provider=tmdb&value=348&read=2026-02-30"] {
                let undated = try await client.send(
                    "PUT",
                    "\(route)/artwork/poster?\(query)",
                    body: jpeg,
                    headers: headers
                )
                #expect(undated.status == 400, "an attribution says the day it was read, as a date")
            }
            #expect(try await client.get(route).json(AttributedRead.self).digest == read.digest)
            #expect(try await client.get("\(route)/artwork/poster").head?.headerFields[.contentType] == "image/png")

            _ = try await client.send(
                "PUT",
                "\(route)/artwork/poster?provider=tmdb&value=348&read=\(Self.today)",
                body: jpeg,
                headers: headers
            )
            #expect(try await client.send("DELETE", "\(route)/artwork/poster", headers: headers).status == 204)
            #expect(try await client.get(route).json(AttributedRead.self).container.attributions.isEmpty)
        }
    }
}
