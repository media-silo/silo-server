// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

#if canImport(SwiftUI)
import Foundation
import SiloAdminKit
import SiloKit

// MARK: - Nodes

extension ConsoleModel {
    /// Reads the nodes the silo knows.
    func loadNodes(for silo: AdminConsole.Silo) async {
        if let read = try? await console.nodes(of: silo) {
            nodes[silo.id] = read
        }
    }

    /// Approves a node, granting what it asks for, or revokes it, and reads the list again.
    func decide(node: Node, approve: Bool, on silo: AdminConsole.Silo) async {
        do {
            if approve {
                try await console.approve(node: node.id, on: silo)
            } else {
                try await console.revoke(node: node.id, on: silo)
            }
            nodeProblem[silo.id] = nil
        } catch {
            nodeProblem[silo.id] =
                "\(node.name) could not be \(approve ? "approved" : "revoked"): \(error.localizedDescription)"
        }
        await loadNodes(for: silo)
    }
}
#endif
