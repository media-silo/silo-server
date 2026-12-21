// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

#if canImport(SwiftUI)
import SiloAdminKit
import SiloClient
import SmdKit
import SwiftUI

/// How a library's container stands against smddb's record of it.
struct StandingLabel: View {
    let standing: AdminConsole.Standing?

    var body: some View {
        switch standing {
        case .matches?:
            Label("As smddb has it", systemImage: "checkmark.seal").foregroundStyle(.green)
        case .differs?:
            Label("Differs from smddb", systemImage: "arrow.left.arrow.right").foregroundStyle(.orange)
        case .absent?:
            Label("Not in smddb", systemImage: "questionmark.square.dashed").foregroundStyle(.secondary)
        case nil:
            EmptyView()
        }
    }
}

/// Bringing a container from smddb into a library, as three steps: finding it in the clone, choosing
/// what of the tree beneath it comes with it, and checking with the silo what the import would make
/// before it is made. A container the library holds opens as an edit from smddb's record instead; a
/// parent older than smddb's record is offered as one first.
struct ImportSheet: View {
    let importing: ConsoleModel.Importing
    let model: ConsoleModel
    @Environment(\.dismiss) private var dismiss

    private enum Step: Int, CaseIterable {
        case find, choose, check

        var title: String {
            switch self {
            case .find: "Find"
            case .choose: "Choose"
            case .check: "Check"
            }
        }
    }

