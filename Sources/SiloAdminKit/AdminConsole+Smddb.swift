// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloClient
import SiloKit
import SmdKit
import SmdSidecar

// MARK: - smddb

/// smddb as the console reaches it: through SmdKit's client, which on this Mac is a clone of the data
/// repository. The console reads containers from it, asks it for a provisional id, and offers it
/// contributions; it never commits, pulls or pushes, and the silo never learns where a container came
/// from. `Smddb.md`.
extension AdminConsole {
    /// How a library's container stands against smddb's record of the same id.
    public enum Standing: Hashable, Sendable {
        /// The library's own fields are smddb's, but for any smddb never takes.
        case matches
        /// They differ; smddb's record is carried.
        case differs(Container)
        /// smddb has no container with the id.
        case absent
    }

    /// How a library's sidecar stands against smddb: the two documents compared, the silo not asked, by
    /// the digests Pending Actions compares, so that the two agree. A field smddb never takes is no
    /// difference.
    public nonisolated static func standing(
        of sidecar: Data,
        in database: any ContainerDatabase
    ) async throws -> Standing {
        let sidecar = try SidecarFile.sidecar(from: sidecar)
        guard let record = try await database.container(sidecar.container.id) else { return .absent }
        let held = SiloKit.ContainerDigest.digest(of: sidecar)
        let smddbs = SiloKit.ContainerDigest.digest(of: record, omitting: held.omitted)
        return smddbs == held.digest ? .matches : .differs(record)
    }

