// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

#if canImport(SwiftUI)
import SiloAdminKit
import SmdKit
import SwiftUI

/// A container's own fields as a form: its title, year, type, type label, outline, premiere date,
/// whether it is listed, and its external references; its cast and crew; and its alternatives,
/// features, sequences, items and extras, each added, edited, removed and reordered. Every change
/// hands back the whole container, which the draft writes as its document; what the change does to
/// the library's facts is the silo's dry run to say, not the form's.
///
/// Against a base, each field the draft has changed is marked: a single value with what it was,
/// and a section of a list with its header.
struct ContainerForm: View {
    let container: Container
    /// The container the draft was made from; nil for a new one, which has nothing to mark against.
    var base: Container?
    let onChange: (Container) -> Void

    var body: some View {
        Form {
            Section("Container") {
                TextField(
                    "Title",
                    text: bind(
                        { $0.title.rawValue },
                        { container, text in
                            if let title = Title(text) { container.title = title }
                        }
                    )
                )
                .changed(was(.title))
                Picker("Type", selection: bind({ $0.type }, { $0.type = $1 })) {
                    ForEach(ContainerType.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .changed(was(.type))
                TextField("Type label", text: bind({ $0.typeLabel ?? "" }, { $0.typeLabel = $1.isEmpty ? nil : $1 }))
                    .changed(was(.typeLabel))
                TextField(
                    "Year",
                    text: bind(
                        { $0.year.map(String.init) ?? "" },
                        { container, text in
                            let trimmed = text.trimmingCharacters(in: .whitespaces)
                            if trimmed.isEmpty {
                                container.year = nil
                            } else if let year = Int(trimmed) {
                                container.year = year
                            }
                        }
                    )
                )
                .changed(was(.year))
                Toggle("Year in title", isOn: bind({ $0.yearInTitle }, { $0.yearInTitle = $1 }))
                    .changed(was(.yearInTitle))
                TextField(
                    "Outline",
                    text: bind({ $0.outline ?? "" }, { $0.outline = $1.isEmpty ? nil : $1 }),
                    axis: .vertical
                )
                .lineLimit(2...6)
                .changed(was(.outline))
                PremieredField(premiered: container.premiered) { date in change { $0.premiered = date } }
                    .changed(was(.premiered))
                Toggle("Listed", isOn: bind({ $0.listed }, { $0.listed = $1 }))
                    .changed(was(.listed))
            }

            Section {
                ReferencesEditor(references: container.externalRefs, base: base?.externalRefs) { references in
                    change { $0.externalRefs = references }
                }
            } header: {
                Text("External references")
            }

            Section {
                ParticipantsEditor(participants: container.cast, base: base?.cast, newRole: nil) { cast in
                    change { $0.cast = cast }
                }
            } header: {
                Text("Cast")
            }

            Section {
                ParticipantsEditor(participants: container.crew, base: base?.crew, newRole: "Director") { crew in
                    change { $0.crew = crew }
                }
            } header: {
                Text("Crew")
            }

            Section {
                ForEach(Array(container.alternatives.enumerated()), id: \.offset) { index, alternative in
                    HStack {
                        RowIcon(systemName: "rectangle.stack")
                        RowField(
                            name: "Id",
                            text: bind({ $0.alternatives[index].id }, { $0.alternatives[index].id = $1 })
                        )
                        .frame(width: RowField.firstColumn)
                        RowPicker(
                            name: "Plays",
                            selection: bind(
                                { $0.alternatives[index].sequence },
                                { $0.alternatives[index].sequence = $1 }
                            )
                        ) {
                            ForEach(sequenceIDs(including: alternative.sequence), id: \.self) { Text($0).tag($0) }
                        }
                        .frame(width: RowField.secondColumn)
                        RowField(
                            name: "Title",
                            text: bind(
                                { $0.alternatives[index].title ?? "" },
                                { $0.alternatives[index].title = $1.isEmpty ? nil : $1 }
                            )
                        )
                        RowControls(index: index, count: container.alternatives.count) { from, to in
                            change { $0.alternatives.swapAt(from, to) }
                        } remove: {
                            change { $0.alternatives.remove(at: index) }
                        }
                    }
                }
                Picker(
                    "Default",
                    selection: bind({ $0.defaultAlternative ?? "" }, { $0.defaultAlternative = $1.isEmpty ? nil : $1 })
                ) {
                    Text("None").tag("")
                    ForEach(container.alternatives, id: \.id) { Text($0.title ?? $0.id).tag($0.id) }
                }
                .changed(was(.defaultAlternative))
                Button("Add Alternative", systemImage: "plus") {
                    change { container in
                        container.alternatives.append(
                            Alternative(
                                id: Self.fresh("alternative", taken: container.alternatives.map(\.id)),
                                sequence: container.sequences.first?.id ?? ""
                            )
                        )
                    }
                }
            } header: {
                header("Alternatives", .alternatives)
            }

            Section {
                ForEach(Array(container.features.enumerated()), id: \.offset) { index, _ in
                    HStack {
                        RowIcon(systemName: "text.bubble")
                        RowField(name: "Id", text: bind({ $0.features[index].id }, { $0.features[index].id = $1 }))
                            .frame(width: RowField.firstColumn)
                        RowField(
                            name: "Type",
                            text: bind(
                                { $0.features[index].type.rawValue },
                                { $0.features[index].type = FeatureType(rawValue: $1) }
                            )
                        )
                        .frame(width: RowField.secondColumn)
                        RowField(
                            name: "Title",
                            text: bind(
                                { $0.features[index].title ?? "" },
                                { $0.features[index].title = $1.isEmpty ? nil : $1 }
                            )
                        )
                        RowControls(index: index, count: container.features.count) { from, to in
                            change { $0.features.swapAt(from, to) }
                        } remove: {
                            change { $0.features.remove(at: index) }
                        }
                    }
                }
                Button("Add Feature", systemImage: "plus") {
                    change { container in
                        container.features.append(
                            Feature(id: Self.fresh("feature", taken: container.features.map(\.id)), type: .commentary)
                        )
                    }
                }
            } header: {
                header("Features", .features)
            }

            ForEach(Array(container.sequences.enumerated()), id: \.offset) { index, sequence in
                Section {
                    HStack {
                        RowIcon(systemName: "list.number")
                        RowField(
                            name: "Sequence id",
                            text: bind(
                                { $0.sequences[index].id ?? "" },
                                { $0.sequences[index].id = $1.isEmpty ? nil : $1 }
                            )
                        )
                        .frame(width: RowField.firstColumn)
                        RowPicker(
                            name: "Exploded",
                            selection: bind({ $0.sequences[index].exploded }, { $0.sequences[index].exploded = $1 })
                        ) {
                            ForEach(Exploded.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .frame(width: RowField.secondColumn)
                        Spacer()
                    }
                    EntriesEditor(entries: sequence.items, newType: .episode, taken: takenItemIDs) { items in
                        change { $0.sequences[index].items = items }
                    }
                } header: {
                    // The sequence's own moving and removing are its header's, apart from its items'.
                    HStack {
                        Text(sequence.id.map { "Sequence \($0)" } ?? "Sequence")
                        if let base, base.sequences.indices.contains(index) ? base.sequences[index] != sequence : true {
                            ChangedMark()
                        }
                        Spacer()
                        RowControls(index: index, count: container.sequences.count) { from, to in
                            change { $0.sequences.swapAt(from, to) }
                        } remove: {
                            change { $0.sequences.remove(at: index) }
                        }
                        .help("Move or remove the sequence")
                    }
                }
            }
            Section {
                Button("Add Sequence", systemImage: "plus") {
                    change { container in
                        container.sequences.append(
                            Sequence(id: Self.fresh("sequence", taken: container.sequences.compactMap(\.id)))
                        )
                    }
                }
            }

            Section {
                EntriesEditor(entries: container.extras, newType: .featurette, taken: takenItemIDs) { extras in
                    change { $0.extras = extras }
                }
            } header: {
                header("Extras", .extras)
            }
        }
        .formStyle(.grouped)
    }
}

extension ContainerForm {
    /// What a single-valued field was in the base, when the draft has changed it.
    private func was(_ field: ContainerField) -> String? {
        guard let base, !field.isSame(in: base, as: container) else { return nil }
        return field.value(in: base)
    }

    /// A section's header, marked when the draft has changed its list from the base's.
    private func header(_ title: String, _ field: ContainerField) -> some View {
        HStack {
            Text(title)
            if let base, !field.isSame(in: base, as: container) { ChangedMark() }
        }
    }

    private var takenItemIDs: [String] {
        (container.sequences.flatMap(\.items) + container.extras).compactMap { $0.id?.value }
    }

    private func sequenceIDs(including current: String) -> [String] {
        let ids = container.sequences.compactMap(\.id)
        return ids.contains(current) ? ids : ids + [current]
    }

    private func change(_ edit: (inout Container) -> Void) {
        var changed = container
        edit(&changed)
        onChange(changed)
    }

    private func bind<Value>(
        _ get: @escaping (Container) -> Value,
        _ set: @escaping (inout Container, Value) -> Void
    ) -> Binding<Value> {
        Binding(get: { get(container) }, set: { value in change { set(&$0, value) } })
    }

    /// An id not yet taken: the stem, then the stem with the first number that is free.
    static func fresh(_ stem: String, taken: [String]) -> String {
        guard taken.contains(stem) else { return stem }
        var number = 2
        while taken.contains("\(stem)\(number)") { number += 1 }
        return "\(stem)\(number)"
    }
}

/// A sequence's items, or the extras: each leaf's id, type and title, each child's id and title
/// beside the container it names, and each one moved, removed or added to.
private struct EntriesEditor: View {
    let entries: [Entry]
    let newType: EntryType
    let taken: [String]
    let onChange: ([Entry]) -> Void

    var body: some View {
        ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
            HStack {
                switch entry {
                case .leaf(let leaf):
                    RowIcon(systemName: "play.rectangle")
                    RowField(
                        name: "Id",
                        text: Binding(
                            get: { leaf.id.value },
                            set: { text in
                                guard let id = ItemID(text) else { return }
                                update(index) {
                                    if case .leaf(var leaf) = $0 {
                                        leaf.id = id
                                        $0 = .leaf(leaf)
                                    }
                                }
                            }
                        )
                    )
                    .frame(width: RowField.firstColumn)
                    RowField(
                        name: "Type",
                        text: Binding(
                            get: { leaf.type.rawValue },
                            set: { text in
                                guard let type = EntryType(rawValue: text) else { return }
                                update(index) {
                                    if case .leaf(var leaf) = $0 {
                                        leaf.type = type
                                        $0 = .leaf(leaf)
                                    }
                                }
                            }
                        )
                    )
                    .frame(width: RowField.secondColumn)
                    RowField(
                        name: "Title",
                        text: Binding(
                            get: { leaf.title ?? "" },
                            set: { text in
                                update(index) {
                                    if case .leaf(var leaf) = $0 {
                                        leaf.title = text.isEmpty ? nil : text
                                        $0 = .leaf(leaf)
                                    }
                                }
                            }
                        )
                    )
                case .child(let child):
                    RowIcon(systemName: "folder")
                    RowField(
                        name: "Id",
                        text: Binding(
                            get: { child.id.value },
                            set: { text in
                                guard let id = ItemID(text) else { return }
                                update(index) {
                                    if case .child(var child) = $0 {
                                        child.id = id
                                        $0 = .child(child)
                                    }
                                }
                            }
                        )
                    )
                    .frame(width: RowField.firstColumn)
                    Text(child.container.value)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .help("The container this item is")
                        .frame(width: RowField.secondColumn, alignment: .leading)
                    RowField(
                        name: "Title",
                        text: Binding(
                            get: { child.title ?? "" },
                            set: { text in
                                update(index) {
                                    if case .child(var child) = $0 {
                                        child.title = text.isEmpty ? nil : text
                                        $0 = .child(child)
                                    }
                                }
                            }
                        )
                    )
                case .ref(let ref):
                    // An item another container declares, named here by its id and where it is.
                    RowIcon(systemName: "arrow.turn.down.right")
                    Text(ref.item.value)
                        .padding(.leading, 8)
                        .frame(width: RowField.firstColumn, alignment: .leading)
                    Text(ref.container?.value ?? "this container")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .help("The container that declares the item")
                        .frame(width: RowField.secondColumn, alignment: .leading)
                    Text("Declared there").foregroundStyle(.secondary)
                    Spacer()
                }
                RowControls(index: index, count: entries.count) { from, to in
                    var moved = entries
                    moved.swapAt(from, to)
                    onChange(moved)
                } remove: {
                    var removed = entries
                    removed.remove(at: index)
                    onChange(removed)
                }
            }
        }
        Button("Add Item", systemImage: "plus") {
            let id = ContainerForm.fresh(newType == .featurette ? "extra" : "item", taken: taken)
            onChange(entries + [.leaf(Entry.Leaf(id: ItemID(id)!, type: newType))])
        }
    }

    private func update(_ index: Int, _ edit: (inout Entry) -> Void) {
        var changed = entries
        edit(&changed[index])
        onChange(changed)
    }
}

/// A container's external references, or a person's: each a provider and a value. Against a base,
/// each is marked added or changed, a changed one with what it was and a way back to it, and each
/// the base had and the draft does not is shown greyed in its place, to be restored.
private struct ReferencesEditor: View {
    let references: [ExternalRef]
    var base: [ExternalRef]?
    let onChange: ([ExternalRef]) -> Void

    var body: some View {
        let rows =
            base.map {
                ListChange.rows(
                    from: $0,
                    to: references,
                    sameItem: { $0.provider == $1.provider },
                    resembles: { $0.value == $1.value }
                )
            }
            ?? ListChange.unmarked(references)
        // An entry kept, added or changed is one view whatever its mark, so typing in a kept one
        // keeps its focus as it becomes changed.
        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
            if let index = row.index {
                editable(index).marked(mark(row))
            } else if case .removed(let reference, let position) = row {
                RemovedRow(icon: "link", description: Self.describe(reference)) {
                    var restored = references
                    restored.insert(reference, at: position)
                    onChange(restored)
                }
            }
        }
        Button("Add Reference", systemImage: "plus") {
            onChange(references + [ExternalRef(provider: .tmdb, value: "")])
        }
    }

    static func describe(_ reference: ExternalRef) -> String { "\(reference.provider.rawValue) \(reference.value)" }

    private func mark(_ row: ListChange<ExternalRef>) -> EntryMark? {
        switch row {
        case .added: .added
        case .changed(let index, let was): .changed(was: Self.describe(was)) { replace(index, with: was) }
        case .kept, .removed: nil
        }
    }

    private func editable(_ index: Int) -> some View {
        HStack {
            RowIcon(systemName: "link")
            RowField(
                name: "Provider",
                text: Binding(
                    get: { references[index].provider.rawValue },
                    set: { text in
                        var changed = references
                        changed[index].provider = Provider(rawValue: text)
                        onChange(changed)
                    }
                )
            )
            .frame(width: RowField.firstColumn)
            RowField(
                name: "Value",
                text: Binding(
                    get: { references[index].value },
                    set: { text in
                        var changed = references
                        changed[index].value = text
                        onChange(changed)
                    }
                )
            )
            RowControls(index: index, count: references.count) { from, to in
                var moved = references
                moved.swapAt(from, to)
                onChange(moved)
            } remove: {
                var removed = references
                removed.remove(at: index)
                onChange(removed)
            }
        }
    }

    private func replace(_ index: Int, with reference: ExternalRef) {
        var reverted = references
        reverted[index] = reference
        onChange(reverted)
    }
}

/// A container's cast or crew: each person's name and roles, and the ids providers give them.
/// Against a base, each person is marked as the references are, added or changed with what they
/// were and a way back, and each the base had and the draft does not is shown greyed, to be restored.
private struct ParticipantsEditor: View {
    let participants: [Participant]
    var base: [Participant]?
    /// The role a person added is given to begin with: none for the cast, whose roles are characters.
    let newRole: String?
    let onChange: ([Participant]) -> Void

    var body: some View {
        let rows =
            base.map {
                ListChange.rows(
                    from: $0,
                    to: participants,
                    sameItem: { $0.name == $1.name },
                    resembles: { ListChange<Participant>.resembling($0.name, $1.name) }
                )
            }
            ?? ListChange.unmarked(participants)
        // An entry kept, added or changed is one view whatever its mark, as the references are.
        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
            if let index = row.index {
                editable(index, base: baseReferences(row)).marked(mark(row))
            } else if case .removed(let participant, let position) = row {
                RemovedRow(icon: "person", description: Self.describe(participant)) {
                    var restored = participants
                    restored.insert(participant, at: position)
                    onChange(restored)
                }
            }
        }
        Button("Add Person", systemImage: "plus") {
            onChange(participants + [Participant(name: "", roles: newRole.map { [$0] } ?? [])])
        }
    }

    static func describe(_ participant: Participant) -> String {
        ([participant.name] + participant.roles).joined(separator: ", ")
    }

    /// A person changed only in their references is not marked themselves: their name and roles read
    /// as they were, and the references beneath say what changed.
    private func mark(_ row: ListChange<Participant>) -> EntryMark? {
        switch row {
        case .added: .added
        case .changed(let index, let was) where Self.describe(was) != Self.describe(participants[index]):
            .changed(was: Self.describe(was)) { replace(index, with: was) }
        case .changed, .kept, .removed: nil
        }
    }

    /// What the base had for a person's references: theirs as kept, what they were as changed, and
    /// nothing for a person added.
    private func baseReferences(_ row: ListChange<Participant>) -> [ExternalRef]? {
        switch row {
        case .kept(let index): participants[index].externalRefs
        case .changed(_, let was): was.externalRefs
        case .added, .removed: nil
        }
    }

    /// A person's row, with their references read against `base`, what the base had for them.
    ///
    /// The person's own moving and removing stand in a column of their own beside the whole entry,
    /// stacked and centred on it, so that they read as the person's and not as one reference row's;
    /// the name row leaves the references' controls' width free, so that it ends where their values
    /// do. Each role is a row of its own beneath the name, moved and removed as a reference is.
    private func editable(_ index: Int, base: [ExternalRef]?) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    RowIcon(systemName: "person")
                    RowField(name: "Name", text: bind(index, { $0.name }, { $0.name = $1 }))
                    Color.clear.frame(width: RowControls.width, height: 1)
                }
                roles(index)
                ReferencesEditor(references: participants[index].externalRefs, base: base) { references in
                    var changed = participants
                    changed[index].externalRefs = references
                    onChange(changed)
                }
            }
            Divider()
            RowControls(index: index, count: participants.count, axis: .vertical) { from, to in
                var moved = participants
                moved.swapAt(from, to)
                onChange(moved)
            } remove: {
                var removed = participants
                removed.remove(at: index)
                onChange(removed)
            }
            .help("Move or remove \(Self.describe(participants[index]))")
        }
    }

    /// A person's roles, one row each in the order credited, and a way to add another.
    @ViewBuilder private func roles(_ index: Int) -> some View {
        let roles = participants[index].roles
        ForEach(Array(roles.indices), id: \.self) { role in
            HStack {
                RowIcon(systemName: "tag")
                RowField(
                    name: "Role",
                    text: bind(
                        index,
                        { $0.roles.indices.contains(role) ? $0.roles[role] : "" },
                        { $0.roles[role] = $1 }
                    )
                )
                RowControls(index: role, count: roles.count) { from, destination in
                    var moved = participants
                    moved[index].roles.swapAt(from, destination)
                    onChange(moved)
                } remove: {
                    var removed = participants
                    removed[index].roles.remove(at: role)
                    onChange(removed)
                }
            }
        }
        Button("Add Role", systemImage: "plus") {
            var added = participants
            added[index].roles.append("")
            onChange(added)
        }
    }

    private func replace(_ index: Int, with participant: Participant) {
        var reverted = participants
        reverted[index] = participant
        onChange(reverted)
    }

    private func bind(
        _ index: Int,
        _ get: @escaping (Participant) -> String,
        _ set: @escaping (inout Participant, String) -> Void
    ) -> Binding<String> {
        Binding(
            get: { get(participants[index]) },
            set: { value in
                var changed = participants
                set(&changed[index], value)
                onChange(changed)
            }
        )
    }
}

