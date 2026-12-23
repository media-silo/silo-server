// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

#if canImport(SwiftUI)
import SiloAdminKit
import SiloClient
import SwiftUI

/// What each library needs, in three sections, each counted beside its name and each entry with the
/// action that settles it: rules, its out-of-date presentations; smddb, its containers smddb lacks or
/// holds otherwise; and disk, its missing containers and its last walk's findings. Nothing here
/// makes anything again. `Attention.md`.
struct PendingPane: View {
    let silo: AdminConsole.Silo
    let model: ConsoleModel

    var body: some View {
        List {
            if model.pendingActions[silo.id] == nil {
                ProgressView("Asking the silo…")
            }
            ForEach(model.pendingActions[silo.id] ?? [], id: \.library) { library in
                Section {
                    RulesSection(library: library, silo: silo, model: model)
                    SmddbSection(library: library, silo: silo, model: model)
                    DiskSection(library: library, silo: silo, model: model)
                } header: {
                    HStack {
                        Text(library.library)
                        Spacer()
                        Text(library.count == 0 ? "Nothing pending" : "\(library.count) pending")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .sectionPanel()
        .task(id: silo.id) { await model.loadPending(for: silo) }
    }
}

/// A section's *Update All…*: what it does, said on hover, and the sheet it opens, which asks first.
private struct UpdateAll {
    var help: String
    var action: () -> Void
}

/// A section's disclosure, its name counted, open or closed as the operator last left it.
private struct PendingSection<Content: View>: View {
    let title: String
    let systemImage: String
    let count: Int?
    let library: PendingLibrary
    let silo: AdminConsole.Silo
    let model: ConsoleModel
    /// What settles every entry of the section that one act can, where there is such an act.
    var updateAll: UpdateAll?
    @ViewBuilder let content: () -> Content

    private var expanded: Binding<Bool> {
        Binding(
            get: { model.isPendingSectionOpen(title, of: library.library, on: silo.id) },
            set: { model.setPendingSection(title, of: library.library, on: silo.id, open: $0) }
        )
    }

    var body: some View {
        DisclosureGroup(isExpanded: expanded) {
            if expanded.wrappedValue { content() }
        } label: {
            HStack {
                Label(title, systemImage: systemImage)
                Spacer()
                if let updateAll {
                    Button("Update All…", action: updateAll.action)
                        .controlSize(.small)
                        .disabled(!library.pending.attention.available)
                        .help(library.pending.attention.available ? updateAll.help : "The library is unavailable")
                }
                if let count { Text("\(count)").monospacedDigit().foregroundStyle(.secondary) }
            }
        }
    }
}

/// A group's head, a button that opens it in the library's tree.
private struct ContainerLink: View {
    let id: String
    let library: PendingLibrary
    let silo: AdminConsole.Silo
    let model: ConsoleModel

    var body: some View {
        Button(library.pending.titles[id] ?? id) {
            Task { await model.showInLibrary(id, in: library.library, on: silo) }
        }
        .buttonStyle(.link)
        .help("Show it in the library")
    }
}

// MARK: - Rules

private struct RulesSection: View {
    let library: PendingLibrary
    let silo: AdminConsole.Silo
    let model: ConsoleModel

    var body: some View {
        PendingSection(
            title: "Rules",
            systemImage: "slider.horizontal.3",
            count: library.rules,
            library: library,
            silo: silo,
            model: model
        ) {
            let pending = library.pending.outOfDate.pending
            if pending > 0 {
                Text("\(pending) still to be checked").font(.caption).foregroundStyle(.secondary)
            }
            if library.rules == 0 {
                Text("Nothing out of date").foregroundStyle(.secondary)
            }
            ForEach(AdminConsole.rulesGroups(of: library.pending), id: \.head) { group in
                VStack(alignment: .leading, spacing: 6) {
                    if group.head.isEmpty {
                        Text("No container").foregroundStyle(.secondary)
                    } else {
                        ContainerLink(id: group.head, library: library, silo: silo, model: model)
                    }
                    ForEach(group.items, id: \.recipe) { OutOfDateRow(presentation: $0) }
                }
            }
        }
    }
}

// MARK: - smddb

private struct SmddbSection: View {
    let library: PendingLibrary
    let silo: AdminConsole.Silo
    let model: ConsoleModel
    /// The containers *Update All…* was asked for, as they differed then.
    @State private var takingAll: TakeAll?

    private struct TakeAll: Identifiable {
        let id = UUID()
        var containers: [SiloClient.ContainerDigest]
    }

    private var updateAll: UpdateAll? {
        guard let differing = library.smddb?.differing, !differing.isEmpty else { return nil }
        return UpdateAll(help: "Take smddb's record for every container that differs from it") {
            takingAll = TakeAll(containers: differing)
        }
    }

    var body: some View {
        PendingSection(
            title: "smddb",
            systemImage: "books.vertical",
            count: library.smddb?.count,
            library: library,
            silo: silo,
            model: model,
            updateAll: updateAll
        ) {
            if let smddb = library.smddb {
                if smddb.count == 0 {
                    Text("Every container matches smddb's record").foregroundStyle(.secondary)
                }
                ForEach(smddb.lacking, id: \.head) { group in
                    HStack {
                        ContainerLink(id: group.head, library: library, silo: silo, model: model)
                        Text(
                            group.items.count == 1
                                ? "smddb lacks it" : "smddb lacks it and \(group.items.count - 1) beneath it"
                        )
                        .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Propose…") {
                            Task { await model.proposeToSmddb(group.head, in: library.library, on: silo) }
                        }
                    }
                }
                ForEach(smddb.differing, id: \.id) { digest in
                    HStack {
                        ContainerLink(id: digest.id, library: library, silo: silo, model: model)
                        Text("differs from smddb's record").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Compare…") {
                            Task { await model.takeSmddbRecord(digest.id, in: library.library, on: silo) }
                        }
                        .help("smddb's record as an edit draft, with how it differs from the library's")
                    }
                }
            } else {
                Text(model.smddbProblem ?? "smddb's clone cannot be read.").foregroundStyle(.secondary)
            }
        }
        .sheet(item: $takingAll) { asked in
            TakeAllSheet(containers: asked.containers, library: library.library, silo: silo, model: model)
        }
    }
}

/// Taking smddb's record for every container that differs: the containers named and what is lost said
/// before anything is stored, then what each came to. Closing it stops before the next container.
private struct TakeAllSheet: View {
    let containers: [SiloClient.ContainerDigest]
    let library: String
    let silo: AdminConsole.Silo
    let model: ConsoleModel

    @Environment(\.dismiss) private var dismiss
    @State private var taking: TakingAll?
    @State private var work: Task<Void, Never>?
    @State private var finished = false

    private var working: Bool { work != nil && !finished }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Take smddb's Record for \(containers.count) in \(library)").font(.headline)
            Text(summary).fixedSize(horizontal: false, vertical: true)
            if let failure = taking?.failure {
                Label(failure, systemImage: "exclamationmark.octagon").foregroundStyle(.red)
            }
            List(containers, id: \.id) { container in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(container.displayTitle)
                        Spacer()
                        outcome(of: container.id)
                    }
                    if case .kept(let reason)? = taking?.outcomes[container.id] {
                        Text(reason).font(.caption).foregroundStyle(.orange).textSelection(.enabled)
                    }
                }
            }
            .frame(minHeight: 160, maxHeight: 320)
            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                if working {
                    Button("Stop") { work?.cancel() }.keyboardShortcut(.cancelAction)
                } else {
                    Button(finished ? "Done" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                if work == nil {
                    Button("Take All", role: .destructive, action: start)
                }
            }
        }
        .padding(20)
        .frame(minWidth: 480)
        .interactiveDismissDisabled(working)
        .onDisappear { work?.cancel() }
    }

    private var summary: String {
        guard work != nil else {
            return "Each container's own fields become smddb's. Changes made in the library and not yet proposed "
                + "to smddb are lost. An outline smddb cannot hold, as one read from TMDb, stays, and so do "
                + "presentations; a folder is renamed where its container's name changes."
        }
        let taken = "\(taking?.taken ?? 0) of \(containers.count) taken"
        return finished ? taken + "." : taken + "…"
    }

    @ViewBuilder private func outcome(of id: String) -> some View {
        switch taking?.outcomes[id] {
        case .taken?: Label("Taken", systemImage: "checkmark").foregroundStyle(.secondary)
        case .nothingToTake?: Text("No longer differs").foregroundStyle(.secondary)
        case .kept?: Label("Not taken", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        case nil: EmptyView()
        }
    }

    private func start() {
        work = Task {
            await model.takeAllSmddbRecords(containers.map(\.id), in: library, on: silo) { taking = $0 }
            finished = true
        }
    }
}

