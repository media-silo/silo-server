// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import SmdKit

extension Special {
    /// The container a placement makes of it beneath its home, drafted: its episode container, holding its
    /// one feature, or, placed as a container of a kind, one holding the special as its one entry.
    func container(_ id: ContainerID, as type: ContainerType?) -> Container {
        guard let type else { return AdminConsole.episode(episode, id: id) }
        var container = Container(id: id, type: type, title: Title(episode.title) ?? Title("Special")!)
        container.sequences = [Sequence(id: "parts", items: [DraftTree.leaf(self, type: .episode, in: container)])]
        return container
    }
}

extension DraftTree {
    /// Whether a special placed as an entry of one of the tree's containers is an episode container there:
    /// in a season or a serial, and in a series read from Wikidata that has no season, whose episodes are
    /// its specials. A series of the operator's own holds its specials as entries, to be referred to.
    func runsEpisodes(_ container: Container) -> Bool {
        let seasonless =
            container.type == .series && item != nil
            && !documents.keys.contains { self.container($0)?.type == .season }
        return Self.runsEpisodes(container, seasonless: seasonless)
    }
}

/// The containers placed specials make, each a new stop beneath the stop it is placed in once that stop is
/// confirmed, as a missing child chosen there is.
extension ReviewWalk {
    /// Whether a special placed as an entry of a stop is an episode container there.
    func runsEpisodes(_ stop: String) -> Bool {
        if let tree = draft(holding: stop) { return tree.container(stop).map(tree.runsEpisodes) ?? false }
        guard let held = container(stop) else { return false }
        return DraftTree.runsEpisodes(held, seasonless: stop == series && !hasSeasons(stop))
    }

    /// Whether a held series has a season, held beneath it or Wikidata's that it lacks.
    private func hasSeasons(_ stop: String) -> Bool {
        guard let comparison = stops[stop]?.comparison else { return true }
        return comparison.opened.container.container.children.contains { $0.type == ContainerType.season.rawValue }
            || comparison.differences.contains { difference in
                switch difference {
                case .child, .heldChild, .unmatchedSeason: true
                default: false
                }
            }
    }

    /// The container a special's placement makes beneath the stop it is placed in; nil when it makes none.
    func made(by special: Special) -> ContainerID? {
        switch placements[special.id] {
        case .child(_, let id, _)?: ContainerID(id)
        case .entry(let home, _, _)? where runsEpisodes(home): special.containerID
        default: nil
        }
    }

    /// The containers the specials placed in a stop make beneath it.
    func madeOfSpecials(at stop: String) -> Set<String> {
        Set(placed(in: stop).compactMap { made(by: $0)?.value })
    }

    /// Whether the container a special's placement makes is a stop of the walk, which makes it, rather than
    /// the stop it is placed in, once it is confirmed itself.
    func ownStop(of special: Special) -> String? {
        made(by: special).map(\.value).flatMap { drafts[$0] != nil && stops[$0] != nil ? $0 : nil }
    }

    /// Adds each container the specials placed in a stop make beneath it to the walk as a new stop. One
    /// placed elsewhere before is moved, with what was chosen at its stop.
    mutating func draftPlaced(at stop: String) {
        for special in placed(in: stop) {
            guard let id = made(by: special) else { continue }
            if let before = drafts[id.value]?.creating.parent {
                guard before != stop else { continue }
                stops[before]?.children.removeAll { $0 == id.value }
                drafts[id.value]?.creating = ContainerDraft.Creating(parent: stop)
                stops[id.value]?.parent = stop
                continue
            }
            guard drafts[id.value] == nil, stops[id.value] == nil else { continue }
            var type: ContainerType?
            if case .child(_, _, let kind)? = placements[special.id] {
                type = ContainerType(rawValue: kind) ?? .serial
            }
            let tree = DraftTree(
                library: library,
                item: type == nil ? Wikidata.Item(.episode, special.id) : nil,
                creating: ContainerDraft.Creating(parent: stop),
                containers: [special.container(id, as: type)],
                top: id
            )
            drafts[id.value] = tree
            stops[id.value] = newStop(in: tree, id.value, parent: stop)
        }
    }

    /// The stops beneath a stop in the order its children list them, those its list does not name last.
    func ordered(_ children: [String], beneath stop: String) -> [String] {
        let listed =
            isNew(stop)
            ? DraftTree.children(of: container(stop), placements: placements, specials: specials).compactMap { child in
                switch child {
                case .entry(let entry): entry.childContainer?.value
                case .special(let special): made(by: special)?.value
                }
            } : listed(beneath: stop)
        return listed.filter(children.contains) + children.filter { !listed.contains($0) }
    }

    /// A walk kept before placed specials were stops given them, beneath each stop confirmed already. One
    /// whose store was sent, or made in part, is as it was: what it made was made with its stops.
    mutating func settlingPlaced() {
        guard sending == nil, stored.isEmpty else { return }
        for id in order where stops[id]?.taken != nil {
            let made = madeOfSpecials(at: id)
            guard made.contains(where: { drafts[$0] == nil }) else { continue }
            draftPlaced(at: id)
            let children = stops[id]?.children ?? []
            let added = made.filter { stops[$0]?.parent == id && !children.contains($0) }.sorted()
            let beneath = ordered(children + added, beneath: id)
            stops[id]?.children = beneath
        }
    }
}