/// How an entry of a list stands against the base's, above its row: added, or changed from what
/// it was, with a way back to that.
private enum EntryMark {
    case added
    case changed(was: String, revert: () -> Void)
}

/// A field of a list's row, named by its placeholder rather than a label: the grouped form would
/// put a label on the row's left and the value at its right, for every field of the row. The first
/// field of each kind of row has one width, so that a person's name and their references'
/// providers stand in one column, and their role and the references' values in the next.
private struct RowField: View {
    static let firstColumn: CGFloat = 200
    /// The second column's width, for a row whose second field is short: a type, a sequence played.
    static let secondColumn: CGFloat = 160

    let name: String
    let text: Binding<String>

    var body: some View {
        TextField(name, text: text, prompt: Text(name))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
    }
}

/// A choice in a list's row, named before it as a field is by its placeholder, since the grouped
/// form would put its label at the row's left.
private struct RowPicker<Selection: Hashable, Content: View>: View {
    let name: String
    let selection: Binding<Selection>
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 4) {
            Text(name).foregroundStyle(.secondary)
            Picker(name, selection: selection, content: content).labelsHidden().fixedSize()
            Spacer(minLength: 0)
        }
    }
}

/// What a list's row is, before its fields: one width for every kind, so their fields align.
private struct RowIcon: View {
    static let width: CGFloat = 16