// MARK: - Disk

private struct DiskSection: View {
    let library: PendingLibrary
    let silo: AdminConsole.Silo
    let model: ConsoleModel
    @State private var layingOut = false

    private var updateAll: UpdateAll? {
        guard library.hasLayoutNames else { return nil }
        return UpdateAll(help: "Lay the library out again, renaming every folder the layout names otherwise") {
            layingOut = true
        }
    }

    var body: some View {
        PendingSection(
            title: "Disk",
            systemImage: "internaldrive",
            count: library.disk,
            library: library,
            silo: silo,
            model: model,
            updateAll: updateAll
        ) {
            let attention = library.pending.attention
            if !attention.available {
                Text(
                    "The library is unavailable. "
                        + (attention.walkedAt.map {
                            "Its last walk, \($0.formatted(date: .abbreviated, time: .shortened)), found these."
                        } ?? "It has not been walked since the silo started.")
                )
                .font(.caption).foregroundStyle(.orange)
            }
            if library.disk == 0 {
                Text("Every container was reached, and the walk found nothing").foregroundStyle(.secondary)
            }
            ForEach(AdminConsole.diskGroups(of: library.entries), id: \.head) { group in
                DiskGroupRow(group: group, library: library, silo: silo, model: model)
            }
            if library.next != nil {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .task { await model.loadMoreAttention(of: library.library, on: silo) }
            }
        }
        .sheet(isPresented: $layingOut) {
            LayOutSheet(silo: silo, library: library.library, model: model)
        }
    }
}

