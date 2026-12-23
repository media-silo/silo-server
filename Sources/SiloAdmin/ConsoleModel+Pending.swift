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

    /// Whether the last walk found a folder the layout names otherwise, which laying out again settles.
    var hasLayoutNames: Bool {
        pending.attention.counts.findings.contains { $0.kind == "layoutName" && $0.count > 0 }
    }
}

/// Taking smddb's record for every container of a library that differed when it was asked: what each
/// came to so far, by id, and whether it is still going.
struct TakingAll: Hashable, Sendable {
    var outcomes: [String: AdminConsole.TakeOutcome] = [:]
    /// Why it stopped before the end, when the silo could not be reached or refused the console.
    var failure: String?

    var taken: Int { outcomes.values.count { $0 == .taken } }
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

    /// Takes smddb's record for each of the containers, one after another, telling `progress` as each is
    /// settled. One the silo refuses, or with a draft kept on this Mac, stays the library's and the rest
    /// go on; a failure to reach the silo stops it. Cancelled, it finishes the one under way and stops
    /// before the next. The library's readings and its pending actions are read again after.
    func takeAllSmddbRecords(
        _ ids: [String],
        in library: String,
        on silo: AdminConsole.Silo,
        progress: (TakingAll) -> Void
    ) async {
        guard let database else { return }
        loadContainerDrafts(for: silo)
        var taking = TakingAll()
        for id in ids {
            if Task.isCancelled { break }
            let key = ContainerKey(silo: silo.id, library: library, container: id)
            if containerDraft(for: key) != nil {
                taking.outcomes[id] = .kept("a draft of it is kept on this Mac; store or discard that first")
            } else {
                // Its own task, awaited, so that a stop does not cut short a store the silo is making.
                let console = console
                let one = Task {
                    try await console.takeSmddbRecord(of: id, in: library, of: silo, from: database)
                }
                do {
                    taking.outcomes[id] = try await one.value
                } catch {
                    taking.failure = describe(error)
                }
            }
            progress(taking)
            if taking.failure != nil { break }
        }
        // Read again even when stopped, since what was taken before that has changed the library.
        await Task {
            await loadContainers(for: silo)
            await openAgain(in: library, of: silo)
            await loadPending(for: silo)
        }.value
    }

    /// Proposes a container smddb lacks, with the ones beneath it, from the Libraries section.
    func proposeToSmddb(_ container: String, in library: String, on silo: AdminConsole.Silo) async {
        await showInLibrary(container, in: library, on: silo)
        await beginProposal(of: ContainerKey(silo: silo.id, library: library, container: container))
    }
}
#endif
