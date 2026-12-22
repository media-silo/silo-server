// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SmdKit
import Testing
import WireMVCTesting

@testable import SiloApp

/// A container the walk no longer reaches over the API: read within its library and by id, marked
/// `missing`; left out of what other clients browse unless they ask; its media 503; and forgotten only
/// by the operator. `Attention.md`.
extension ServerTests {
    struct MissingJSON: Decodable, Equatable {
        var reason: String
        var path: String
    }

    struct MarkedJSON: Decodable {
        var id: String
        var missing: MissingJSON?
    }

    struct LibraryContainerJSON: Decodable {
        var container: MarkedJSON
        var missing: MissingJSON?
    }

    struct WalkJSON: Decodable {
        struct Report: Decodable {
            struct Finding: Decodable {
                var kind: String?
                var container: String?
            }
            var missing: Int
            var found: Int
            var findings: [Finding]
        }
        var report: Report
    }

    /// The Third Man's folder taken out of `away` and the library walked; then forgotten, put back and
    /// walked again, as it was. The walk is the one a library's folder coming back asks for: the folder
    /// is taken away and noticed gone, then put back and reached for.
    @Test func aContainerTheWalkNoLongerReachesIsKeptMarkedAndForgottenByTheOperator() async throws {
        let film = Fixture.root.appendingPathComponent("Away/The Third Man (1949)")
        let aside = Fixture.root.appendingPathComponent("The Third Man (taken away)")
        let away = Fixture.root.appendingPathComponent("Away")
        let unplugged = Fixture.root.appendingPathComponent("Away (unplugged)")
        let id = Fixture.thirdMan.id.value

        try await withClient { client in
            let held = try await client.get("/v1/containers/\(id)")
            let presentation = try #require(
                try held.json(ContainerJSON.self).sequences.first?.items.first?.presentations.first?.id
            )
            // Notorious's, in the same library, which stays held throughout.
            struct Held: Decodable { var container: ContainerJSON }
            let trigger = try #require(
                try await client.get("/v1/libraries/away/containers/\(Fixture.notorious.id)").json(Held.self)
                    .container.sequences.first?.items.first?.presentations.first?.id
            )
            func walk() async throws {
                try FileManager.default.moveItem(at: away, to: unplugged)
                _ = try await client.get("/v1/libraries")
                try FileManager.default.moveItem(at: unplugged, to: away)
                #expect(try await client.get("/v1/media/\(trigger)").status == 200, "reached for, and walked")
            }

            let lastRead = try Data(contentsOf: film.appendingPathComponent("container.smd"))
            try FileManager.default.moveItem(at: film, to: aside)
            var restored = false
            defer { if !restored { try? FileManager.default.moveItem(at: aside, to: film) } }
            try await walk()

            let within = try await client.get("/v1/libraries/away/containers/\(id)").json(LibraryContainerJSON.self)
            #expect(within.missing == MissingJSON(reason: "gone", path: "The Third Man (1949)/container.smd"))
            #expect(within.container.missing == within.missing)
            let smd = try await client.get("/v1/libraries/away/containers/\(id)/smd")
            #expect(smd.status == 200)
            #expect(smd.body == lastRead, "the bytes it was last read with")
            let tops = try await client.get("/v1/libraries/away/containers").json([MarkedJSON].self)
            #expect(tops.first { $0.id == id }?.missing?.reason == "gone", "within its library, listed")

            let roots = try await client.get("/v1/containers?library=away").json([MarkedJSON].self)
            #expect(!roots.contains { $0.id == id }, "left out of what other clients browse")
            let asked = try await client.get("/v1/containers?library=away&missing=include").json([MarkedJSON].self)
            #expect(asked.first { $0.id == id }?.missing?.reason == "gone", "unless they ask")
            let byID = try await client.get("/v1/containers/\(id)")
            #expect(byID.status == 200)
            #expect(try byID.json(MarkedJSON.self).missing?.reason == "gone", "read by id, and marked")
            #expect(!(try await client.get("/v1/search?q=Third").bodyText.contains(id)))
            #expect(try await client.get("/v1/search?q=Third&missing=include").bodyText.contains(id))
            #expect(try await client.get("/v1/media/\(presentation)").status == 503, "not now")

            let last = try await client.get("/v1/libraries/away/scan", headers: Self.operatorHeaders)
                .json(WalkJSON.self)
            #expect(last.report.missing >= 1)

            #expect(try await client.send("DELETE", "/v1/libraries/away/missing/\(id)").status == 401)
            #expect(
                try await client.send(
                    "DELETE",
                    "/v1/libraries/away/missing/\(Fixture.notorious.id)",
                    headers: Self.operatorHeaders
                ).status == 409,
                "a container the walk reached is not missing"
            )
            #expect(
                try await client.send(
                    "DELETE",
                    "/v1/libraries/away/missing/00000000000000ff",
                    headers: Self.operatorHeaders
                )
                .status == 404
            )
            #expect(
                try await client.send("DELETE", "/v1/libraries/away/missing/\(id)", headers: Self.operatorHeaders)
                    .status == 204
            )
            #expect(
                try await client.send("DELETE", "/v1/libraries/away/missing/\(id)", headers: Self.operatorHeaders)
                    .status == 204,
                "sent again, answered as made"
            )
            #expect(try await client.get("/v1/libraries/away/containers/\(id)").status == 404, "forgotten")

            try FileManager.default.moveItem(at: aside, to: film)
            restored = true
            try await walk()
            let back = try await client.get("/v1/libraries/away/containers/\(id)").json(LibraryContainerJSON.self)
            #expect(back.missing == nil, "read again when it is put back")
            #expect(try await client.get("/v1/media/\(presentation)").status == 200)
        }
    }
}
