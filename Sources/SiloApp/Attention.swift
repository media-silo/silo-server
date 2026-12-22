// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloLibrary
import SiloStore

/// What a library needs, as the silo knows it: its missing containers and its last applied walk's
/// findings, as entries each grouped by the highest container above it that is an entry of the same
/// kind, so that a season missing with its episodes is one group. `Attention.md`.
package enum Attention {
    /// An entry's place in the order the entries are paged in: by kind, then by group, the group by
    /// the path of its highest entry, then from the top of the group down, by depth and path, and
    /// last by where a finding came in the walk's report. A page's cursor is the last entry's.
    package struct Key: Hashable, Sendable, Codable, Comparable {
        var kind: Int
        var group: String
        var depth: Int
        var path: String
        var ordinal: Int

        package static func < (lhs: Key, rhs: Key) -> Bool {
            (lhs.kind, lhs.group, lhs.depth, lhs.path, lhs.ordinal)
                < (rhs.kind, rhs.group, rhs.depth, rhs.path, rhs.ordinal)
        }
    }

    package struct Entry: Hashable, Sendable {
        /// `missing`, or the finding's kind.
        package var kind: String
        package var group: String?
        package var container: String?
        package var path: String?
        package var severity: Finding.Severity?
        package var text: String?
        package var missing: IndexedMissing?
        package var key: Key
    }

    /// The kinds of entry, in the order they are listed: missing containers first, then findings in
    /// the order their kinds are declared.
    package static let kinds: [String] = ["missing"] + Finding.Kind.allCases.map(\.rawValue)

    /// A finding a walk made without a kind is an invalid sidecar's: every other names its own.
    static func kind(of finding: Finding) -> String {
        (finding.kind ?? .invalid).rawValue
    }

    /// Every entry, in order.
    package static func entries(
        missing: [IndexedMissing],
        findings: [Finding],
        parents: [String: String]
    ) -> [Entry] {
        var entries: [Entry] = []

        let missingPaths = Dictionary(missing.map { ($0.id, $0.path) }, uniquingKeysWith: { first, _ in first })
        for container in missing {
            let (top, depth) = highest(above: container.id, among: missingPaths, parents: parents)
            entries.append(
                Entry(
                    kind: "missing",
                    group: top,
                    container: container.id,
                    path: container.path,
                    missing: container,
                    key: Key(kind: 0, group: missingPaths[top] ?? "", depth: depth, path: container.path, ordinal: 0)
                )
            )
        }

        // The path of each container's first finding of a kind: what a group of that kind is ordered by.
        var paths: [String: [String: String]] = [:]
        for finding in findings {
            guard let container = finding.container else { continue }
            let kind = kind(of: finding)
            if paths[kind]?[container] == nil { paths[kind, default: [:]][container] = finding.path ?? "" }
        }
        for (ordinal, finding) in findings.enumerated() {
            let kind = kind(of: finding)
            let rank = kinds.firstIndex(of: kind) ?? kinds.count
            let path = finding.path ?? ""
            var group: String?
            var key = Key(kind: rank, group: path, depth: 0, path: path, ordinal: ordinal)
            if let container = finding.container {
                let among = paths[kind] ?? [:]
                let (top, depth) = highest(above: container, among: among, parents: parents)
                group = top
                key.group = among[top] ?? path
                key.depth = depth
            }
            entries.append(
                Entry(
                    kind: kind,
                    group: group,
                    container: finding.container,
                    path: finding.path,
                    severity: finding.severity,
                    text: finding.text,
                    key: key
                )
            )
        }
        return entries.sorted { $0.key < $1.key }
    }

    /// The highest container above `id`, by the parents, that is among those given, and how many of
    /// those given lie above `id` up to it: `id` itself, at none, when none above it is. One between
    /// them that is not among them does not part them, as a season with no finding of a kind does not
    /// part its series from its episodes.
    static func highest(above id: String, among: [String: String], parents: [String: String]) -> (String, Int) {
        var top = id
        var depth = 0
        var current = id
        var seen: Set<String> = [id]
        while let parent = parents[current], seen.insert(parent).inserted {
            current = parent
            if among[parent] != nil {
                top = parent
                depth += 1
            }
        }
        return (top, depth)
    }

    /// How many findings there are of a kind and severity.
    package struct FindingCount: Hashable, Sendable {
        package var kind: String
        package var severity: Finding.Severity
        package var count: Int
    }

    /// The count of the findings of each kind and severity there are any of, in the order the kinds
    /// are listed, errors before warnings.
    package static func findingCounts(_ findings: [Finding]) -> [FindingCount] {
        var counts: [String: [Finding.Severity: Int]] = [:]
        for finding in findings { counts[kind(of: finding), default: [:]][finding.severity, default: 0] += 1 }
        return kinds.flatMap { kind in
            [Finding.Severity.error, .warning].compactMap { severity in
                counts[kind]?[severity].map { FindingCount(kind: kind, severity: severity, count: $0) }
            }
        }
    }
}

/// A page of a list in a fixed order: at most `limit` of what comes after the cursor, and the cursor
/// of the page after it while there is one. A cursor is the last item's key, so a page reads on from
/// where the last ended whatever changed between them.
package enum Paging {
    /// A page's size, when the request names none.
    package static let defaultLimit = 100
    /// The most a page holds.
    package static let maximumLimit = 500

    package static func limit(_ asked: Int?) -> Int {
        min(max(asked ?? defaultLimit, 1), maximumLimit)
    }

    package static func cursor<Key: Encodable>(_ key: Key) throws -> String {
        try JSONEncoder().encode(key).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    package static func key<Key: Decodable>(_ cursor: String?, as type: Key.Type = Key.self) throws -> Key? {
        guard let cursor else { return nil }
        var base64 = cursor.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64), let key = try? JSONDecoder().decode(Key.self, from: data) else {
            throw BadCursor()
        }
        return key
    }

    /// The page of `sorted` after `after`, and the next page's cursor while there is one.
    package static func page<Item, Key: Comparable & Encodable>(
        _ sorted: [Item],
        by key: (Item) -> Key,
        after: Key?,
        limit: Int
    ) throws -> (items: [Item], next: String?) {
        let rest = after.map { after in sorted.drop(while: { key($0) <= after }) } ?? sorted[...]
        let items = Array(rest.prefix(limit))
        guard rest.count > limit, let last = items.last else { return (items, nil) }
        return (items, try cursor(key(last)))
    }
}

/// A cursor this silo did not give.
package struct BadCursor: Error {}
