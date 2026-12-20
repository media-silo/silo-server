// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloClient
import SmdKit
import SmdSidecar

/// A special: an episode Wikidata files beneath a series and in no season, unassigned until the
/// operator places it or declines it.
public struct Special: Hashable, Sendable, Codable, Identifiable {
    public var episode: Wikidata.Work

    public init(episode: Wikidata.Work) {
        self.episode = episode
    }

    /// Its id, Wikidata's for the episode.
    public var id: String { episode.id }

    /// Its references: Wikidata's first, then each other provider's id Wikidata holds for it.
    public var refs: [ExternalRef] { [episode.item] + episode.refs.filter { $0 != episode.item } }

    /// The id of an entry made for it where nothing else is named: its title, then its Wikidata id, which
    /// no other title a container holds could have taken.
    var entryID: ItemID { ItemID("\(Slug.make(from: episode.title))-\(id.lowercased())")! }

    /// The id of the episode container made for it where it is placed in a season's run: derived from its
    /// Wikidata id, FNV-1a's 64 bits as a container id is written, so every plan of a walk, and a store
    /// made again after a refusal, makes the same container, and a second walk placing it so is refused
    /// as making one the library holds.
    public var containerID: ContainerID {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in "special-episode:\(id)".utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        let digits = String(hash, radix: 16)
        return ContainerID(String(repeating: "0", count: 16 - digits.count) + digits)!
    }
}

/// Where the operator puts a special. Each names containers by id: one in the tree, or, for a
/// duplicate's home and a breakout made before, one a library holds.
public enum SpecialPlacement: Hashable, Sendable, Codable {
    /// An entry in one of a container's sequences, the first when none is named, at a position, or last.
    case entry(in: String, sequence: String? = nil, position: Int? = nil)
    /// An extra of a container, of a type SmdKit names.
    case extra(of: String, type: String)
    /// A container of its own beneath one, holding the special as its one entry.
    case child(of: String, id: String, type: String)
    /// The same thing as another record, whose home is an item a library holds: the home's entry gains
    /// the special's id, and a container of the tree refers to it, from its extras or its first sequence.
    case duplicate(home: String, item: String, library: String, from: String, asExtra: Bool)
    /// An entry in a series of the operator's own, new in this tree's library or held already, referred
    /// to from a container of the tree.
    case breakout(String, from: String, asExtra: Bool)
    /// Another way to play a container, as an omnibus edition is: a new sequence holding the special as
    /// its only entry, named by a new alternative with the title given.
    case edition(of: String, title: String)
    /// Another way to play one of a container's items, as an episode with new effects is: a new sequence
    /// holding the special in that item's place and referring to each of the sequence's other items,
    /// named by a new alternative with the title given.
    case version(of: String, item: String, title: String)
    /// In an alternative drafted for a container, by the draft's id: what the alternative plays is the
    /// draft's, and placing a special as an edition or a version drafts one.
    case alternative(of: String, draft: String)
    /// Not held: the series' sidecar declines it.
    case declined

    /// The container a placement puts the special in, or refers to it from; none for a decline.
    public var container: String? {
        switch self {
        case .entry(let id, _, _), .extra(let id, _), .child(let id, _, _), .edition(let id, _), .version(let id, _, _),
            .alternative(let id, _):
            id
        case .duplicate(_, _, _, let from, _), .breakout(_, let from, _): from
        case .declined: nil
        }
    }
}

/// A draft: the containers a Wikidata item reads as, shaped by the operator before any is made, kept on
/// this Mac as a new container's draft is. Its containers are documents, as a draft's are; the outline
/// of each, read from TMDb, is attributed to it; and a series' specials wait in it, unassigned, until
/// the operator places them. `Proposals/Wikidata.md`.
public struct DraftTree: Hashable, Sendable, Codable, Identifiable {
    public let id: UUID
    public var library: String
    /// The item the draft was read from; none for a container the operator added, drafted from nothing.
    public var item: Wikidata.Item?
    /// The top's display title when the draft was made, to list it by.
    public var title: String
    /// Where the top is filed: beneath a container the library holds, or at its top.
    public var creating: ContainerDraft.Creating
    public var top: String
    /// Each container's document, by id.
    public var documents: [String: String]
    /// The attributions of each container's own fields, by id.
    public var attributions: [String: [Attribution]]
    /// Wikidata's title for each episode the tree holds or the pool lists, by Wikidata id: shown as the
    /// tree is reviewed, and stored nowhere.
    public var episodeTitles: [String: String]
    /// When each of the tree's episodes first aired, by Wikidata id, for suggesting where a special did.
    public var airDates: [String: CalendarDate]
    /// The series' specials, by the date each first aired.
    public var specials: [Special]
    /// Where each special goes, by its Wikidata id; one with none is unassigned.
    public var placements: [String: SpecialPlacement]
    /// The series of the operator's own that placements made, by id, as documents: each made at the
    /// top of the library before the tree, so the refs to it resolve when the tree arrives.
    public var breakouts: [String: String]
    public var edited: Date
    /// The entries the operator unticked, to be left out when the tree is made, by the id of the
    /// container holding them; absent from a draft kept before entries could be.
    var leftOutEntries: [String: [String]]?
    /// The alternatives drafted for the tree's containers, by id; absent from a draft kept before they
    /// were drafted.
    var alternativeDrafts: [String: [DraftAlternative]]?
    /// The images TMDb holds for each container whose item carries a TMDb id, by id: what a new stop's
    /// artwork is offered from.
    var images: [String: RecordImages]?