    let systemName: String

    var body: some View {
        Image(systemName: systemName)
            .foregroundStyle(.secondary)
            .frame(width: Self.width)
    }
}

/// An entry the base had and the draft does not, greyed in the place it stood, and put back there.
private struct RemovedRow: View {
    let icon: String
    let description: String
    let restore: () -> Void

    var body: some View {
        HStack {
            RowIcon(systemName: icon)
            Text(description).strikethrough().foregroundStyle(.secondary)
            Text("Removed").font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button("Restore", systemImage: "arrow.uturn.backward", action: restore)
                .buttonStyle(.borderless)
        }
    }
}

/// A premiere date as the operator types it, YYYY-MM-DD. The container takes it once it reads as a
/// date, or none once it is empty; while it is neither, the text is kept here and said not to read.
private struct PremieredField: View {
    let premiered: CalendarDate?
    let onChange: (CalendarDate?) -> Void
    @State private var text = ""

    var body: some View {
        TextField("Premiered", text: $text, prompt: Text("YYYY-MM-DD"))
            .foregroundStyle(reads ? Color.primary : Color.red)
            .help(reads ? "" : "Not a date: write it as YYYY-MM-DD")
            .onAppear { text = premiered?.description ?? "" }
            .onChange(of: premiered) { _, date in
                if CalendarDate(text.trimmingCharacters(in: .whitespaces)) != date {
                    text = date?.description ?? ""
                }
            }
            .onChange(of: text) { _, typed in
                let trimmed = typed.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    if premiered != nil { onChange(nil) }
                } else if let date = CalendarDate(trimmed), date != premiered {
                    onChange(date)
                }
            }
    }

    private var reads: Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty || CalendarDate(trimmed) != nil
    }
}

