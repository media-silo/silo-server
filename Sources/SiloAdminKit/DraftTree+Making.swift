// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import SiloClient
import SmdKit

extension DraftTree {
    /// The tree as creating it would make it, each special whose container is made at a stop of its own, by
    /// the special's id, made as that stop left it, with what is beneath it.
    func making(from own: [String: [Container]]) -> Making {
        var placing = Placing(self, own: own)
        for special in specials {
            if let placement = placements[special.id] { placing.place(special, placement) }
        }
        let titles = Dictionary(placing.byID.values.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        for (id, drafts) in draftedAlternatives {
            placing.change(id) { DraftAlternative.make(drafts, specials: specials, containers: titles, in: &$0) }
        }

        let documents = placing.order.compactMap { placing.byID[$0] }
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
            breakouts: breakouts.keys.sorted().compactMap { placing.newBreakouts[$0] },
            heldEdits: placing.heldEdits,
            declined: placing.declined
        )
    }

    /// The tree's documents as its specials are placed in them, one after another, and what placing them
    /// makes of other containers.
    private struct Placing {
        let tree: DraftTree
        let own: [String: [Container]]
        var byID: [String: Container]
        var order: [String]
        var newBreakouts: [String: Container]
        var heldEdits: [Making.HeldEdit] = []
        var declined: [ExternalRef] = []
        /// Where specials are placed is said among a container's entries as drafted, so each goes after
        /// those put at its place or before it already, as the container's children list them.
        private var put: [String: [Int]] = [:]

        init(_ tree: DraftTree, own: [String: [Container]]) {
            let made = tree.containers.filter { tree.isMade($0.id.value) }.map(tree.leavingOut)
            self.tree = tree
            self.own = own
            byID = Dictionary(made.map { ($0.id.value, $0) }, uniquingKeysWith: { first, _ in first })
            order = made.map(\.id.value)
            newBreakouts = Dictionary(
                tree.breakouts.compactMap { id, _ in tree.container(id).map { (id, $0) } },
                uniquingKeysWith: { first, _ in first }
            )
        }

        /// A change to one of the documents, if the tree makes it.
        mutating func change(_ id: String, _ change: (inout Container) -> Void) {
            guard var container = byID[id] else { return }
            change(&container)
            byID[id] = container
        }

        mutating func place(_ special: Special, _ placement: SpecialPlacement) {
            switch placement {
            case .entry(let id, let sequence, let position):
                enter(special, in: id, sequence: sequence, at: position)
            case .extra(let id, let type):
                guard let type = EntryType(rawValue: type) else { return }
                change(id) { $0.extras.append(DraftTree.leaf(special, type: type, in: $0)) }
            case .child(let id, let childID, let type):
                guard let childID = ContainerID(childID), let type = ContainerType(rawValue: type) else { return }
                make(special, childID, as: type, in: id, sequence: nil, at: nil)
            case .duplicate(let home, let item, let library, let from, let asExtra):
                guard byID[from] != nil, let homeID = ContainerID(home), let itemID = ItemID(item) else { return }
                change(from) {
                    DraftTree.refer(to: EntryRef(container: homeID, item: itemID), from: &$0, asExtra: asExtra)
                }
                heldEdits.append(.init(.addRef(item: item, ref: special.episode.item), to: home, in: library))
            case .breakout(let breakout, let from, let asExtra):
                breakOut(special, to: breakout, from: from, asExtra: asExtra)
            case .edition(let id, let title):
                change(id) { DraftTree.edition(special, titled: title, in: &$0) }
            case .version(let id, let item, let title):
                change(id) { DraftTree.version(special, of: item, titled: title, in: &$0) }
            case .alternative:
                // Made with the alternative it is in, once every special is placed.
                break
            case .declined:
                declined.append(special.episode.item)
            }
        }

        /// A special as an entry of a container, or, where that runs episodes, a container of its own.
        private mutating func enter(_ special: Special, in id: String, sequence: String?, at position: Int?) {
            guard let container = byID[id] else { return }
            let position = place(position, in: container, sequence)
            if tree.runsEpisodes(container) {
                make(special, special.containerID, as: nil, in: id, sequence: sequence, at: position)
            } else {
                change(id) {
                    let leaf = DraftTree.leaf(special, type: .episode, in: $0)
                    DraftTree.insert(leaf, into: &$0, sequence: sequence, at: position)
                }
            }
        }

        /// The container a special makes named in the one it is placed in, and made with what is beneath it.
        private mutating func make(
            _ special: Special,
            _ id: ContainerID,
            as type: ContainerType?,
            in parent: String,
            sequence: String?,
            at position: Int?
        ) {
            let made = own[special.id] ?? [special.container(id, as: type)]
            guard byID[parent] != nil, let top = made.first else { return }
            change(parent) { DraftTree.name(top, in: &$0, sequence: sequence, at: position) }
            for container in made { byID[container.id.value] = container }
            order += made.map(\.id.value)
        }

        private mutating func breakOut(_ special: Special, to id: String, from: String, asExtra: Bool) {
            guard byID[from] != nil, let breakout = ContainerID(id) else { return }
            let entryID: ItemID
            if var made = newBreakouts[id] {
                let leaf = DraftTree.leaf(special, type: .episode, in: made)
                entryID = leaf.id!
                DraftTree.insert(leaf, into: &made, sequence: nil, at: nil)
                newBreakouts[id] = made
            } else {
                // A breakout made before is not read here, so the entry's id is one no title it holds could
                // have taken.
                entryID = special.entryID
                heldEdits.append(.init(.addEntry(special, id: entryID), to: id, in: tree.library))
            }
            change(from) {
                DraftTree.refer(to: EntryRef(container: breakout, item: entryID), from: &$0, asExtra: asExtra)
            }
        }

        /// Where a special placed at a position goes among those put in its sequence already; nil, last.
        private mutating func place(_ position: Int?, in container: Container, _ sequence: String?) -> Int? {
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
    }
}
