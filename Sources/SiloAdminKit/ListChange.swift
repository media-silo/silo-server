// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

/// One row of a list a draft edits, read against the base's list: an entry kept as it was, added,
/// changed from one of the base's, or one of the base's the draft has removed. The rows are in the
/// draft's order, each removed entry where it stood among those kept, so that it can be shown in
/// its place and put back there.
public enum ListChange<Element: Hashable & Sendable>: Hashable, Sendable {
    /// The draft's entry at `index`, as the base has it.
    case kept(index: Int)
    /// The draft's entry at `index`, which the base does not have.
    case added(index: Int)
    /// The draft's entry at `index`, which was `was` in the base.
    case changed(index: Int, was: Element)
    /// The base's entry, which the draft does not have; restored, it goes in at `position` in the draft.
    case removed(Element, position: Int)

    /// The rows of an edited list against its base. An entry equal in both is kept. An entry not in
    /// both is paired with one the base had, as a change, when `sameItem` says the two are one thing
    /// (a person by name, a reference by provider), or else when it stands in the same gap between
    /// kept entries and `resembles` says it could be that one being retyped. What is left is added,
    /// or removed: one person put in another's place is the one removed and the other added.
    public static func rows(
        from base: [Element],
        to edited: [Element],
        sameItem: (Element, Element) -> Bool,
        resembles: (Element, Element) -> Bool
    ) -> [ListChange] {
        var removed: [Int] = []
        var inserted: [Int] = []
        for change in edited.difference(from: base) {
            switch change {
            case .remove(let offset, _, _): removed.append(offset)
            case .insert(let offset, _, _): inserted.append(offset)
            }
        }
        removed.sort()
        inserted.sort()
        let removedSet = Set(removed)
        let insertedSet = Set(inserted)
        // An entry's gap: how many kept entries come before it in its own list.
        let baseGap = { (index: Int) in (0..<index).filter { !removedSet.contains($0) }.count }
        let editedGap = { (index: Int) in (0..<index).filter { !insertedSet.contains($0) }.count }

        var was: [Int: Int] = [:]
        var unpaired = removed
        for index in inserted {
            if let found = unpaired.firstIndex(where: { sameItem(base[$0], edited[index]) }) {
                was[index] = unpaired.remove(at: found)
            }
        }
        for index in inserted where was[index] == nil {
            if let found = unpaired.firstIndex(where: {
                baseGap($0) == editedGap(index) && resembles(base[$0], edited[index])
            }) {
                was[index] = unpaired.remove(at: found)
            }
        }

        let removals = unpaired.map { (gap: baseGap($0), entry: base[$0]) }
        var rows: [ListChange] = []
        var keptSoFar = 0
        for index in edited.indices {
            if !insertedSet.contains(index) {
                rows += removals.filter { $0.gap == keptSoFar }.map { .removed($0.entry, position: index) }
                rows.append(.kept(index: index))
                keptSoFar += 1
            } else if let old = was[index] {
                rows.append(.changed(index: index, was: base[old]))
            } else {
                rows.append(.added(index: index))
            }
        }
        rows += removals.filter { $0.gap == keptSoFar }.map { .removed($0.entry, position: edited.count) }
        return rows
    }

    /// The draft's index of the entry the row shows; nil for an entry the draft has removed.
    public var index: Int? {
        switch self {
        case .kept(let index), .added(let index), .changed(let index, _): index
        case .removed: nil
        }
    }

    /// Whether one text could be the other part-way through being typed or corrected: one begins the
    /// other, ignoring case, or they are a couple of edits apart.
    public static func resembling(_ one: String, _ other: String) -> Bool {
        let one = Array(one.lowercased())
        let other = Array(other.lowercased())
        if one.starts(with: other) || other.starts(with: one) { return true }
        // Levenshtein distance, one row at a time.
        var previous = Array(0...other.count)
        for (row, character) in one.enumerated() {
            var current = [row + 1]
            for (column, against) in other.enumerated() {
                current.append(
                    Swift.min(
                        previous[column + 1] + 1,
                        current[column] + 1,
                        previous[column] + (character == against ? 0 : 1)
                    )
                )
            }
            previous = current
        }
        return previous[other.count] <= 2
    }

    /// The rows of a list with nothing to read it against: every entry kept.
    public static func unmarked(_ edited: [Element]) -> [ListChange] {
        edited.indices.map { .kept(index: $0) }
    }
}
