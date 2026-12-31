// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloClient
import SiloKit
import SiloStore
import SmdKit
import SmdSidecar
import Testing
import WireMVCTesting

@testable import SiloApp

/// The ingest gate over the API: a node granted `ingest` does a producer's work with its own token,
/// is held to the copies it holds, makes no trial, and is refused everything else the operator does.
///
/// In a file of its own that sorts after `ServerTests.swift`, so these run after the suite's tests
/// that expect a silo with no nodes or rulesets yet.
extension ServerTests {
    /// Registers `id` asking for `permissions`, approves it with the operator's token, and answers
    /// the token its next poll carries.
    func approvedNode(
        _ client: TestClient,
        id: String,
        permissions: [NodePermission]
    ) async throws -> String {
        let registration = NodeRegistration(
            id: id,
            secret: "\(id)-secret",
            name: id,
            platform: "macOS",
            capabilities: ["flac", "aac"],
            permissions: permissions
        )
        let registered = try await client.post("/v1/nodes", json: registration)
        #expect(registered.status == 201)
        let node = try SiloClient.decoder.decode(Node.self, from: registered.body)
        #expect(node.requested == NodePermission.normalised(permissions))
        #expect(node.granted.isEmpty)
        let approved = try await client.send("POST", "/v1/nodes/\(id)/approve", headers: Self.operatorHeaders)
        #expect(try SiloClient.decoder.decode(Node.self, from: approved.body).granted == node.requested)
        let status = try await client.get("/v1/nodes/\(id)", headers: ["x-silo-node-secret": "\(id)-secret"])
        return try #require(try SiloClient.decoder.decode(NodeStatus.self, from: status.body).token)
    }

    @Test func aNodeGrantedIngestDoesTheProducersWorkAndNoMore() async throws {
        try await withClient { client in
            let token = try await approvedNode(client, id: "producer-1", permissions: [.ingest])
            let headers = ["Content-Type": "application/json", "Authorization": "Bearer \(token)"]
            // A ruleset of this test's own, so the order the suite runs in makes no difference to it or
            // to the tests that read the household ruleset.
            struct Store: Encodable {
                var name = "producers"
                var basedOn: Int
                var document = JobServiceTests.Bench.household
            }
            let head = try? await client.get("/v1/rulesets/producers").json(RulesetDocumentBody.self).version
            _ = try await client.send(
                "PUT",
                "/v1/rulesets/producers",
                body: try JSONEncoder().encode(Store(basedOn: head ?? 0)),
                headers: Self.operatorHeaders
            )
            #expect(
                try await client.send(
                    "PUT",
                    "/v1/rulesets/producers",
                    body: try JSONEncoder().encode(Store(basedOn: head ?? 0)),
                    headers: headers
                ).status == 401,
                "rulesets stay the operator's"
            )
            let rip = Fixture.root.appendingPathComponent("producer-rip.mkv")
            try Fixture.mediaBytes.write(to: rip)
            let copy = FileRef(holder: "producer-1", url: rip, path: rip.path, sizeBytes: 3000, secret: "s3cret")

            let registered = try await client.post(
                "/v1/sources",
                json: SiloClient.NewSource(
                    input: JobServiceTests.Bench.input,
                    key: JobServiceTests.Bench.key(),
                    copy: copy
                ),
                headers: headers
            )
            #expect(registered.status == 201, "a source registered with the node's own copy")
            let source = try registered.json(SourceBody.self)

            let bound = try await client.post(
                "/v1/bindings",
                json: SiloClient.NewBinding(
                    library: "main",
                    containers: Self.documents,
                    item: "part3",
                    tracks: [TrackMapping(feature: "commentary1", audio: 2)],
                    segments: [Binding.Segment(source: source.id)]
                ),
                headers: headers
            )
            #expect(bound.status == 201)
            let binding = try bound.json(BindingBody.self)

            let applied = try await client.post(
                "/v1/bindings/\(binding.id)/recipes",
                json: Application(ruleset: "producers"),
                headers: headers
            )
            #expect(applied.status == 201)
            let recipes = try applied.json([StoredRecipeBody].self)
            let recipe = try #require(recipes.first)

            struct NewJob: Encodable {
                var recipe: String
                var trial: Bool?
            }
            let trial = try await client.post(
                "/v1/jobs",
                json: NewJob(recipe: recipe.id, trial: true),
                headers: headers
            )
            #expect(trial.status == 403, "only the operator makes a trial")
            #expect(try await client.get("/v1/recipes/\(recipe.id)").json(StoredRecipeBody.self).state == "resolved")

            let made = try await client.post("/v1/jobs", json: NewJob(recipe: recipe.id), headers: headers)
            #expect(made.status == 201)
            let job = try SiloClient.decoder.decode(Job.self, from: made.body)
            #expect(
                try await client.send("POST", "/v1/jobs/\(job.id)/place", headers: headers).status == 409,
                "a pending job is not placed, as the operator would be told"
            )
            #expect(try await client.send("POST", "/v1/jobs/\(job.id)/cancel", headers: headers).status == 200)
            #expect(try await client.send("POST", "/v1/jobs/\(job.id)/retry", headers: headers).status == 200)