/// The mark on a section the draft has changed from its base.
private struct ChangedMark: View {
    var body: some View {
        Label("Changed", systemImage: "pencil.circle.fill")
            .labelStyle(.titleAndIcon)
            .font(.caption)
            .foregroundStyle(.orange)
            .textCase(nil)
    }
}

extension View {
    /// The row, with how it stands against the base's entry above it. The row keeps its place in the
    /// view as the mark changes, so a field being typed in keeps its focus.
    fileprivate func marked(_ mark: EntryMark?) -> some View {
        VStack(alignment: .leading, spacing: mark.map { _ in 8 } ?? 0) {
            // Above the row's fields, past its icon, and apart from the row before, so that it reads
            // as this row's and not that one's.
            Group {
                switch mark {
                case nil:
                    EmptyView()
                case .added?:
                    Text("Added")
                        .font(.caption2.bold())
                        .foregroundStyle(.green)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.green.opacity(0.18), in: .capsule)
                case .changed(let was, let revert)?:
                    HStack(spacing: 6) {
                        Text("Was: \(was)").font(.caption).foregroundStyle(.orange).lineLimit(1)
                        Button("Revert", systemImage: "arrow.uturn.backward", action: revert)
                            .font(.caption).buttonStyle(.borderless)
                    }
                }
            }
            .padding(.leading, RowIcon.width + 8)
            .padding(.top, mark.map { _ in 6 } ?? 0)
            self
        }
    }

    /// The control, with what its field was in the base beneath it when the draft has changed it. The
    /// control keeps its place in the view either way, so a field being typed in keeps its focus as
    /// the mark comes and goes.
    fileprivate func changed(_ was: String?) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            self
            if let was {
                Text("Was: \(was)")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                    .truncationMode(.tail)
            }
        }
    }
}

/// Moving a row up or down among its siblings, and removing it.
///
/// In a row they take one width, so that fields ending at them end together; stacked, they stand
/// beside an entry of several rows as that entry's.
private struct RowControls: View {
    static let width: CGFloat = 72

    let index: Int
    let count: Int
    var axis: Axis = .horizontal
    let move: (Int, Int) -> Void
    let remove: () -> Void

    var body: some View {
        let layout = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 2)) : AnyLayout(VStackLayout(spacing: 6))
        layout {
            Button("Move Up", systemImage: "chevron.up") { move(index, index - 1) }
                .disabled(index == 0)
            Button("Move Down", systemImage: "chevron.down") { move(index, index + 1) }
                .disabled(index == count - 1)
            Button("Remove", systemImage: "minus.circle", role: .destructive, action: remove)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .frame(width: axis == .horizontal ? Self.width : nil)
    }
}
#endif