    /// smddb's containers whose title holds the text, ignoring case and diacritics, or that carry it as
    /// a provider's id, alone or as `provider:value`; every root when the text is empty. A filter over
    /// the listing, which smddb's first principle keeps small.
    public nonisolated static func search(
        _ text: String,
        in database: any ContainerDatabase
    ) async throws -> [Container] {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return try await database.roots() }
        return try await database.containers().filter { container in
            container.displayTitle.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                || container.externalRefs.contains {
                    $0.value == query || "\($0.provider.rawValue):\($0.value)" == query
                }
        }
    }

    // MARK: Import

    /// What importing a container from smddb into a library would make: the container the library
    /// holds that it goes beneath, if any; smddb's containers between that one and the picked one,
    /// which the library holds none of; and the picked one's descendants in smddb, with those the
    /// library holds set apart, since they are shown and cannot be chosen.
    public struct ImportPlan: Hashable, Sendable {
        public var library: String
        public var picked: Container
        /// The nearest of the picked container's ancestors in smddb that the library holds.
        public var parent: ContainerID?
        /// The ancestors below the parent, top first, which the import makes too.
        public var ancestors: [Container]
        /// The picked container's descendants in smddb that the library does not hold, top down.
        public var descendants: [Container]
        /// Its descendants the library holds already, as smddb has them.
        public var held: [Container]

        /// The containers the plan knows: the picked one, its descendants, and those held.
        private var known: [Container] { [picked] + descendants + held }

        /// A container's children in the plan that the library does not hold, in the order its
        /// document names them: what the import can make beneath it.
        public func children(of id: ContainerID) -> [Container] {
            guard let container = known.first(where: { $0.id == id }) else { return [] }
            return container.childContainerIDs.compactMap { child in descendants.first { $0.id == child } }
        }

        /// A container's children in the plan that the library holds already, in the order its
        /// document names them: shown beneath it, and not chosen.
        public func heldChildren(of id: ContainerID) -> [Container] {
            guard let container = known.first(where: { $0.id == id }) else { return [] }
            return container.childContainerIDs.compactMap { child in held.first { $0.id == child } }
        }

        /// Every container the import could make below one, children first and then theirs, depth
        /// first: what an all-or-none choice for its children covers.
        public func subtree(of id: ContainerID) -> [ContainerID] {
            children(of: id).flatMap { [$0.id] + subtree(of: $0.id) }
        }

        /// The documents an import makes when `chosen` are the descendants chosen: every ancestor, the
        /// picked container, and each chosen descendant whose parent in smddb is made too.
        public func documents(choosing chosen: Set<ContainerID>) -> [String] {
            var made: Set<ContainerID> = Set(ancestors.map(\.id) + [picked.id])
            var containers = ancestors + [picked]
            for descendant in descendants where chosen.contains(descendant.id) {
                guard containers.contains(where: { $0.childContainerIDs.contains(descendant.id) }) else { continue }
                guard !made.contains(descendant.id) else { continue }
                made.insert(descendant.id)
                containers.append(descendant)
            }
            return containers.map { String(decoding: ContainerFile.data(for: $0), as: UTF8.self) }
        }
    }

    /// What picking a container in smddb for a library comes to: a plan to make it, or, for a container
    /// the library already holds, an edit draft whose document is smddb's, based on the library's
    /// sidecar, since importing onto a held container is an edit.
    public enum ImportStart: Hashable, Sendable {
        case plan(ImportPlan)
        case held(ContainerDraft)
    }

    /// Works out the import of a container from smddb into a library, asking the silo which of
    /// smddb's containers the library holds.
    public func planImport(
        _ id: ContainerID,
        into library: String,
        of silo: Silo,
        from database: any ContainerDatabase
    ) async throws -> ImportStart {
        let all = try await database.containers()
        guard let picked = all.first(where: { $0.id == id }) else {
            throw SettingsRefused(reason: "smddb has no \(id)")
        }
        if try await holds(id, in: library, of: silo) {
            return .held(try await draft(fromSmddb: picked, in: library, of: silo))
        }
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var parentOf: [ContainerID: ContainerID] = [:]
        for container in all {
            for child in container.childContainerIDs where parentOf[child] == nil { parentOf[child] = container.id }
        }

        var ancestors: [Container] = []
        var parent: ContainerID?
        var cursor = id
        while let above = parentOf[cursor], let container = byID[above] {
            if try await holds(above, in: library, of: silo) {
                parent = above
                break
            }
            ancestors.insert(container, at: 0)
            cursor = above
        }

        var descendants: [Container] = []
        var held: [Container] = []
        var queue = picked.childContainerIDs
        while !queue.isEmpty {
            let next = queue.removeFirst()
            guard let container = byID[next] else { continue }
            if try await holds(next, in: library, of: silo) {
                held.append(container)
                continue
            }
            descendants.append(container)
            queue += container.childContainerIDs
        }
        return .plan(
            ImportPlan(
                library: library,
                picked: picked,
                parent: parent,
                ancestors: ancestors,
                descendants: descendants,
                held: held
            )
        )
    }

    /// How an import, or its dry run, ended: what it made or would make; or the findings that refused
    /// it, with, when the parent's sidecar does not name the container below it, an edit draft of the
    /// parent whose document is smddb's, to be stored first.
    public enum ImportOutcome: Hashable, Sendable {
        case wouldMake(SiloClient.ContainerCreateResult)
        case made(SiloClient.ContainerCreateResult)
        case refused(SiloClient.ContainerCreateResult, parentFromSmddb: ContainerDraft?)
    }

    /// Imports the plan's containers, with the descendants chosen, or asks for its dry run.
    public func importContainers(
        _ plan: ImportPlan,
        choosing chosen: Set<ContainerID>,
        dryRun: Bool,
        of silo: Silo,
        from database: any ContainerDatabase
    ) async throws -> ImportOutcome {
        let documents = plan.documents(choosing: chosen)
        let result: SiloClient.ContainerCreateResult
        do {
            result = try await withOperator(silo) {
                try await $0.create(containers: documents, parent: plan.parent?.value, in: plan.library, dryRun: dryRun)
            }
        } catch SiloClientError.status(422, let body) {
            guard
                let refused = try? SiloClient.decoder.decode(
                    SiloClient.ContainerCreateResult.self,
                    from: Data(body.utf8)
                )
            else { throw StoreRefused(reason: Self.detail(body)) }
            guard let parent = plan.parent,
                refused.findings.contains(where: { $0.text.hasPrefix("\(parent) does not name ") }),
                let record = try await database.container(parent)
            else { return .refused(refused, parentFromSmddb: nil) }
            return .refused(refused, parentFromSmddb: try await draft(fromSmddb: record, in: plan.library, of: silo))
        } catch SiloClientError.status(let status, let body) where status == 400 || status == 404 {
            throw StoreRefused(
                reason: Self.detail(body).isEmpty ? "the library no longer holds the parent" : Self.detail(body)
            )
        }
        return dryRun ? .wouldMake(result) : .made(result)
    }

    /// An edit draft of a container the library holds, whose document is smddb's record, with the
    /// library's own of each field smddb never takes, and whose base is the library's sidecar as the silo
    /// has it now.
    public func draft(fromSmddb record: Container, in library: String, of silo: Silo) async throws -> ContainerDraft {
        let opened = try await open(container: record.id.value, in: library, of: silo)
        var draft = try ContainerDraft.change(opened.container, sidecar: opened.sidecar)
        draft.take(record)
        return draft
    }

    /// How taking smddb's record of one container ended, as one of many taken without a draft kept.
    public enum TakeOutcome: Hashable, Sendable {
        /// The silo wrote the sidecar.
        case taken
        /// It no longer differs from smddb's record, or smddb no longer holds it: nothing was sent.
        case nothingToTake
        /// The library keeps its own, and why, in the silo's words where the silo refused it.
        case kept(String)
    }

    /// Stores smddb's record over a container the library holds, based on its sidecar as the silo has it
    /// now. The two are compared again first, as the digests were, so one settled since is left alone. A
    /// refusal is an outcome and not an error, so that those after it are still taken.
    public func takeSmddbRecord(
        of container: String,
        in library: String,
        of silo: Silo,
        from database: any ContainerDatabase
    ) async throws -> TakeOutcome {
        let opened: OpenedContainer
        do {
            opened = try await open(container: container, in: library, of: silo)
        } catch SiloClientError.status(404, _) {
            return .kept("the library no longer holds it")
        }
        guard opened.container.missing == nil else { return .kept("the library's walk no longer reaches it") }
        guard case .differs(let record) = try await Self.standing(of: opened.sidecar, in: database) else {
            return .nothingToTake
        }
        var draft = try ContainerDraft.change(opened.container, sidecar: opened.sidecar)
        // An outline of the operator's own is not lost with an alternative smddb's record dropped, where
        // nobody is shown it going, as they are in a draft.
        let lost = draft.attributions.contains { attribution in
            guard attribution.provider == .operator, let alternative = attribution.subject.alternative else {
                return false
            }
            return !record.alternatives.contains { $0.id == alternative }
        }
        guard !lost else {
            return .kept("smddb's record has no such alternative as one whose outline is your own words")
        }
        draft.take(record)
        guard draft.isChanged else {
            return .kept("only an outline in your own words differs; propose it to smddb to settle it")
        }
        do {
            switch try await store(draft, of: silo) {
            case .stored: return .taken
            case .refused(let result):
                let errors = result.findings.filter { $0.severity == .error }.map(\.text)
                return .kept(errors.isEmpty ? "the silo refused it" : errors.joined(separator: "; "))
            case .landedFirst: return .kept("its sidecar changed while it was being taken")
            }
        } catch let refused as StoreRefused {
            return .kept(refused.reason)
        }
    }

    /// Whether the library holds a container, by asking for it.
    private func holds(_ id: ContainerID, in library: String, of silo: Silo) async throws -> Bool {
        do {
            _ = try await withOperator(silo) { try await $0.container(id.value, in: library) }
            return true
        } catch SiloClientError.status(404, _) {
            return false
        }
    }

    // MARK: Create

    /// A new container, with an id from smddb's client, as a draft kept on this Mac until it is made
    /// or discarded: at the top of a library, or beneath a container it holds.
    public func newContainer(
        _ type: ContainerType,
        titled title: Title,
        in library: String,
        at creating: ContainerDraft.Creating,
        of silo: Silo,
        from database: any ContainerDatabase
    ) async throws -> ContainerDraft {
        let container = Container(id: try await database.provisionalID(), type: type, title: title)
        let draft = ContainerDraft.new(container, in: library, at: creating)
        try containerDrafts.save(draft, for: silo.id)
        return draft
    }

    /// The parent's own fields with the new container named in them: as the item `creating.item`, or
    /// one slugged from the title, at `creating.position` in the sequence `creating.sequence`, or the
    /// first, which is made when the parent has none.
    public nonisolated static func naming(
        _ child: Container,
        in parent: Container,
        at creating: ContainerDraft.Creating
    ) -> Container {
        var parent = parent
        guard !parent.childContainerIDs.contains(child.id) else { return parent }
        let item =
            creating.item.flatMap(ItemID.init)
            ?? ItemID(Slug.unique(from: child.title.rawValue, avoiding: Set(parent.itemIDs.map(\.value))))!
        let entry = Entry.child(Entry.Child(id: item, container: child.id))
        if parent.sequences.isEmpty { parent.sequences = [Sequence(items: [])] }
        let index = parent.sequences.firstIndex { $0.id != nil && $0.id == creating.sequence } ?? 0
        let position = min(
            max(creating.position ?? parent.sequences[index].items.count, 0),
            parent.sequences[index].items.count
        )
        parent.sequences[index].items.insert(entry, at: position)
        return parent
    }

    /// What making a new container would come to, asked of the silo without storing anything: for one
    /// at the top of a library, the dry run of making it; for one beneath a parent, the dry run of the
    /// edit that names it in the parent, which is what is stored first.
    public func check(new draft: ContainerDraft, of silo: Silo) async throws -> ContainerCheck {
        guard let creating = draft.creating, let child = draft.value else {
            return .unreadable("the document does not read as a container")
        }
        guard let parent = creating.parent else {
            do {
                let result = try await withOperator(silo) {
                    try await $0.create(containers: [draft.text], parent: nil, in: draft.library, dryRun: true)
                }
                return .wouldWrite(Self.editResult(result))
            } catch SiloClientError.status(422, let body) {
                guard
                    let result = try? SiloClient.decoder.decode(
                        SiloClient.ContainerCreateResult.self,
                        from: Data(body.utf8)
                    )
                else { return .unreadable(Self.detail(body)) }
                return .refused(Self.editResult(result))
            } catch SiloClientError.status(400, let body) {
                return .unreadable(Self.detail(body))
            }
        }
        let opened = try await open(container: parent, in: draft.library, of: silo)
        var naming = try ContainerDraft.change(opened.container, sidecar: opened.sidecar)
        guard let held = naming.value else { return .unreadable("the parent's sidecar does not read as a container") }
        naming.set(Self.naming(child, in: held, at: creating))
        return try await check(naming, of: silo)
    }

    /// How making a new container ended: made, which ends the draft; refused by the silo's findings on
    /// the parent's edit or on the making, which keep it; or the parent named it and the making was
    /// refused, which keeps it too, the parent left naming a child the library does not hold.
    public enum CreateOutcome: Hashable, Sendable {
        case created(SiloClient.ContainerCreateResult)
        case parentRefused(SiloClient.ContainerEditResult)
        case refused(SiloClient.ContainerCreateResult)
    }

    /// Makes a new container: for one beneath a parent, first an edit of the parent that names it,
    /// based on the parent's sidecar as the silo has it now, then the making. Made, the draft ends.
    public func create(_ draft: ContainerDraft, of silo: Silo) async throws -> CreateOutcome {
        guard let creating = draft.creating, let child = draft.value else {
            throw StoreRefused(reason: "the document does not read as a container")
        }
        if let parent = creating.parent {
            let opened = try await open(container: parent, in: draft.library, of: silo)
            var naming = try ContainerDraft.change(opened.container, sidecar: opened.sidecar)
            guard let held = naming.value else {
                throw StoreRefused(reason: "the parent's sidecar does not read as a container")
            }
            let named = Self.naming(child, in: held, at: creating)
            if named != held {
                naming.set(named)
                switch try await store(naming, of: silo) {
                case .stored: break
                case .refused(let result): return .parentRefused(result)
                case .landedFirst:
                    throw StoreRefused(reason: "the parent's sidecar changed as it was edited; try again")
                }
            }
        }
        do {
            let result = try await withOperator(silo) {
                try await $0.create(
                    containers: [draft.text],
                    parent: creating.parent,
                    in: draft.library,
                    attributions: draft.attributions.map {
                        SiloClient.CreateAttribution(
                            container: child.id.value,
                            subject: $0.subject.rawValue,
                            provider: $0.provider.rawValue,
                            value: $0.value,
                            read: $0.read.description
                        )
                    }
                )
            }
            try containerDrafts.remove(draft.id, of: silo.id)
            return .created(result)
        } catch SiloClientError.status(422, let body) {
            guard
                let result = try? SiloClient.decoder.decode(
                    SiloClient.ContainerCreateResult.self,
                    from: Data(body.utf8)
                )
            else { throw StoreRefused(reason: Self.detail(body)) }
            return .refused(result)
        } catch SiloClientError.status(let status, let body) where status == 400 || status == 404 {
            throw StoreRefused(
                reason: Self.detail(body).isEmpty ? "the library no longer holds the parent" : Self.detail(body)
            )
        }
    }

    /// A making's result as an edit's, for the verdict the editor shows: its findings, and nothing written.
    nonisolated static func editResult(
        _ result: SiloClient.ContainerCreateResult
    ) -> SiloClient.ContainerEditResult {
        SiloClient.ContainerEditResult(applied: result.applied, sidecar: "", digest: "", findings: result.findings)
    }

    // MARK: Export

    /// What proposing a library's container to smddb would offer: the container and every container of
    /// the library's that its tree leads to, each as the library's sidecar says it beside smddb's record
    /// of the same id, if it has one; and the containers they name that neither has, which would refuse it.
    ///
    /// Which nodes are written follows from how each stands. One that differs from smddb's record is
    /// the operator's choice; one that matches has nothing to write; and one smddb lacks is written
    /// when what smddb would hold after the contribution names it, since smddb refuses a container
    /// naming one it lacks. The container proposed is written whenever smddb lacks it.
    public struct ExportPlan: Hashable, Sendable {
        public var library: String
        /// The container proposed first, then each container it leads to after the node that first
        /// names it: those held down its tree, and those any node names through a ref. A container
        /// smddb holds reached only through a ref is a node, and the tree is not followed beneath it.
        public var nodes: [Node]
        public var unavailable: [ContainerID]

        /// One container of the plan.
        public struct Node: Hashable, Sendable, Identifiable {
            /// The container as it would be contributed: its attributed fields smddb's, or none.
            public var container: Container
            public var record: Container?
            /// The node it sits beneath in the plan's tree: the one holding it as a child, or else the
            /// first to name it. None for the container proposed.
            public var namedBy: ContainerID?
            /// The fields its sidecar attributes to a provider whose content is not CC0, which the
            /// contribution leaves out: such a provider's contributors' writing is not smddb's to hold.
            public var leftOut: [Attribution]

            public var id: ContainerID { container.id }

            public var standing: Standing {
                guard let record else { return .absent }
                return record == container ? .matches : .differs(record)
            }

            /// The document's difference from smddb's record, line by line; every line added when smddb has none.
            public var difference: [LineDifference.Line] {
                LineDifference.lines(
                    from: record.map { String(decoding: ContainerFile.data(for: $0), as: UTF8.self) } ?? "",
                    to: String(decoding: ContainerFile.data(for: container), as: UTF8.self)
                )
            }
        }

        /// The container proposed.
        public var root: Node { nodes[0] }

        public func node(_ id: ContainerID) -> Node? { nodes.first { $0.id == id } }

        /// The nodes beneath one in the plan's tree, in the order they were found.
        public func children(of id: ContainerID) -> [Node] { nodes.filter { $0.namedBy == id } }

        /// The nodes that differ from smddb's record: the ones the operator chooses among.
        public var differing: Set<ContainerID> {
            Set(nodes.filter { if case .differs = $0.standing { true } else { false } }.map(\.id))
        }

        /// The nodes a contribution choosing these of the differing ones writes: those chosen, the
        /// container proposed when smddb lacks it, and each node smddb lacks that a node smddb would
        /// then hold names, as it would hold it.
        public func written(choosing chosen: Set<ContainerID>) -> Set<ContainerID> {
            var written: Set<ContainerID> = []
            for node in nodes {
                switch node.standing {
                case .differs where chosen.contains(node.id): written.insert(node.id)
                case .absent where node.namedBy == nil: written.insert(node.id)
                default: break
                }
            }
            var grew = true
            while grew {
                let named = Set(
                    nodes.flatMap { node in
                        (written.contains(node.id) ? node.container : node.record)?.namedContainerIDs ?? []
                    }
                )
                let more = nodes.filter { $0.record == nil && named.contains($0.id) && !written.contains($0.id) }
                written.formUnion(more.map(\.id))
                grew = !more.isEmpty
            }
            return written
        }
    }

    /// Works out the export of a library's container to smddb, reading the library's sidecars of the
    /// containers down its tree, and of those any of them names that smddb lacks, and theirs in turn.
    public func planExport(
        _ id: String,
        in library: String,
        of silo: Silo,
        to database: any ContainerDatabase
    ) async throws -> ExportPlan {
        let opened = try await open(container: id, in: library, of: silo)
        let sidecar = try SidecarFile.sidecar(from: opened.sidecar)
        let record = try await database.container(sidecar.container.id)
        let (container, left) = Self.contributable(sidecar, record: record)
        var nodes = [ExportPlan.Node(container: container, record: record, namedBy: nil, leftOut: left)]
        var unavailable: [ContainerID] = []
        var index: [ContainerID: Int] = [container.id: 0]
        /// Containers named that the library does not have: unavailable when smddb lacks them too.
        var missing: Set<ContainerID> = []
        /// Held containers reached through a ref alone, whose tree is not followed unless one holds them.
        var reachedByRef: Set<ContainerID> = []

        /// A container a node leads to, and whether the node holds it as a child.
        struct Named {
            var id: ContainerID
            var namer: ContainerID
            var child: Bool
        }
        func following(_ node: ExportPlan.Node) -> [Named] {
            let children = Set(node.container.childContainerIDs)
            return node.container.namedContainerIDs.map { Named(id: $0, namer: node.id, child: children.contains($0)) }
        }

        var queue = following(nodes[0])
        while !queue.isEmpty {
            let next = queue.removeFirst()
            guard !missing.contains(next.id) else { continue }
            if let position = index[next.id] {
                // Held after all, where it was first reached through a ref: it moves beneath its holder,
                // and its tree is followed.
                if next.child, reachedByRef.remove(next.id) != nil {
                    nodes[position].namedBy = next.namer
                    queue += following(nodes[position])
                }
                continue
            }
            let record = try await database.container(next.id)
            let bytes: Data
            do {
                bytes = try await withOperator(silo) { try await $0.sidecar(of: next.id.value, in: library) }
            } catch SiloClientError.status(404, _) {
                missing.insert(next.id)
                if record == nil { unavailable.append(next.id) }
                continue
            }
            let (named, left) = Self.contributable(try SidecarFile.sidecar(from: bytes), record: record)
            let node = ExportPlan.Node(container: named, record: record, namedBy: next.namer, leftOut: left)
            index[next.id] = nodes.count
            nodes.append(node)
            if next.child || record == nil {
                queue += following(node)
            } else {
                reachedByRef.insert(next.id)
            }
        }
        return ExportPlan(library: library, nodes: nodes, unavailable: unavailable)
    }

    /// A sidecar's container as smddb may take it: each field the sidecar attributes to a provider whose
    /// content may not go to smddb given the value smddb's record holds, or none when there is no
    /// record, and each attributed to a CC0 provider or to the operator as it stands; and the attributions it left out.
    public nonisolated static func contributable(
        _ sidecar: Sidecar,
        record: Container?
    ) -> (Container, [Attribution]) {
        var container = sidecar.container
        var left: [Attribution] = []
        for attribution in sidecar.attributions where !attribution.provider.mayGoToSmddb {
            if attribution.subject == .outline {
                container.outline = record?.outline
                left.append(attribution)
            } else if let alternative = attribution.subject.alternative,
                let index = container.alternatives.firstIndex(where: { $0.id == alternative })
            {
                container.alternatives[index].outline = record?.alternatives.first { $0.id == alternative }?.outline
                left.append(attribution)
            }
        }
        return (container, left)
    }

    /// Contributes to smddb what the plan writes choosing these of its differing nodes. smddb refuses
    /// it whole when it names a container neither it nor the contribution holds.
    public nonisolated func export(
        _ plan: ExportPlan,
        choosing chosen: Set<ContainerID>,
        to database: any ContainerDatabase
    ) async throws -> Contribution {
        let written = plan.written(choosing: chosen)
        return try await database.contribute(plan.nodes.filter { written.contains($0.id) }.map(\.container))
    }
}
