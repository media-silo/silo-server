// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

#if canImport(SwiftUI)
import SwiftUI
import SiloAdminKit
import SiloKit

/// The nodes a silo knows, those waiting on the operator first: machines that encode, producers
/// that ingest, and any that do both. Each says what it is granted and what it asks for beyond that,
/// and the operator approves, turns down or revokes it here.
struct NodesPane: View {
    let silo: AdminConsole.Silo
    let model: ConsoleModel

    var body: some View {
        List {
            if let problem = model.nodeProblem[silo.id] {
                Text(problem).foregroundStyle(.red)
            }
            let nodes = model.nodes[silo.id] ?? []
            if nodes.isEmpty {
                Text("No node has asked to join this silo").foregroundStyle(.secondary)
            }
            ForEach(nodes, id: \.id) { node in
                NodeRow(node: node) { approve in
                    Task { await model.decide(node: node, approve: approve, on: silo) }
                }
            }
        }
        .sectionPanel()
        .task(id: silo.id) { await model.loadNodes(for: silo) }
    }
}

private struct NodeRow: View {
    let node: Node
    let decide: (_ approve: Bool) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(node.name).font(.headline)
                    Text(node.platform).foregroundStyle(.secondary)
                    StateBadge(node: node)
                }
                Text(grantLine).font(.callout)
                if !node.asksBeyondGrant.isEmpty {
                    Text("Asks to \(Self.words(node.asksBeyondGrant))")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                Text(detailLine).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            switch node.state {
            case .pending:
                Button("Turn Down") { decide(false) }
                Button("Approve") { decide(true) }.keyboardShortcut(.defaultAction)
            case .approved:
                if node.isWaiting { Button("Approve") { decide(true) } }
                Button("Revoke", role: .destructive) { decide(false) }
            case .revoked:
                Button("Approve") { decide(true) }
            }
        }
        .padding(.vertical, 4)
    }

    private var grantLine: String {
        switch node.state {
        case .pending: "Waiting to be approved"
        case .revoked: "Revoked"
        case .approved: node.granted.isEmpty ? "Granted nothing" : "May \(Self.words(node.granted))"
        }
    }

    private var detailLine: String {
        var parts: [String] = []
        if !node.capabilities.isEmpty { parts.append("\(node.capabilities.count) encoders") }
        if let cores = node.cores { parts.append("\(cores) cores") }
        if let seen = node.lastSeenAt { parts.append("seen \(seen.formatted(.relative(presentation: .named)))") }
        parts.append(node.id)
        return parts.joined(separator: " · ")
    }

    /// The permissions as a phrase: "encode", "ingest", "encode and ingest".
    static func words(_ permissions: [NodePermission]) -> String {
        ListFormatter.localizedString(byJoining: permissions.map(\.rawValue))
    }
}

private struct StateBadge: View {
    let node: Node

    var body: some View {
        let (text, colour): (String, Color) =
            switch node.state {
            case .pending: ("pending", .orange)
            case .approved: ("approved", .green)
            case .revoked: ("revoked", .secondary)
            }
        Text(text)
            .font(.caption.bold())
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(colour.opacity(0.15), in: Capsule())
            .foregroundStyle(colour)
    }
}
#endif
