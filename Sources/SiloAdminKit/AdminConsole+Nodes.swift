// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloClient
import SiloKit

// MARK: - Nodes

extension AdminConsole {
    /// Every node a with-access silo knows, those waiting on the operator first and then by name.
    public func nodes(of silo: Silo) async throws -> [Node] {
        try await withOperator(silo) { try await $0.nodes() }.sorted(by: Node.consoleOrder)
    }

    /// Approves a node, granting what it asks for; the node as the silo answers.
    @discardableResult
    public func approve(node id: String, on silo: Silo) async throws -> Node {
        try await withOperator(silo) { try await $0.approveNode(id) }
    }

    /// Revokes a node: how an approved node is cut off, and how a pending request is turned down.
    @discardableResult
    public func revoke(node id: String, on silo: Silo) async throws -> Node {
        try await withOperator(silo) { try await $0.revokeNode(id) }
    }
}

extension Node {
    /// What the node asks for that it has not been granted.
    public var asksBeyondGrant: [NodePermission] {
        requested.filter { !granted.contains($0) }
    }

    /// Whether the node is waiting on the operator: pending, or approved and asking for more than
    /// it was granted. A revoked node waits on nobody; it was decided.
    public var isWaiting: Bool {
        switch state {
        case .pending: true
        case .approved: !asksBeyondGrant.isEmpty
        case .revoked: false
        }
    }

    /// The console's order: waiting first, then by name, then by id so two of a name keep a place.
    static func consoleOrder(_ lhs: Node, _ rhs: Node) -> Bool {
        if lhs.isWaiting != rhs.isWaiting { return lhs.isWaiting }
        if lhs.name != rhs.name { return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending }
        return lhs.id < rhs.id
    }
}
