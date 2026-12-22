// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation

// MARK: - What a library needs, and its digests

extension SiloClient {
    /// What a library needs, as the silo counts it, and a page of its entries. `Attention.md`.
    public struct Attention: Hashable, Sendable, Codable {
        public struct Counts: Hashable, Sendable, Codable {
            public struct Missing: Hashable, Sendable, Codable {
                public var gone: Int
                public var unreached: Int
            }

            public struct Findings: Hashable, Sendable, Codable {
                public var kind: String
                public var severity: LastWalk.Finding.Severity
                public var count: Int
            }

            public var missing: Missing
            public var findings: [Findings]
            public var outOfDate: Int
            public var pending: Int

            /// What the disk section counts: every missing container, and every finding.
            public var disk: Int { missing.gone + missing.unreached + findings.map(\.count).reduce(0, +) }
        }

        /// A missing container, or one of the last applied walk's findings, with its group: the
        /// highest container above it that is an entry of the same kind, or its own.
        public struct Entry: Hashable, Sendable, Codable {
            /// `missing`, or the finding's kind.
            public var kind: String
            public var group: String?
            public var container: String?
            public var path: String?
            public var severity: LastWalk.Finding.Severity?
            public var text: String?
            public var missing: Missing?
        }

        public var available: Bool
        public var walkedAt: Date?
        public var counts: Counts
        public var entries: [Entry]
        /// The cursor for the page after this one, while there is one.
        public var next: String?
    }

    /// One container a library holds, by id, with the digest of its document as smddb would hold
    /// it, and the subjects of the fields left out of the digest.
    public struct ContainerDigest: Hashable, Sendable, Codable {
        public var id: String
        public var displayTitle: String
        public var parent: String?
        public var digest: String
        public var omitted: [String]

        public init(id: String, displayTitle: String, parent: String?, digest: String, omitted: [String]) {
            self.id = id
            self.displayTitle = displayTitle
            self.parent = parent
            self.digest = digest
            self.omitted = omitted
        }
    }

    public struct Digests: Hashable, Sendable, Codable {
        public var containers: [ContainerDigest]
        public var next: String?
    }

    /// The library's attention: its counts, and a page of its entries, of one kind when one is named,
    /// after the cursor a page gave. Operator only.
    public func attention(
        of library: String,
        kind: String? = nil,
        limit: Int? = nil,
        next: String? = nil
    ) async throws -> Attention {
        try await send("GET", Self.paged("/v1/libraries/\(library)/attention", kind: kind, limit: limit, next: next))
    }

    /// A page of the library's digests, after the cursor a page gave.
    public func digests(of library: String, limit: Int? = nil, next: String? = nil) async throws -> Digests {
        try await send("GET", Self.paged("/v1/libraries/\(library)/digests", limit: limit, next: next))
    }

    private static func paged(_ route: String, kind: String? = nil, limit: Int?, next: String?) -> String {
        var path = URLComponents()
        path.path = route
        let items = [
            kind.map { URLQueryItem(name: "kind", value: $0) },
            limit.map { URLQueryItem(name: "limit", value: String($0)) },
            next.map { URLQueryItem(name: "next", value: $0) },
        ]
        .compactMap { $0 }
        path.queryItems = items.isEmpty ? nil : items
        return path.string ?? route
    }
}
