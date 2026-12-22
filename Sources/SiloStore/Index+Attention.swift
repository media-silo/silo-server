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

    /// The sidecars' bytes of the library's containers, missing or not, ordered by id, from the first
    /// after `id` when one is given, at most `limit` of them.
    public func documents(in library: String, after id: String?, limit: Int) throws -> [(id: String, document: Data)] {
        try queue.read { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT id, document FROM container
                    WHERE library = ? AND id > ?
                    ORDER BY id LIMIT ?
                    """,
                arguments: [library, id ?? "", limit]
            )
            .map { ($0["id"], $0["document"]) }
        }
    }
}
