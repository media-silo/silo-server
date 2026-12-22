// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import GRDB

// MARK: - What a library needs, and its containers' documents

/// The reads a library's attention and its digests are answered from. `Attention.md`.
extension Index {
    /// Each container the library holds, missing or not, with the container above it, by id.
    public func parents(in library: String) throws -> [String: String] {
        try Dictionary(
            places(in: library).compactMap { place in place.parent.map { (place.id, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// One container's sidecar bytes, with what names it and places it: its title as the console
    /// shows it, and the container above it.
    public struct HeldDocument: Sendable {
        public var id: String
        public var displayTitle: String
        public var parent: String?
        public var document: Data
    }

    /// The sidecars' bytes of the library's containers, missing or not, ordered by id, from the first
    /// after `id` when one is given, at most `limit` of them.
    public func documents(in library: String, after id: String?, limit: Int) throws -> [HeldDocument] {
        try queue.read { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT id, displayTitle, parent, document FROM container
                    WHERE library = ? AND id > ?
                    ORDER BY id LIMIT ?
                    """,
                arguments: [library, id ?? "", limit]
            )
            .map { row in
                HeldDocument(
                    id: row["id"],
                    displayTitle: row["displayTitle"],
                    parent: row["parent"],
                    document: row["document"]
                )
            }
        }
    }
}