            struct Claim: Encodable {
                var node: String
                var capabilities: [String]
            }
            #expect(
                try await client.post(
                    "/v1/jobs/claim",
                    json: Claim(node: "producer-1", capabilities: ["flac", "aac"]),
                    headers: headers
                ).status == 401,
                "a node not granted encode claims nothing"
            )
            #expect(try await client.get("/v1/settings", headers: headers).status == 401)
            #expect(try await client.get("/v1/nodes", headers: headers).status == 401)
            #expect(
                try await client.send(
                    "PUT",
                    "/v1/bindings/\(binding.id)/rules",
                    body: Data("{}".utf8),
                    headers: headers
                )
                .status == 401,
                "a binding's own rules stay the operator's"
            )
            _ = try await client.send("POST", "/v1/jobs/\(job.id)/cancel", headers: Self.operatorHeaders)
        }
    }

    @Test func aProducerDeclaresAFeatureAndChangesNothingElse() async throws {
        struct Declare: Encodable {
            var type: String
            var title: String?
        }
        struct Read: Decodable {
            struct Container: Decodable { var features: [SiloClient.DeclaredFeature] }
            var container: Container
        }
        var film = Self.episode("00000000000000f1", "Uno", premiered: "2015-02-08")
        film.features = [Feature(id: "commentary1", type: .commentary, title: "Writers")]
        try await withLibrary("declared", holding: [film]) { client in
            let token = try await approvedNode(client, id: "producer-4", permissions: [.ingest])
            let encoder = try await approvedNode(client, id: "worker-4", permissions: [.encode])
            func headers(_ token: String?) -> [String: String] {
                ["Content-Type": "application/json"].merging(token.map { ["Authorization": "Bearer \($0)"] } ?? [:]) {
                    $1
                }
            }
            let path = "/v1/libraries/declared/containers/\(film.id)"
            func declare(_ type: String, _ title: String?, as token: String?) async throws -> TestResponse {
                try await client.post(
                    "\(path)/features",
                    json: Declare(type: type, title: title),
                    headers: headers(token)
                )
            }
            let found = try await client.get(path).json(Read.self).container.features
            let folder = Fixture.root.appendingPathComponent("Media/declared")
            let name = try #require(try FileManager.default.contentsOfDirectory(atPath: folder.path).first)
            let document = folder.appendingPathComponent("\(name)/container.smd")
            let original = try Data(contentsOf: document)

            for refused in [nil, encoder] {
                #expect(try await declare("commentary", "Cast", as: refused).status == 401)
            }
            #expect(try await declare("subtitles", nil, as: token).status == 422, "a type the route does not take")
            #expect(try Data(contentsOf: document) == original)

            let made = try await declare("commentary", " Cast & Crew ", as: token)
            #expect(made.status == 201)
            let feature = try made.json(SiloClient.DeclaredFeature.self)
            #expect(feature.type == "commentary" && feature.title == "Cast & Crew")
            #expect(feature.id == "commentary2", "the first that is free")
            let again = try await declare("commentary", "Cast & Crew", as: token)
            #expect(again.status == 200)
            #expect(try again.json(SiloClient.DeclaredFeature.self) == feature, "sent again, the one the first made")
            let second = try await declare("commentary", nil, as: token).json(SiloClient.DeclaredFeature.self)
            #expect(second.id == "commentary3")
            let music = try await declare("isolatedMusic", nil, as: token).json(SiloClient.DeclaredFeature.self)
            #expect(music.id == "music1" && music.title == nil)
            #expect(
                try await client.get(path).json(Read.self).container.features == found + [feature, second, music],
                "read at once, after those it had"
            )

            let before = try SidecarFile.sidecar(from: original)
            var after = try SidecarFile.sidecar(from: Data(contentsOf: document))
            after.container.features = before.container.features
            #expect(after.container == before.container, "nothing else it says is changed")

            let absent = "/v1/libraries/declared/containers/00000000deadbeef/features"
            #expect(
                try await client.post(absent, json: Declare(type: "commentary"), headers: headers(token)).status == 404
            )
            #expect(
                try await client.send("PUT", path, body: Data("{}".utf8), headers: headers(token)).status == 401,
                "every other change to a container stays the operator's"
            )
        }
    }

    @Test func aNodeActsOnlyOnTheCopiesItHolds() async throws {
        try await withClient { client in
            let token = try await approvedNode(client, id: "producer-2", permissions: [.ingest, .encode])
            let headers = ["Content-Type": "application/json", "Authorization": "Bearer \(token)"]
            let rip = Fixture.root.appendingPathComponent("producer-2-rip.mkv")
            try Fixture.mediaBytes.write(to: rip)
            let elsewhere = FileRef(holder: "laptop", url: rip, path: rip.path, sizeBytes: 3000, secret: "s3cret")
            let own = FileRef(holder: "producer-2", url: rip, path: rip.path, sizeBytes: 3000, secret: "s3cret")

            let key = JobServiceTests.Bench.key()
            #expect(
                try await client.post(
                    "/v1/sources",
                    json: SiloClient.NewSource(input: JobServiceTests.Bench.input, key: key, copy: elsewhere),
                    headers: headers
                ).status == 403,
                "a source registered with another node's copy"
            )
            let source = try await client.post(
                "/v1/sources",
                json: SiloClient.NewSource(input: JobServiceTests.Bench.input, key: key, copy: elsewhere),
                headers: Self.operatorHeaders
            ).json(SourceBody.self)

            let added = try await client.post("/v1/sources/\(source.id)/copies", json: own, headers: headers)
            #expect(added.status == 200)
            #expect(Set(try added.json(SourceBody.self).copies.map(\.holder)) == ["laptop", "producer-2"])
            #expect(
                try await client.post("/v1/sources/\(source.id)/copies", json: elsewhere, headers: headers).status
                    == 403
            )
            #expect(
                try await client.send("DELETE", "/v1/sources/\(source.id)/copies/laptop", headers: headers).status
                    == 403
            )
            let after = try await client.get("/v1/sources/\(source.id)").json(SourceBody.self)
            #expect(after.copies.map(\.holder).contains("laptop"), "the other node's copy stays")
            #expect(
                try await client.send("DELETE", "/v1/sources/\(source.id)/copies/producer-2", headers: headers).status
                    == 200
            )
        }
    }

    @Test func aNodeGrantedOnlyEncodeIsNoProducer() async throws {
        try await withClient { client in
            let token = try await approvedNode(client, id: "worker-2", permissions: [.encode])
            let rip = Fixture.root.appendingPathComponent("worker-2-rip.mkv")
            let own = FileRef(holder: "worker-2", url: rip, path: rip.path, sizeBytes: 3000, secret: "s3cret")
            #expect(
                try await client.post(
                    "/v1/sources",
                    json: SiloClient.NewSource(
                        input: JobServiceTests.Bench.input,
                        key: JobServiceTests.Bench.key(),
                        copy: own
                    ),
                    headers: ["Content-Type": "application/json", "Authorization": "Bearer \(token)"]
                ).status == 401
            )
        }
    }

    @Test func aRevokedProducerIsRefused() async throws {
        try await withClient { client in
            let token = try await approvedNode(client, id: "producer-3", permissions: [.ingest])
            _ = try await client.send("POST", "/v1/nodes/producer-3/revoke", headers: Self.operatorHeaders)
            #expect(
                try await client.post(
                    "/v1/bindings",
                    json: SiloClient.NewBinding(
                        library: "main",
                        containers: Self.documents,
                        item: "part3",
                        segments: [Binding.Segment(source: "nothing")]
                    ),
                    headers: ["Content-Type": "application/json", "Authorization": "Bearer \(token)"]
                ).status == 401
            )
        }
    }

    @Test func anUnknownPermissionIsRefused() async throws {
        try await withClient { client in
            let body = Data(
                #"{"id":"odd-1","secret":"s","name":"odd","platform":"macOS","capabilities":[],"permissions":["everything"]}"#
                    .utf8
            )
            let refused = try await client.send(
                "POST",
                "/v1/nodes",
                body: body,
                headers: ["Content-Type": "application/json"]
            )
            #expect(refused.status == 422, "a body the document does not describe")
            let listed = try await client.get("/v1/nodes", headers: Self.operatorHeaders)
            #expect(!listed.bodyText.contains("odd-1"))
        }
    }
}
