// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloKit
import SmdKit
import SmdSidecar
import Testing
import WireMVCTesting

@testable import SiloApp

/// What a library needs, counted and paged for the operator, and its containers digested for anyone.
/// `Attention.md`.
extension ServerTests {
    struct AttentionJSON: Decodable {
        struct Counts: Decodable {
            struct Missing: Decodable {
                var gone: Int
                var unreached: Int
            }
            var missing: Missing
            var outOfDate: Int
            var pending: Int
        }
        struct Entry: Decodable {
            var kind: String
            var group: String?
            var container: String?
            var missing: MissingJSON?
        }
        var available: Bool
        var counts: Counts
        var entries: [Entry]
        var next: String?
    }

    struct DigestsJSON: Decodable {
        struct Digest: Decodable {
            var id: String
            var displayTitle: String
            var parent: String?
            var digest: String
            var omitted: [String]
        }
        var containers: [Digest]
        var next: String?
    }

    /// The Third Man's folder taken out of `away` and the library walked: its attention counts it
    /// missing and lists it as a group of its own, and its digests still hold it; then it is put back
    /// and walked again, as it was.
    @Test func aLibrarysAttentionIsCountedAndItsContainersAreDigested() async throws {
        let film = Fixture.root.appendingPathComponent("Away/The Third Man (1949)")
        let aside = Fixture.root.appendingPathComponent("The Third Man (taken away)")
        let away = Fixture.root.appendingPathComponent("Away")
        let unplugged = Fixture.root.appendingPathComponent("Away (unplugged)")
        let id = Fixture.thirdMan.id.value

        try await withClient { client in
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

            try FileManager.default.moveItem(at: film, to: aside)
            var restored = false
            defer { if !restored { try? FileManager.default.moveItem(at: aside, to: film) } }
            try await walk()

            #expect(try await client.get("/v1/libraries/away/attention").status == 401, "the operator's")
            #expect(
                try await client.get("/v1/libraries/nowhere/attention", headers: Self.operatorHeaders).status == 404
            )
            let attention = try await client.get("/v1/libraries/away/attention", headers: Self.operatorHeaders)
                .json(AttentionJSON.self)
            #expect(attention.available)
            #expect(attention.counts.missing.gone == 1 && attention.counts.missing.unreached == 0)
            let entry = try #require(attention.entries.first { $0.kind == "missing" })
            #expect(entry.container == id && entry.group == id, "a film missing alone is a group of its own")
            #expect(entry.missing?.reason == "gone")
            #expect(attention.next == nil)

            let narrowed = try await client.get(
                "/v1/libraries/away/attention?kind=layoutName",
                headers: Self.operatorHeaders
            ).json(AttentionJSON.self)
            #expect(!narrowed.entries.contains { $0.kind != "layoutName" }, "narrowed to the kind")
            #expect(narrowed.counts.missing.gone == 1, "the counts whatever the entries are narrowed to")
            #expect(
                try await client.get("/v1/libraries/away/attention?next=nonsense", headers: Self.operatorHeaders)
                    .status == 400
            )

            let digests = try await client.get("/v1/libraries/away/digests").json(DigestsJSON.self)
            #expect(digests.containers.map(\.id) == digests.containers.map(\.id).sorted(), "ordered by id")
            #expect(digests.containers.contains { $0.id == id }, "a missing container as it was last read")
            let notorious = try #require(digests.containers.first { $0.id == Fixture.notorious.id.value })
            #expect(notorious.digest == ContainerDigest.digest(of: Sidecar(container: Fixture.notorious)).digest)
            #expect(notorious.omitted.isEmpty)
            #expect(notorious.displayTitle == "Notorious (1946)" && notorious.parent == nil, "named, at the top")

            let first = try await client.get("/v1/libraries/away/digests?limit=1").json(DigestsJSON.self)
            #expect(first.containers.map(\.id) == [digests.containers[0].id])
            let cursor = try #require(first.next)
            let second = try await client.get("/v1/libraries/away/digests?limit=1&next=\(cursor)")
                .json(DigestsJSON.self)
            #expect(second.containers.map(\.id) == [digests.containers[1].id], "read on from the first page")
            #expect(try await client.get("/v1/libraries/nowhere/digests").status == 404)
            #expect(try await client.get("/v1/libraries/away/digests?next=nonsense").status == 400)

            try FileManager.default.moveItem(at: aside, to: film)
            restored = true
            try FileManager.default.moveItem(at: away, to: unplugged)
            _ = try await client.get("/v1/libraries")
            let unavailable = try await client.get("/v1/libraries/away/attention", headers: Self.operatorHeaders)
                .json(AttentionJSON.self)
            #expect(!unavailable.available)
            #expect(unavailable.counts.missing.gone == 1, "what it held when it was last available")
            #expect(!unavailable.entries.contains { $0.kind == "notApplied" })
            try FileManager.default.moveItem(at: unplugged, to: away)
            #expect(try await client.get("/v1/media/\(trigger)").status == 200, "reached for, and walked")
            let back = try await client.get("/v1/libraries/away/attention", headers: Self.operatorHeaders)
                .json(AttentionJSON.self)
            #expect(back.counts.missing.gone == 0, "found again")
        }
    }
}