    @State private var step: Step = .find
    @State private var query = ""
    @State private var found: [Container] = []
    @State private var picked: ContainerID?
    @State private var plan: AdminConsole.ImportPlan?
    @State private var chosen: Set<ContainerID> = []
    @State private var outcome: AdminConsole.ImportOutcome?
    /// Why the last thing asked of the silo failed, said here since an alert cannot show over a sheet.
    @State private var failure: String?
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Import from smddb into \(importing.library)").font(.title3.bold())
                Spacer()
                ForEach(Step.allCases, id: \.self) { each in
                    Text("\(each.rawValue + 1). \(each.title)")
                        .font(.caption)
                        .foregroundStyle(each == step ? .primary : .secondary)
                        .fontWeight(each == step ? .semibold : .regular)
                }
            }
            switch step {
            case .find: findStep
            case .choose: chooseStep
            case .check: checkStep
            }
            HStack {
                if step != .find, !isMade {
                    Button("Back") { back() }
                }
                Spacer()
                if isMade {
                    Button("Done") { dismiss() }.buttonStyle(.borderedProminent)
                } else {
                    Button("Cancel", role: .cancel) { dismiss() }
                    switch step {
                    case .find:
                        Button("Continue") { Task { await planPicked() } }
                            .buttonStyle(.borderedProminent)
                            .disabled(picked == nil || working)
                    case .choose:
                        Button("Continue") { step = .check }.buttonStyle(.borderedProminent)
                    case .check:
                        Button("Import") { Task { await run(dryRun: false) } }
                            .buttonStyle(.borderedProminent)
                            .disabled(!isWouldMake || working)
                    }
                }
            }
        }
        .padding()
        .frame(minWidth: 560, minHeight: 440)
    }

    // MARK: Steps

    private var findStep: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Title, or a provider's id such as tvdb:76107", text: $query)
                .textFieldStyle(.roundedBorder)
                .task(id: query) {
                    try? await Task.sleep(for: .milliseconds(200))
                    found = await model.searchSmddb(query)
                }
            List(found, id: \.id, selection: $picked) { container in
                VStack(alignment: .leading) {
                    Text(container.displayTitle)
                    Text("\(container.type.title), \(container.id.description)").font(.caption).foregroundStyle(
                        .secondary
                    )
                }
                .tag(container.id)
            }
            failed
        }
    }

    @ViewBuilder
    private var failed: some View {
        if let failure {
            Label(failure, systemImage: "exclamationmark.octagon")
                .foregroundStyle(.red)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private var chooseStep: some View {
        if let plan {
            Text(
                plan.parent.map { "Beneath \($0.description), which the library holds." }
                    ?? "At the top of the library."
            )
            .foregroundStyle(.secondary)
            List {
                ForEach(plan.ancestors, id: \.id) { ancestor in
                    Label("\(ancestor.displayTitle), made above it", systemImage: "arrow.up")
                }
                ImportTreeNode(plan: plan, container: plan.picked, chosen: $chosen, depth: 0, included: true)
            }
        }
    }

    @ViewBuilder
    private var checkStep: some View {
        if let plan {
            let documents = plan.documents(choosing: chosen).count
            Text(
                "\(documents) container\(documents == 1 ? "" : "s") from smddb, with no presentations, "
                    + (plan.parent.map { "beneath \($0)." } ?? "at the top of the library.")
            )
            .foregroundStyle(.secondary)
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                switch outcome {
                case .wouldMake(let result)?:
                    Label("The silo would write", systemImage: "checkmark.circle").foregroundStyle(.green)
                    writes(result)
                    FindingsList(findings: result.findings)
                case .made(let result)?:
                    Label("Imported", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    writes(result)
                case .refused(let result, let parentDraft)?:
                    Label("The silo refuses it", systemImage: "exclamationmark.octagon").foregroundStyle(.red)
                    FindingsList(findings: result.findings)
                    if let parentDraft {
                        Text(
                            "\(parentDraft.title) in this library does not yet name what is being imported beneath it. Bring its fields from smddb, store that edit, and import again."
                        )
                        .font(.caption)
                        Button("Bring \(parentDraft.title)'s Fields from smddb…") {
                            model.open(parentDraft, for: importing.silo)
                            dismiss()
                        }
                    }
                case nil:
                    if failure == nil {
                        Label("Checking with the silo…", systemImage: "clock").foregroundStyle(.secondary)
                    } else {
                        failed
                        Text("What was made before it failed is in the library; checking again shows what is left.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Check Again") { Task { await run(dryRun: true) } }
                            .disabled(working)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: chosen) {
            outcome = nil
            await run(dryRun: true)
        }
    }

    private func writes(_ result: SiloClient.ContainerCreateResult) -> some View {
        ForEach(result.writes, id: \.path) { write in
            Text("\(write.creates ? "write " : "update") \(write.path)")
                .font(.caption.monospaced())
                .textSelection(.enabled)
        }
    }

    // MARK: Actions

    private func back() {
        switch step {
        case .find: break
        case .choose:
            step = .find
            plan = nil
        case .check:
            step = .choose
            outcome = nil
            failure = nil
        }
    }

    /// Works out the import of the container picked; one the library holds closes the sheet and opens
    /// as an edit from smddb's record.
    private func planPicked() async {
        guard let picked else { return }
        working = true
        defer { working = false }
        failure = nil
        let planned: AdminConsole.ImportPlan
        do {
            guard let answered = try await model.planImport(picked, into: importing.library, on: importing.silo)
            else { return }
            planned = answered
        } catch {
            failure = model.describe(error)
            return
        }
        plan = planned
        chosen = Set(planned.descendants.map(\.id))
        step = .choose
    }

    private func run(dryRun: Bool) async {
        guard let plan else { return }
        working = true
        defer { working = false }
        failure = nil
        do {
            outcome = try await model.runImport(plan, choosing: chosen, dryRun: dryRun, on: importing.silo)
        } catch {
            outcome = nil
            failure = model.describe(error)
        }
    }

    private var isWouldMake: Bool {
        if case .wouldMake? = outcome { return true }
        return false
    }

    private var isMade: Bool {
        if case .made? = outcome { return true }
        return false
    }
}

/// One container of an import's tree, and the containers beneath it once disclosed. The picked
/// container is always made; each one below has a box of its own, and one with children a second,
/// three-state box for every container beneath it — all, none, or some — with how many of them are
/// chosen. A container not made makes nothing beneath it, so its children are shown and not chosen.
/// The containers the library holds already are shown in their place, and cannot be chosen.
private struct ImportTreeNode: View {
    let plan: AdminConsole.ImportPlan
    let container: Container
    @Binding var chosen: Set<ContainerID>
    let depth: Int
    /// Whether every container above this one is made, so that choosing this one means anything.
    let included: Bool
    @State private var expanded: Bool?

    var body: some View {
        let children = plan.children(of: container.id)
        let held = plan.heldChildren(of: container.id)
        if children.isEmpty && held.isEmpty {
            row(children: children)
        } else {
            DisclosureGroup(
                isExpanded: Binding(get: { expanded ?? (depth == 0) }, set: { expanded = $0 })
            ) {
                ForEach(children, id: \.id) { child in
                    ImportTreeNode(
                        plan: plan,
                        container: child,
                        chosen: $chosen,
                        depth: depth + 1,
                        included: makes
                    )
                }
                ForEach(held, id: \.id) { child in
                    Label("\(child.displayTitle), which the library holds", systemImage: "checkmark")
                        .foregroundStyle(.secondary)
                }
            } label: {
                row(children: children)
            }
        }
    }

    /// Whether this container is made: the picked one always, and one below when it and all above
    /// it are chosen.
    private var makes: Bool { depth == 0 || (included && chosen.contains(container.id)) }

    private func row(children: [Container]) -> some View {
        HStack {
            if depth == 0 {
                Label(container.displayTitle, systemImage: "shippingbox").bold()
            } else {
                Toggle(
                    container.displayTitle,
                    isOn: Binding(
                        get: { chosen.contains(container.id) },
                        set: { if $0 { chosen.insert(container.id) } else { chosen.remove(container.id) } }
                    )
                )
                .toggleStyle(.checkbox)
                .disabled(!included)
            }
            Spacer()
            if !children.isEmpty {
                let below = plan.subtree(of: container.id)
                Toggle(
                    sources: below.map { id in
                        Binding(
                            get: { chosen.contains(id) },
                            set: { if $0 { chosen.insert(id) } else { chosen.remove(id) } }
                        )
                    },
                    isOn: \.self
                ) {
                    Text("\(below.filter(chosen.contains).count) of \(below.count) below")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .toggleStyle(.checkbox)
                .disabled(!makes)
                .help("Choose every container beneath \(container.displayTitle), or none")
            }
        }
    }
}

/// Naming a new container: its type and title, and, beneath a parent, which of the parent's sequences
/// it joins and where. Its id comes from smddb's client; it then opens in the editor as a draft.
struct NewContainerSheet: View {
    let request: ConsoleModel.NewContainer
    let model: ConsoleModel
    @Environment(\.dismiss) private var dismiss
    @State private var type: ContainerType = .movie
    @State private var title = ""
    @State private var sequence = ""
    @State private var position = ""
    @State private var failure: String?

    var body: some View {
        Form {
            Text(
                request.parentTitle.map { "A new container beneath \($0), in \(request.library)" }
                    ?? "A new container at the top of \(request.library)"
            )
            .font(.title3.bold())
            Picker("Type", selection: $type) {
                ForEach(ContainerType.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            TextField("Title", text: $title)
            if request.parent != nil {
                Picker("Sequence", selection: $sequence) {
                    ForEach(request.sequences, id: \.self) { Text($0).tag($0) }
                    if request.sequences.isEmpty { Text("A new sequence").tag("") }
                }
                TextField("Position, from 0; empty for the end", text: $position)
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.octagon")
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Create Draft") {
                    let creating = ContainerDraft.Creating(
                        parent: request.parent,
                        sequence: sequence.isEmpty ? nil : sequence,
                        position: Int(position)
                    )
                    Task {
                        failure = nil
                        do {
                            try await model.makeNewContainer(
                                type,
                                titled: title,
                                at: creating,
                                in: request.library,
                                on: request.silo
                            )
                        } catch {
                            failure = model.describe(error)
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(Title(title) == nil)
            }
        }
        .padding()
        .frame(minWidth: 420)
        .onAppear {
            sequence = request.sequences.first ?? ""
            if request.parent != nil { type = .season }
        }
    }
}

/// Proposing a library's container to smddb: the tree it leads to on one side, each container
/// standing against smddb's record, and the difference of the one selected on the other; those
/// neither has; and, once offered, the files written in the clone for the operator to commit there.
/// The tree and the difference each scroll, so a long one does not push the sheet past the screen.
struct ProposeSheet: View {
    let proposal: ConsoleModel.Proposing
    let model: ConsoleModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let plan = proposal.plan
        let written = plan.written(choosing: proposal.chosen)
        VStack(alignment: .leading, spacing: 10) {
            Text("Propose \(plan.root.container.displayTitle) to smddb").font(.title3.bold())
            HStack(alignment: .top, spacing: 12) {
                List(selection: selection) {
                    ProposedTreeNode(
                        plan: plan,
                        node: plan.root,
                        written: written,
                        chosen: chosen,
                        depth: 0
                    )
                }
                .frame(width: 320)
                if let node = plan.node(proposal.selected) {
                    detail(node, written: written.contains(node.id))
                }
            }
            .frame(minHeight: 280, idealHeight: 460)
            outcome
            HStack {
                Text(
                    written.isEmpty
                        ? "Nothing to write: every container chosen is as smddb has it."
                        : "Writes \(written.count) container\(written.count == 1 ? "" : "s") to the clone."
                )
                .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if proposal.written == nil {
                    Button("Cancel", role: .cancel) { dismiss() }
                    Button("Propose") { Task { await model.propose() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(written.isEmpty)
                } else {
                    Button("Done") { dismiss() }.buttonStyle(.borderedProminent)
                }
            }
        }
        .padding()
        .frame(minWidth: 820, idealWidth: 960, minHeight: 460)
    }

    private var selection: Binding<ContainerID?> {
        Binding(
            get: { proposal.selected },
            set: { if let id = $0 { model.proposing?.selected = id } }
        )
    }

    private var chosen: Binding<Set<ContainerID>> {
        Binding(
            get: { model.proposing?.chosen ?? [] },
            set: { model.proposing?.chosen = $0 }
        )
    }

    /// The selected container's difference from smddb's record, and what of it is left out.
    private func detail(_ node: AdminConsole.ExportPlan.Node, written: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(caption(node, written: written))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            DifferenceView(lines: node.difference)
            if !node.leftOut.isEmpty {
                GroupBox("Left out, as a provider's work rather than smddb's") {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(node.leftOut, id: \.self) { attribution in
                            Text("\(attribution.subject.rawValue), attributed to \(attribution.provider.title)")
                                .font(.caption)
                        }
                        Text("Each takes smddb's own value instead, or none.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func caption(_ node: AdminConsole.ExportPlan.Node, written: Bool) -> String {
        let title = node.container.displayTitle
        switch node.standing {
        case .absent:
            let namer = node.namedBy.flatMap { proposal.plan.node($0)?.container.displayTitle }
            return written
                ? "smddb has no record of \(title): every line is new. It goes with what names it, as smddb refuses a container naming one it lacks."
                : "smddb has no record of \(title): every line is new. It is proposed only with \(namer ?? "the container naming it")."
        case .differs:
            return
                "How \(proposal.plan.library)'s sidecar of \(title) differs from smddb's record. Only its own fields are offered; its presentations, children's paths and rules stay the library's."
        case .matches:
            return "smddb has \(title) as the library does: nothing to propose."
        }
    }

    @ViewBuilder
    private var outcome: some View {
        if !proposal.plan.unavailable.isEmpty {
            Label(
                "It names \(proposal.plan.unavailable.map(\.value).joined(separator: ", ")), which neither smddb nor this library has, so smddb would refuse it.",
                systemImage: "exclamationmark.triangle"
            )
            .foregroundStyle(.orange).font(.caption)
        }
        if let refusal = proposal.refusal {
            Label(refusal, systemImage: "exclamationmark.octagon").foregroundStyle(.red).font(.caption)
                .textSelection(.enabled)
        }
        if let written = proposal.written {
            Label("Written in the clone; commit them there:", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green).font(.caption)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(written, id: \.self) { Text($0.path).font(.caption.monospaced()).textSelection(.enabled) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 120)
        }
    }
}

/// One container of a proposal's tree, and those beneath it once disclosed: the first level open,
/// deeper ones closed, as the import's tree opens. Its box says whether it is written: the
/// operator's to tick where it differs from smddb's record; ticked for them where smddb lacks it and
/// what names it is written; and empty where smddb has it as the library does.
private struct ProposedTreeNode: View {
    let plan: AdminConsole.ExportPlan
    let node: AdminConsole.ExportPlan.Node
    let written: Set<ContainerID>
    @Binding var chosen: Set<ContainerID>
    let depth: Int
    @State private var expanded: Bool?

    var body: some View {
        let children = plan.children(of: node.id)
        if children.isEmpty {
            row
        } else {
            DisclosureGroup(isExpanded: Binding(get: { expanded ?? (depth == 0) }, set: { expanded = $0 })) {
                ForEach(children) { child in
                    ProposedTreeNode(plan: plan, node: child, written: written, chosen: $chosen, depth: depth + 1)
                }
            } label: {
                row
            }
        }
    }

    private var row: some View {
        HStack(spacing: 6) {
            box
            Text(node.container.displayTitle).lineLimit(1)
            Spacer()
            status
        }
        .tag(node.id)
    }

    @ViewBuilder
    private var box: some View {
        switch node.standing {
        case .differs:
            Toggle(
                "Propose",
                isOn: Binding(
                    get: { chosen.contains(node.id) },
                    set: { if $0 { chosen.insert(node.id) } else { chosen.remove(node.id) } }
                )
            )
            .labelsHidden()
            .help("Propose \(node.container.displayTitle)'s difference from smddb's record")
        case .absent:
            Toggle("Propose", isOn: .constant(written.contains(node.id)))
                .labelsHidden()
                .disabled(true)
                .help("smddb lacks it, so it goes with whatever names it, and with nothing else")
        case .matches:
            Toggle("Propose", isOn: .constant(false))
                .labelsHidden()
                .disabled(true)
                .help("smddb has it as the library does")
        }
    }

    @ViewBuilder
    private var status: some View {
        switch node.standing {
        case .absent:
            Text("New").font(.caption).foregroundStyle(written.contains(node.id) ? .green : .secondary)
        case .differs:
            Text("Differs").font(.caption).foregroundStyle(.orange)
        case .matches:
            Image(systemName: "checkmark.seal").font(.caption).foregroundStyle(.secondary)
                .help("As smddb has it")
        }
    }
}
#endif