    public init(
        library: String,
        item: Wikidata.Item?,
        creating: ContainerDraft.Creating,
        containers: [Container],
        top: ContainerID,
        attributions: [ContainerID: [Attribution]] = [:],
        episodeTitles: [String: String] = [:],
        airDates: [String: CalendarDate] = [:],
        specials: [Special] = [],
        images: [ContainerID: RecordImages] = [:]
    ) {
        id = UUID()
        self.library = library
        self.item = item
        self.creating = creating
        self.top = top.value
        documents = Dictionary(
            containers.map { ($0.id.value, Self.text($0)) },
            uniquingKeysWith: { first, _ in first }
        )
        self.attributions = Dictionary(
            attributions.map { ($0.key.value, $0.value) },
            uniquingKeysWith: { first, _ in first }
        )
        self.episodeTitles = episodeTitles
        self.airDates = airDates
        self.specials = specials
        self.images = images.isEmpty ? nil : Dictionary(uniqueKeysWithValues: images.map { ($0.key.value, $0.value) })
        placements = [:]
        breakouts = [:]
        title = containers.first { $0.id == top }?.displayTitle ?? ""
        edited = .now
    }

    static func text(_ container: Container) -> String {
        String(decoding: ContainerFile.data(for: container), as: UTF8.self)
    }

    /// The container a document says, or nil when it does not read as one.
    public func container(_ id: String) -> Container? {
        (documents[id] ?? breakouts[id]).flatMap { try? ContainerFile.container(from: Data($0.utf8)) }
    }

    /// The tree's containers from the top down, each before its children: those it names, then the new
    /// ones its drafted alternatives play.
    public var containers: [Container] {
        var ordered: [Container] = []
        var queue = [top]
        var seen: Set<String> = []
        while !queue.isEmpty {
            let next = queue.removeFirst()
            guard seen.insert(next).inserted, documents[next] != nil, let container = container(next) else { continue }
            ordered.append(container)
            queue += container.childContainerIDs.map(\.value) + alternativeChildren(of: next).map(\.value)
        }
        return ordered
    }

    /// A container of the tree made the value the form hands back. Its outline's attribution goes when
    /// the outline does, and stays through any rewording.
    public mutating func set(_ container: Container) {
        guard documents[container.id.value] != nil else {
            if breakouts[container.id.value] != nil { breakouts[container.id.value] = Self.text(container) }
            return
        }
        documents[container.id.value] = Self.text(container)
        attributions[container.id.value] = ContainerDraft.pruned(
            attributions[container.id.value] ?? [],
            for: container
        )
        if container.id.value == top { title = container.displayTitle }
        edited = .now
    }

    /// Removes an attribution alone: the operator saying the text is their own.
    public mutating func removeAttribution(of subject: Attribution.Subject, from container: String) {
        attributions[container]?.removeAll { $0.subject == subject }
        edited = .now
    }

    /// Takes a container and everything beneath it out of the tree, and out of its parent's sequences.
    public mutating func drop(_ id: String) {
        guard id != top, let dropped = container(id) else { return }
        for child in dropped.childContainerIDs { drop(child.value) }
        documents[id] = nil
        attributions[id] = nil
        for var parent in containers where parent.childContainerIDs.map(\.value).contains(id) {
            for index in parent.sequences.indices {
                parent.sequences[index].items.removeAll { $0.childContainer?.value == id }
            }
            parent.extras.removeAll { $0.childContainer?.value == id }
            documents[parent.id.value] = Self.text(parent)
        }
        edited = .now
    }

