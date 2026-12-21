// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation

/// A machine that encodes or ingests, as the silo records it. `Silo.md`, *Nodes, discovery and
/// approval*: a node registers itself and is given nothing; a person approves it; its next poll
/// returns its token; revoking it is one state change. `Permissions.md`: what it asks to do is
/// `requested`, and what the approval gave it is `granted`.
public struct Node: Identifiable, Hashable, Sendable, Codable {
    public var id: String
    public var name: String
    public var platform: String
    public var state: NodeState
    /// The encoders its `ffmpeg` has, by name.
    public var capabilities: [String]
    public var ffmpegVersion: String?
    public var cores: Int?
    /// What the node last asked to do, sorted.
    public var requested: [NodePermission]
    /// What the operator's approval gave it, sorted. Only an approved node's grant opens a gate.
    public var granted: [NodePermission]
    public var registeredAt: Date
    public var approvedAt: Date?
    public var lastSeenAt: Date?

    public init(
        id: String,
        name: String,
        platform: String,
        state: NodeState = .pending,
        capabilities: [String] = [],
        ffmpegVersion: String? = nil,
        cores: Int? = nil,
        requested: [NodePermission] = [.encode],
        granted: [NodePermission] = [],
        registeredAt: Date = .now,
        approvedAt: Date? = nil,
        lastSeenAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.platform = platform
        self.state = state
        self.capabilities = capabilities
        self.ffmpegVersion = ffmpegVersion
        self.cores = cores
        self.requested = NodePermission.normalised(requested)
        self.granted = NodePermission.normalised(granted)
        self.registeredAt = registeredAt
        self.approvedAt = approvedAt
        self.lastSeenAt = lastSeenAt
    }

    /// Whether the node may pass the gate that asks for `permission`: approved, and granted it.
    public func may(_ permission: NodePermission) -> Bool {
        state == .approved && granted.contains(permission)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, platform, state, capabilities, ffmpegVersion, cores, requested, granted
        case registeredAt, approvedAt, lastSeenAt
    }

    /// A record stored before permissions names neither list: it asked to encode, and was granted
    /// that if it was ever approved.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        platform = try container.decode(String.self, forKey: .platform)
        state = try container.decode(NodeState.self, forKey: .state)
        capabilities = try container.decode([String].self, forKey: .capabilities)
        ffmpegVersion = try container.decodeIfPresent(String.self, forKey: .ffmpegVersion)
        cores = try container.decodeIfPresent(Int.self, forKey: .cores)
        registeredAt = try container.decode(Date.self, forKey: .registeredAt)
        approvedAt = try container.decodeIfPresent(Date.self, forKey: .approvedAt)
        lastSeenAt = try container.decodeIfPresent(Date.self, forKey: .lastSeenAt)
        requested = NodePermission.normalised(
            try container.decodeIfPresent([NodePermission].self, forKey: .requested) ?? [.encode]
        )
        granted = NodePermission.normalised(
            try container.decodeIfPresent([NodePermission].self, forKey: .granted)
                ?? (state == .pending ? [] : [.encode])
        )
    }
}

/// What a node may do on the silo. `encode` is claiming jobs and reporting on them; `ingest` is a
/// producer's work: sources and their copies, bindings, rulesets applied, and jobs made, cancelled,
/// retried and placed.
public enum NodePermission: String, Hashable, Sendable, Codable, CaseIterable, Comparable {
    case encode, ingest

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    /// Sorted, without repeats, as a record carries them.
    public static func normalised(_ permissions: some Sequence<NodePermission>) -> [NodePermission] {
        Set(permissions).sorted()
    }
}

public enum NodeState: String, Hashable, Sendable, Codable, CaseIterable {
    case pending, approved, revoked
}

/// What a node sends when it registers. The secret is minted by the node on its first run and
/// kept; it is what a later registration of the same id has to know.
public struct NodeRegistration: Hashable, Sendable, Codable {
    public var id: String
    public var secret: String
    public var name: String
    public var platform: String
    public var capabilities: [String]
    public var ffmpegVersion: String?
    public var cores: Int?
    /// What the node asks to do. Left out, it asks to encode, as every node did before it could ask.
    public var permissions: [NodePermission]?

    public init(
        id: String,
        secret: String,
        name: String,
        platform: String,
        capabilities: [String],
        ffmpegVersion: String? = nil,
        cores: Int? = nil,
        permissions: [NodePermission]? = nil
    ) {
        self.id = id
        self.secret = secret
        self.name = name
        self.platform = platform
        self.capabilities = capabilities
        self.ffmpegVersion = ffmpegVersion
        self.cores = cores
        self.permissions = permissions
    }

    /// What the registration asks for, the default filled in.
    public var requested: [NodePermission] {
        NodePermission.normalised(permissions ?? [.encode])
    }
}

/// What a node's poll answers: its record, and, once, its token.
public struct NodeStatus: Hashable, Sendable, Codable {
    public var node: Node
    public var token: String?

    public init(node: Node, token: String? = nil) {
        self.node = node
        self.token = token
    }
}

/// The identity a node keeps in its own state directory.
public struct NodeIdentity: Hashable, Sendable, Codable {
    public var id: String
    public var secret: String
    public var token: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        secret: String = FileRef.mintSecret(),
        token: String? = nil
    ) {
        self.id = id
        self.secret = secret
        self.token = token
    }
}
