// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import SiloClient
import SiloKit
import SmdKit

// MARK: - Pending actions

/// What each library needs, in three sections: its out-of-date presentations, its containers against
/// smddb, and its disk as the silo's attention answers it. `Attention.md`.
extension AdminConsole {
    /// One library's pending actions as first read: its out-of-date report, its attention's counts and
    /// first page, and every container's digest, which name and place the containers the other two
    /// mention by id.
    public struct LibraryPending: Hashable, Sendable {
        public var library: String
        public var outOfDate: SiloClient.OutOfDateReport
        public var attention: SiloClient.Attention
        public var digests: [SiloClient.ContainerDigest]

        /// Each container's title, by id.
        public var titles: [String: String] {
            Dictionary(digests.map { ($0.id, $0.displayTitle) }, uniquingKeysWith: { first, _ in first })
        }

        /// Each container's parent, by id.
        public var parents: [String: String] {
            Dictionary(
                digests.compactMap { digest in digest.parent.map { (digest.id, $0) } },
                uniquingKeysWith: { first, _ in first }
            )
        }
    }

    /// The pages the console reads digests in.
    static let digestPage = 500

    /// Each library's pending actions, in the order the silo lists its libraries.
    public func pending(of silo: Silo) async throws -> [LibraryPending] {
        try await withOperator(silo) { client in
            var pending: [LibraryPending] = []
            for library in try await client.settings().editable.libraries {
                pending.append(
                    LibraryPending(
                        library: library.id,
                        outOfDate: try await client.outOfDate(in: library.id),
                        attention: try await client.attention(of: library.id),
                        digests: try await Self.digests(of: library.id, with: client)
                    )
                )
            }
            return pending
        }
    }

    /// The page of a library's attention after the cursor a page gave.
    public func attention(of library: String, after next: String, of silo: Silo) async throws -> SiloClient.Attention {
        try await withOperator(silo) { try await $0.attention(of: library, next: next) }
    }

    /// Every page of a library's digests.
    static func digests(of library: String, with client: SiloClient) async throws -> [SiloClient.ContainerDigest] {
        var digests: [SiloClient.ContainerDigest] = []
        var next: String?
        repeat {
            let page = try await client.digests(of: library, limit: digestPage, next: next)
            digests += page.containers
            next = page.next
        } while next != nil
        return digests
    }

    // MARK: Grouping

    /// Items gathered under the highest item above each that is itself among them: a tree's top, and
    /// what is beneath it, in the order the items came.
    public struct Group<Item: Hashable & Sendable>: Hashable, Sendable {
        public var head: String
        public var items: [Item]
    }

    /// The highest container above `id`, by the parents, that `among` holds; `id` itself when none is.
    public nonisolated static func top(of id: String, among: Set<String>, parents: [String: String]) -> String {
        var top = id
        var current = id
        var seen: Set<String> = [id]
        while let parent = parents[current], seen.insert(parent).inserted {
            current = parent
            if among.contains(parent) { top = parent }
        }
        return top
    }

    /// The highest container above `id` in its library: the one at the library's top it is under.
    public nonisolated static func root(of id: String, parents: [String: String]) -> String {
        var current = id
        var seen: Set<String> = [id]
        while let parent = parents[current], seen.insert(parent).inserted { current = parent }
        return current
    }

    /// Items grouped by a key, the groups in the order their first item came.
    public nonisolated static func grouped<Item: Hashable & Sendable>(
        _ items: [Item],
        by head: (Item) -> String
    ) -> [Group<Item>] {
        var groups: [Group<Item>] = []
        var index: [String: Int] = [:]
        for item in items {
            let key = head(item)
            if let position = index[key] {
                groups[position].items.append(item)
            } else {
                index[key] = groups.count
                groups.append(Group(head: key, items: [item]))
            }
        }
        return groups
    }

    /// A library's out-of-date presentations, grouped by the container at the library's top each is
    /// under.
    public nonisolated static func rulesGroups(
        of pending: LibraryPending
    ) -> [Group<SiloClient.OutOfDatePresentation>] {
        let parents = pending.parents
        return grouped(pending.outOfDate.presentations) { presentation in
            presentation.container.map { root(of: $0, parents: parents) } ?? ""
        }
    }

    /// A library's attention entries as one entry each group: missing containers, then each kind of
    /// finding, each group under the container the silo named. A finding about no container is its
    /// own group.
    public nonisolated static func diskGroups(
        of entries: [SiloClient.Attention.Entry]
    ) -> [Group<SiloClient.Attention.Entry>] {
        var ordinal = 0
        return grouped(entries) { entry in
            ordinal += 1
            return "\(entry.kind)/" + (entry.group ?? "#\(ordinal)")
        }
    }

    // MARK: smddb

    /// How a library's containers stand against smddb's clone, by digest: those whose ids it lacks,
    /// grouped under the highest of them above each, since proposing that one proposes those beneath
    /// it; and those whose digests differ from the clone's record, less the fields the library left
    /// out. No container is read from the silo to tell.
    public struct SmddbComparison: Hashable, Sendable {
        public var lacking: [Group<SiloClient.ContainerDigest>]
        public var differing: [SiloClient.ContainerDigest]

        /// What the smddb section counts: each group smddb lacks, and each container that differs.
        public var count: Int { lacking.count + differing.count }
    }

    public nonisolated static func compare(
        _ pending: LibraryPending,
        with database: any ContainerDatabase
    ) async throws -> SmddbComparison {
        let records = Dictionary(
            try await database.containers().map { ($0.id.value, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var lacking: [SiloClient.ContainerDigest] = []
        var differing: [SiloClient.ContainerDigest] = []
        for digest in pending.digests {
            guard let record = records[digest.id] else {
                lacking.append(digest)
                continue
            }
            if SiloKit.ContainerDigest.digest(of: record, omitting: digest.omitted) != digest.digest {
                differing.append(digest)
            }
        }
        let lacked = Set(lacking.map(\.id))
        let parents = pending.parents
        return SmddbComparison(
            lacking: grouped(lacking) { top(of: $0.id, among: lacked, parents: parents) },
            differing: differing
        )
    }
}