    /// Gathers entries of one container into a new child container of it, at the first one's place:
    /// a season's episodes regrouped into a serial. The new container's id is the one smddb's client
    /// issued; its entries keep their ids and references.
    public mutating func regroup(
        _ items: [ItemID],
        in parentID: String,
        into id: ContainerID,
        type: ContainerType,
        typeLabel: String? = nil,
        title: Title
    ) {
        guard var parent = container(parentID), !items.isEmpty else { return }
        let chosen = Set(items)
        // Grouped, an entry is made with its group, and left out only with it.
        let grouped = Set(items.map(\.value))
        leftOutEntries?[parentID]?.removeAll(where: grouped.contains)
        var gathered: [Entry] = []
        var placedAt: (sequence: Int, item: Int)?
        for sequence in parent.sequences.indices {
            var kept: [Entry] = []
            for entry in parent.sequences[sequence].items {
                if let item = entry.id, chosen.contains(item) {
                    if placedAt == nil { placedAt = (sequence, kept.count) }
                    gathered.append(entry)
                } else {
                    kept.append(entry)
                }
            }
            parent.sequences[sequence].items = kept
        }
        guard let placedAt else { return }
        var child = Container(id: id, type: type, typeLabel: typeLabel, title: title)
        // Its primary sequence goes by the id of the container's it was made out of.
        child.sequences = [Sequence(id: parent.sequences.first?.id, items: gathered)]
        let item = ItemID(Slug.unique(from: title.rawValue, avoiding: Set(parent.itemIDs.map(\.value))))!
        parent.sequences[placedAt.sequence].items.insert(
            .child(Entry.Child(id: item, container: id)),
            at: placedAt.item
        )
        documents[parentID] = Self.text(parent)
        documents[id.value] = Self.text(child)
        edited = .now
    }

    /// Puts a special where the operator says, or, with nil, makes it unassigned again. A new breakout
    /// it names is kept with the tree until it is made.
    public mutating func place(_ special: String, _ placement: SpecialPlacement?, breakout: Container? = nil) {
        unplace(special)
        placements[special] = settle(special, placement)
        if let breakout { breakouts[breakout.id.value] = Self.text(breakout) }
        edited = .now
    }

    /// The specials nothing has placed yet.
    public var unassigned: [Special] { specials.filter { placements[$0.id] == nil } }

    // MARK: What the tree makes

    /// What creating the tree comes to: the tree's documents with the placed specials in them, their
    /// attributions, the new breakouts made first, the edits of containers libraries hold that the
    /// placements make, and the references the top declines.
    public struct Making: Hashable, Sendable {
        /// An edit of a container a library holds, which a placement makes.
        public struct HeldEdit: Hashable, Sendable {
            public var library: String
            public var container: String
            public var change: Change

            public init(_ change: Change, to container: String, in library: String) {
                self.library = library
                self.container = container
                self.change = change
            }
        }

        public var documents: [Container]
        public var attributions: [SiloClient.CreateAttribution]
        public var breakouts: [Container]
        public var heldEdits: [HeldEdit]
        public var declined: [ExternalRef]

        /// Every creation and edit, in the order creating makes them, in words.
        public var described: [String] {
            breakouts.map { "make \($0.displayTitle), a series of its own, at the top of the library" }
                + ["make \(documents.first?.displayTitle ?? "the tree") and the \(documents.count - 1) beneath it"]
                + (declined.isEmpty
                    ? [] : ["decline \(declined.count) of the specials in \(documents.first?.displayTitle ?? "")"])
                + heldEdits.map(\.described)
        }
    }

    /// The tree as creating it would make it, every placement applied.
    public var making: Making { making(from: [:]) }

