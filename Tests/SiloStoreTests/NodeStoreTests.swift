// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloKit
import SiloStore
import Testing

struct NodeStoreTests {
    /// A record written before nodes asked for permissions names neither list. It asked to encode,
    /// and was granted that if it was ever approved.
    @Test func aRecordFromBeforePermissionsAsksToEncode() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("nodes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func record(_ id: String, _ state: String) -> Data {
            Data(
                """
                {
                  "node" : {
                    "capabilities" : [ "aac", "flac" ],
                    "id" : "\(id)",
                    "name" : "box",
                    "platform" : "Linux",
                    "registeredAt" : "2026-10-01T10:00:00Z",
                    "state" : "\(state)"
                  },
                  "secretHash" : "00",
                  "tokenDelivered" : false
                }
                """.utf8
            )
        }
        try record("old-approved", "approved").write(to: folder.appendingPathComponent("old-approved.json"))
        try record("old-pending", "pending").write(to: folder.appendingPathComponent("old-pending.json"))

        let store = try NodeStore(folder: folder)
        let approved = try #require(store.stored("old-approved")?.node)
        #expect(approved.requested == [.encode])
        #expect(approved.granted == [.encode])
        #expect(approved.may(.encode))
        #expect(!approved.may(.ingest))
        let pending = try #require(store.stored("old-pending")?.node)
        #expect(pending.requested == [.encode])
        #expect(pending.granted.isEmpty)
    }
}