/// One group of the disk section, with its kind's action: forgetting a missing group, laying the
/// library out again, reading the content again, or opening the container to fix by hand.
private struct DiskGroupRow: View {
    let group: AdminConsole.Group<SiloClient.Attention.Entry>
    let library: PendingLibrary
    let silo: AdminConsole.Silo
    let model: ConsoleModel
    @State private var forgetting = false
    @State private var layingOut = false

    private var kind: String { group.items.first?.kind ?? "" }
    private var head: String? { group.items.first?.group }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if let head {
                    ContainerLink(id: head, library: library, silo: silo, model: model)
                } else {
                    Text(group.items.first?.path ?? "The library").font(.body.monospaced())
                }
                if kind == "missing", let missing = group.items.first?.missing {
                    MissingBadge(missing: missing)
                } else {
                    Text(Self.title(of: kind)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                action
            }
            if kind == "missing" {
                if group.items.count > 1 {
                    Text("With the \(group.items.count - 1) missing beneath it").font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(Array(group.items.enumerated()), id: \.offset) { _, entry in
                    Label(
                        entry.text ?? "",
                        systemImage: entry.severity == .error ? "exclamationmark.octagon" : "exclamationmark.triangle"
                    )
                    .font(.caption)
                    .foregroundStyle(entry.severity == .error ? .red : .orange)
                }
            }
        }
        .confirmationDialog(
            "Forget \(group.items.count == 1 ? "it" : "these \(group.items.count)")?",
            isPresented: $forgetting
        ) {
            Button("Forget", role: .destructive) {
                guard let head else { return }
                Task { await model.forgetMissingGroup(head, in: library.library, on: silo) }
            }
        } message: {
            Text(ContainerDetail.forgetMessage(forgotten))
        }
        .sheet(isPresented: $layingOut) {
            LayOutSheet(silo: silo, library: library.library, model: model)
        }
    }

    /// The containers forgetting the group forgets, by title: its head first.
    private var forgotten: [String] {
        group.items.compactMap(\.container).map { library.pending.titles[$0] ?? $0 }
    }

    @ViewBuilder private var action: some View {
        switch kind {
        case "missing":
            Button("Forget…", role: .destructive) { forgetting = true }.disabled(head == nil)
        case "layoutName":
            Button("Lay Out Again…") { layingOut = true }
        case "attributionExpired":
            if let head {
                Button("Read Again…") { Task { await model.reviewAgain(head, in: library.library, on: silo) } }
                    .help("Its outline and artwork read again from their providers, in its review")
            }
        default:
            if let head {
                Button("Open") { Task { await model.showInLibrary(head, in: library.library, on: silo) } }
                    .help("Fix it by hand in the library")
            }
        }
    }

    /// A finding's kind, in words.
    static func title(of kind: String) -> String {
        titles[kind] ?? kind
    }

    private static let titles = [
        "unreadable": "unreadable",
        "unreferenced": "nothing references it",
        "unexpectedChild": "a child that is not its own",
        "childEscapes": "a child outside its folder",
        "childNotThere": "a child not there",
        "filedTwice": "filed twice",
        "layoutName": "not named as the layout names it",
        "attributionExpired": "a provider's content kept too long",
        "artwork": "artwork",
        "invalid": "invalid",
    ]
}
#endif