    /// The tree as creating it would make it, each special whose container is made at a stop of its own, by
    /// the special's id, made as that stop left it, with what is beneath it.
    func making(from own: [String: [Container]]) -> Making {
        let made = containers.filter { isMade($0.id.value) }.map(leavingOut)
        var byID = Dictionary(made.map { ($0.id.value, $0) }, uniquingKeysWith: { first, _ in first })
        var order = made.map(\.id.value)
        var newBreakouts = Dictionary(
            breakouts.compactMap { id, _ in container(id).map { (id, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
        var heldEdits: [Making.HeldEdit] = []
        var declined: [ExternalRef] = []
        // Where specials are placed is said among a container's entries as drafted, so each goes after those
        // put at its place or before it already, as the container's children list them.
        var put: [String: [Int]] = [:]
        func place(_ position: Int?, in container: Container, _ sequence: String?) -> Int? {
            let index = container.sequences.firstIndex { sequence != nil && $0.id == sequence } ?? 0
            let key = "\(container.id)/\(index)"
            let before = put[key] ?? []
            let items = container.sequences.indices.contains(index) ? container.sequences[index].items.count : 0
            guard let position, position < items - before.count else {
                put[key, default: []].append(.max)
                return nil
            }
            put[key, default: []].append(position)
            return position + before.filter { $0 <= position }.count
        }

        for special in specials {
            guard let placement = placements[special.id] else { continue }
            switch placement {
            case .entry(let id, let sequence, let position):
                guard var container = byID[id] else { continue }
                let position = place(position, in: container, sequence)
                if runsEpisodes(container) {
                    let made = own[special.id] ?? [special.container(special.containerID, as: nil)]
                    if let episode = made.first {
                        Self.name(episode, in: &container, sequence: sequence, at: position)
                    }
                    for made in made { byID[made.id.value] = made }
                    order += made.map(\.id.value)
                } else {
                    Self.insert(
                        Self.leaf(special, type: .episode, in: container),
                        into: &container,
                        sequence: sequence,
                        at: position
                    )
                }
                byID[id] = container
            case .extra(let id, let type):
                guard var container = byID[id], let type = EntryType(rawValue: type) else { continue }
                container.extras.append(Self.leaf(special, type: type, in: container))
                byID[id] = container
            case .child(let id, let childID, let type):
                guard var parent = byID[id], let childID = ContainerID(childID),
                    let type = ContainerType(rawValue: type)
                else { continue }
                let made = own[special.id] ?? [special.container(childID, as: type)]
                if let child = made.first { Self.name(child, in: &parent, sequence: nil, at: nil) }
                byID[id] = parent
                for made in made { byID[made.id.value] = made }
                order += made.map(\.id.value)
            case .duplicate(let home, let item, let library, let from, let asExtra):
                guard var referrer = byID[from], let homeID = ContainerID(home), let itemID = ItemID(item) else {
                    continue
                }
                Self.refer(to: EntryRef(container: homeID, item: itemID), from: &referrer, asExtra: asExtra)
                byID[from] = referrer
                heldEdits.append(.init(.addRef(item: item, ref: special.episode.item), to: home, in: library))
            case .breakout(let breakoutID, let from, let asExtra):
                guard var referrer = byID[from], let breakout = ContainerID(breakoutID) else { continue }
                let entryID: ItemID
                if var made = newBreakouts[breakoutID] {
                    let leaf = Self.leaf(special, type: .episode, in: made)
                    entryID = leaf.id!
                    Self.insert(leaf, into: &made, sequence: nil, at: nil)
                    newBreakouts[breakoutID] = made
                } else {
                    // A breakout made before is not read here, so the entry's id is one no title it
                    // holds could have taken.
                    entryID = special.entryID
                    heldEdits.append(.init(.addEntry(special, id: entryID), to: breakoutID, in: library))
                }
                Self.refer(to: EntryRef(container: breakout, item: entryID), from: &referrer, asExtra: asExtra)
                byID[from] = referrer
            case .edition(let id, let title):
                guard var container = byID[id] else { continue }
                Self.edition(special, titled: title, in: &container)
                byID[id] = container
            case .version(let id, let item, let title):
                guard var container = byID[id] else { continue }
                Self.version(special, of: item, titled: title, in: &container)
                byID[id] = container
            case .alternative:
                // Made with the alternative it is in, below.
                continue
            case .declined:
                declined.append(special.episode.item)
            }
        }
        let titles = Dictionary(byID.values.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        for (id, drafts) in draftedAlternatives {
            guard var container = byID[id] else { continue }
            DraftAlternative.make(drafts, specials: specials, containers: titles, in: &container)
            byID[id] = container
        }

        let documents = order.compactMap { byID[$0] }
        let attributions = documents.flatMap { container in
            (self.attributions[container.id.value] ?? []).map {
                SiloClient.CreateAttribution(
                    container: container.id.value,
                    subject: $0.subject.rawValue,
                    provider: $0.provider.rawValue,
                    value: $0.value,
                    read: $0.read.description
                )
            }
        }
        return Making(
            documents: documents,
            attributions: attributions,
            breakouts: breakouts.keys.sorted().compactMap { newBreakouts[$0] },
            heldEdits: heldEdits,
            declined: declined
        )
    }
}

extension DraftTree {
    /// A special as an entry of a container: its references, and no title, since Wikidata has one for it.
    static func leaf(_ special: Special, type: EntryType, in container: Container) -> Entry {
        .leaf(
            Entry.Leaf(
                id: itemID(for: special.episode.title, in: container),
                type: type,
                externalRefs: special.refs
            )
        )
    }

    /// Whether a container is a run of episode containers, a season's, a serial's or that of a series with
    /// no season: one holding no episode as an entry of its own in any of its sequences. One that does,
    /// held from before its episodes were containers, takes a special as an entry of its own still.
    static func runsEpisodes(_ container: Container, seasonless: Bool) -> Bool {
        guard container.type == .season || container.type == .serial || container.type == .series && seasonless
        else { return false }
        return !container.sequences.flatMap(\.items).contains { entry in
            if case .leaf(let leaf) = entry { leaf.type == .episode } else { false }
        }
    }

    /// The container made of a placed special named in the one it is placed in, where the special's entry
    /// would have gone.
    static func name(_ child: Container, in container: inout Container, sequence: String?, at position: Int?) {
        insert(
            .child(Entry.Child(id: itemID(for: child.title.rawValue, in: container), container: child.id)),
            into: &container,
            sequence: sequence,
            at: position
        )
    }

    static func itemID(for title: String, in container: Container) -> ItemID {
        ItemID(Slug.unique(from: title, avoiding: Set(container.itemIDs.map(\.value))))!
    }

    static func insert(_ entry: Entry, into container: inout Container, sequence: String?, at position: Int?) {
        if container.sequences.isEmpty { container.sequences = [Sequence(items: [])] }
        let index = container.sequences.firstIndex { sequence != nil && $0.id == sequence } ?? 0
        let count = container.sequences[index].items.count
        container.sequences[index].items.insert(entry, at: min(max(position ?? count, 0), count))
    }

    /// A special as a new edition of a container: a sequence of its own holding it alone, and an
    /// alternative with the title given naming that sequence. The container's other sequences stay.
    static func edition(_ special: Special, titled title: String, in container: inout Container) {
        let entry = leaf(special, type: .episode, in: container)
        alternative(titled: title, playing: [entry], in: &container)
    }

    /// A special as a version of one item: a sequence holding it in the item's place and referring to
    /// each of the other items of the sequence the item is in, so each stays one entry, and an
    /// alternative with the title given naming it.
    static func version(_ special: Special, of item: String, titled title: String, in container: inout Container) {
        guard let source = container.sequences.first(where: { $0.items.contains { $0.id?.value == item } }) else {
            return
        }
        let entry = leaf(special, type: .episode, in: container)
        let items = source.items.map { other -> Entry in
            if other.id?.value == item { return entry }
            return other.id.map { .ref(EntryRef(item: $0)) } ?? other
        }
        alternative(titled: title, playing: items, in: &container)
    }

    private static func alternative(titled title: String, playing items: [Entry], in container: inout Container) {
        let sequence = Slug.unique(from: title, avoiding: Set(container.sequences.compactMap(\.id)))
        container.sequences.append(Sequence(id: sequence, items: items))
        container.alternatives.append(
            Alternative(
                id: Slug.unique(from: title, avoiding: Set(container.alternatives.map(\.id))),
                sequence: sequence,
                title: title
            )
        )
    }

    static func refer(to ref: EntryRef, from container: inout Container, asExtra: Bool) {
        if asExtra {
            container.extras.append(.ref(ref))
        } else {
            insert(.ref(ref), into: &container, sequence: nil, at: nil)
        }
    }
}

extension DraftTree {
    /// The images TMDb holds for a record, and the record, which artwork put from them is credited to.
    public struct RecordImages: Hashable, Sendable, Codable {
        public var record: TMDb.Record
        public var images: TMDb.Images

        public init(_ record: TMDb.Record, _ images: TMDb.Images) {
            self.record = record
            self.images = images
        }
    }
}

extension DraftTree.Making.HeldEdit {
    /// What the edit does to the container: one of the two things a placement makes of a container
    /// it doesn't make itself.
    public enum Change: Hashable, Sendable {
        /// The special's id added to the references of an item, for a duplicate's home.
        case addRef(item: String, ref: ExternalRef)
        /// The special added as an entry, for a breakout made before, under the id the tree's ref to
        /// it names.
        case addEntry(Special, id: ItemID)

        /// Whether it adds an entry, which a companion the walk makes takes as it is made instead.
        var addsEntry: Bool {
            if case .addEntry = self { true } else { false }
        }
    }

    /// What names the edit among a walk's steps. A walk kept on this Mac records the steps it has
    /// stored by these names, so they stay as they were when the edit was a struct of optionals.
    var key: String {
        switch change {
        case .addRef(let item, let ref): "\(library)/\(container)/\(item)/\(ref.provider):\(ref.value)"
        case .addEntry(_, let id): "\(library)/\(container)/\(id.value)/"
        }
    }

    public var described: String {
        switch change {
        case .addRef(let item, _): "add the special's id to \(item) of \(container) in \(library)"
        case .addEntry: "add an entry to \(container) in \(library)"
        }
    }
}
