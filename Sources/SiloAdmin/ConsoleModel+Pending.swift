// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

#if canImport(SwiftUI)
import Foundation
import SiloAdminKit
import SiloClient

// MARK: - Pending actions

/// What each library needs, in three sections, each entry with the action that settles it: its
/// out-of-date presentations, its containers against smddb, and its disk as the silo's attention
/// answers it. `Attention.md`.
struct PendingLibrary: Hashable, Sendable {
    var pending: AdminConsole.LibraryPending
    /// The attention's entries read so far, a page at a time, and the cursor for the next page.
    var entries: [SiloClient.Attention.Entry]
    var next: String?
    /// How the library stands against smddb's clone; nil while no clone can be read.
    var smddb: AdminConsole.SmddbComparison?

    var library: String { pending.library }

    var rules: Int { pending.outOfDate.presentations.count }
    var disk: Int { pending.attention.counts.disk }
    /// What the library's sections count together.
    var count: Int { rules + (smddb?.count ?? 0) + disk }
}

extension ConsoleModel {
    static let openPendingSectionsKey = "openPendingSections"

    /// A Pending Actions section of a library, as `openPendingSections` names it.
    static func pendingSection(_ section: String, of library: String, on silo: AdminConsole.Silo.ID) -> String {
        "\(silo)/\(library)/\(section)"
    }

    /// Whether the operator left a library's section open.
    func isPendingSectionOpen(_ section: String, of library: String, on silo: AdminConsole.Silo.ID) -> Bool {
        openPendingSections.contains(Self.pendingSection(section, of: library, on: silo))
    }

    /// Opens or closes a library's section, and keeps that on this Mac.
    func setPendingSection(_ section: String, of library: String, on silo: AdminConsole.Silo.ID, open: Bool) {
        let name = Self.pendingSection(section, of: library, on: silo)
        if open { openPendingSections.insert(name) } else { openPendingSections.remove(name) }
        UserDefaults.standard.set(openPendingSections.sorted(), forKey: Self.openPendingSectionsKey)
    }

    /// Reads what each library needs: the counts, and the first page of each library's attention. A
    /// library whose counts and first page are as they were keeps the pages the operator has scrolled
    /// through; one that moved starts again from its first page.
    func loadPending(for silo: AdminConsole.Silo) async {
        guard let read = try? await console.pending(of: silo) else { return }
        let before = Dictionary(
            (pendingActions[silo.id] ?? []).map { ($0.library, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        pendingActions[silo.id] = read.map { pending in
            if let kept = before[pending.library], kept.pending.attention.counts == pending.attention.counts,
                kept.entries.starts(with: pending.attention.entries)
            {
                return PendingLibrary(pending: pending, entries: kept.entries, next: kept.next, smddb: kept.smddb)
            }
            return PendingLibrary(pending: pending, entries: pending.attention.entries, next: pending.attention.next)
        }
        await comparePendingWithSmddb(of: silo.id)
    }

    /// Compares each library's digests with smddb's clone, or forgets the comparisons when no clone
    /// can be read.
    func comparePendingWithSmddb(of silo: AdminConsole.Silo.ID) async {
        for index in pendingActions[silo].map({ Array($0.indices) }) ?? [] {
            guard let library = pendingActions[silo]?[index] else { continue }
            var compared: AdminConsole.SmddbComparison?
            if let database { compared = try? await AdminConsole.compare(library.pending, with: database) }
            pendingActions[silo]?[index].smddb = compared
        }
    }

    /// Reads the next page of a library's attention, as the operator scrolls to the end of it.
    func loadMoreAttention(of library: String, on silo: AdminConsole.Silo) async {
        guard let index = pendingActions[silo.id]?.firstIndex(where: { $0.library == library }),
            let next = pendingActions[silo.id]?[index].next,
            let page = try? await console.attention(of: library, after: next, of: silo),
            pendingActions[silo.id]?[index].next == next
        else { return }
        pendingActions[silo.id]?[index].entries += page.entries
        pendingActions[silo.id]?[index].next = page.next
    }

    /// Opens a container in the Libraries section, chosen in its tree.
    func showInLibrary(_ container: String, in library: String, on silo: AdminConsole.Silo) async {
        section = .libraries
        await select(ContainerKey(silo: silo.id, library: library, container: container))
    }

    /// Forgets a missing group, the containers missing beneath its head going with it, and reads the
    /// library's pending actions again.
    func forgetMissingGroup(_ head: String, in library: String, on silo: AdminConsole.Silo) async {
        await forgetMissing(ContainerKey(silo: silo.id, library: library, container: head))
        await loadPending(for: silo)
    }

    /// Reads a container's content again, from Wikidata and TMDb, as its review walk does: what settles
    /// an attribution that has expired.
    func reviewAgain(_ container: String, in library: String, on silo: AdminConsole.Silo) async {
        await showInLibrary(container, in: library, on: silo)
        await review(ContainerKey(silo: silo.id, library: library, container: container), on: silo)
    }

    /// Opens smddb's record of a container that differs from it as an edit draft, the difference
    /// shown, from the Libraries section: what the container's own "Take smddb's Record" does.
    func takeSmddbRecord(_ container: String, in library: String, on silo: AdminConsole.Silo) async {
        await showInLibrary(container, in: library, on: silo)
        await takeSmddbRecord(of: ContainerKey(silo: silo.id, library: library, container: container))
    }

    /// Proposes a container smddb lacks, with the ones beneath it, from the Libraries section.
    func proposeToSmddb(_ container: String, in library: String, on silo: AdminConsole.Silo) async {
        await showInLibrary(container, in: library, on: silo)
        await beginProposal(of: ContainerKey(silo: silo.id, library: library, container: container))
    }
}
#endif
