// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloClient
import SiloKit
import SiloStore
import SmdSidecar
import Testing
import WireMVCTesting

@testable import SiloApp

/// What a node asks for and is granted, on the service alone.
struct NodePermissionTests {
    @Test func approvalGrantsWhatTheNodeAsked() throws {
        let service = NodeService(nodes: NodeStore())
        let producer = try service.register(
            NodeRegistration(
                id: "p1",
                secret: "s",
                name: "ripper",
                platform: "macOS",
                capabilities: [],
                permissions: [.ingest]
            )
        )
        #expect(producer.requested == [.ingest])
        #expect(producer.granted.isEmpty, "a first registration is granted nothing")
        #expect(try service.approve("p1").granted == [.ingest])

        let worker = try service.register(
            NodeRegistration(id: "w1", secret: "s", name: "box", platform: "Linux", capabilities: [])
        )
        #expect(worker.requested == [.encode], "naming nothing asks to encode")
        #expect(try service.approve("w1").granted == [.encode])
    }

    @Test func askingForMoreWaitsAndAskingForLessIsAtOnce() throws {
        let service = NodeService(nodes: NodeStore())
        func register(_ permissions: [NodePermission]) throws -> Node {
            try service.register(
                NodeRegistration(
                    id: "p1",
                    secret: "s",
                    name: "ripper",
                    platform: "macOS",
                    capabilities: [],
                    permissions: permissions
                )
            )
        }
        _ = try register([.ingest])
        _ = try service.approve("p1")
        let token = try #require(try service.status("p1", secret: "s").token)
        #expect(service.authenticate(bearer: token, for: .ingest) != nil)

        let more = try register([.ingest, .encode])
        #expect(more.requested == [.encode, .ingest])
        #expect(more.granted == [.ingest], "asking for more waits on the operator")
        #expect(service.authenticate(bearer: token, for: .encode) == nil)
        #expect(service.authenticate(bearer: token, for: .ingest) != nil, "and keeps what it was given")

        let less = try register([.encode])
        #expect(less.granted.isEmpty, "asking for less takes it out of the grant at once")
        #expect(service.authenticate(bearer: token, for: .ingest) == nil)
        #expect(try service.approve("p1").granted == [.encode])
    }
}
