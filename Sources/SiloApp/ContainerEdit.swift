// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloKit
import SiloLibrary
import SiloStore
import SmdKit
import SmdSidecar

/// A container document that cannot be read, or that names another container than the route's.
package struct BadEdit: Error {
    package var reason: String
}

/// An edit made from a sidecar the library no longer holds: it names the digest it does.
package struct EditConflict: Error {
    package var reason: String
}

/// What an edit of a container's own fields would write, or wrote, and what the silo found in it.
package struct ContainerEditOutcome: Sendable {
    package var applied: Bool
    package var sidecar: Data
    package var digest: String
    package var findings: [Finding]
    /// The folders the edit moved, or would move.
    package var moves: [FolderMove] = []
    /// What the index is yet to be told of an edit that moved folders.
    package var toFollow: MovedContainer?

    package var errors: [Finding] { findings.filter { $0.severity == .error } }
}

/// A container an edit moved, or whose children it moved: where it was, for `Libraries.follow` to read
/// it where it is.
package struct MovedContainer: Hashable, Sendable {
    package var id: ContainerID
    package var folder: String
    package var parent: ContainerID?
    package var moves: [FolderMove]
    /// Whether every folder was renamed and every new path recorded.
    package var complete: Bool
}

/// An edit refused by its findings, with the outcome that carries them; nothing was written.
package struct EditRefused: Error {
    package var outcome: ContainerEditOutcome
}

/// Edits a container's own fields in one library's sidecar, onto the sidecar the editor read, and
/// changes no library fact but the paths of the folders it moves, and, when the edit carries them,
/// the attributions of its fields and the references it declines: the write is SmdKit's, which keeps
/// every presentation and rule. A folder follows its container, so an edit that changes its title,
/// or the order of its children, renames the folders it names. `Containers.md`, *The edit*;
/// `FolderOrder.md`.
enum ContainerEditor {
    static func edit(
        _ id: ContainerID,
        in library: LibraryConfig,
        document: String,
        basedOn: String,
        attributions: [Attribution]? = nil,
        declined: [ExternalRef]? = nil,
        dryRun: Bool,
        libraries: Libraries,
        index: Index
    ) async throws -> ContainerEditOutcome {
        let container = try reading(document, as: id, attributions: attributions)
        guard try index.container(id, in: library.id) != nil else { throw NoSuchContainer() }

        let request = Request(
            id: id,
            container: container,
            basedOn: basedOn,
            attributions: attributions,
            declined: declined
        )
        if dryRun {
            return try await libraries.dryRun(
                library,
                ahead: { try edit(request, in: library, dryRun: true, index: index, rereading: false) },
                inTurn: { try edit(request, in: library, dryRun: true, index: index) }
            )
        }

        // What moved is read in the same turn, with everything beneath it, before any request can look
        // for it where it was.
        let outcome = try await libraries.exclusively(library) {
            let outcome = try edit(request, in: library, dryRun: false, index: index)
            if let moved = outcome.toFollow { libraries.follow(moved, in: library) }
            return outcome
        }
        if outcome.applied { libraries.containerEdited() }
        return outcome
    }

    /// An edit of a container's own fields, its document read, onto the sidecar it was based on.
    struct Request {
        var id: ContainerID
        var container: Container
        var basedOn: String
        var attributions: [Attribution]?
        var declined: [ExternalRef]?
    }

    /// Edits the container within a turn of the library the caller holds, which follows
    /// what an edit moved. A dry run may be asked outside a turn when it is not
    /// `rereading`: a conflict then leaves the index as it is, which only a turn may write.
    static func edit(
        _ request: Request,
        in library: LibraryConfig,
        dryRun: Bool,
        index: Index,
        rereading: Bool = true
    ) throws -> ContainerEditOutcome {
        let (id, container, basedOn) = (request.id, request.container, request.basedOn)
        let (attributions, declined) = (request.attributions, request.declined)
        guard let row = try index.container(id, in: library.id) else { throw NoSuchContainer() }
        let path = "\(row.folder)/\(SidecarFile.fileName)"
        let url = library.root.appendingPathComponent(path)
        let held: Data
        do {
            held = try Data(contentsOf: url)
        } catch {
            throw NoSuchContainer()
        }
        let digest = IndexedContainer.digest(of: held)
        // An edit the sidecar already holds was made, whatever it was based on: an edit sent
        // again, its first answer lost, is answered as the first was, writing and moving nothing.
        if holds(held, container, attributions: attributions, declined: declined) {
            return ContainerEditOutcome(applied: !dryRun, sidecar: held, digest: digest, findings: [])
        }
        guard basedOn == digest else {
            throw try conflict(row, held: held, basedOn: basedOn, in: library, index: index, rereading: rereading)
        }

        let written: Data
        let sidecar: Sidecar
        do {
            written = try setting(container, attributions: attributions, declined: declined, in: held)
            sidecar = try SidecarFile.sidecar(from: written)
        } catch {
            throw BadEdit(reason: "the edit cannot be written: \(error.localizedDescription)")
        }
        let findings = try findings(of: sidecar, editing: held, to: container, in: library, index: index)
        let (node, parent) = try layout(of: row, as: sidecar, held: held, in: library, index: index)
        let planned = Relayout.layOut(node, under: parent, in: library.root, dryRun: true)
        let final = try recording(planned, in: sidecar, written: written)
        var outcome = ContainerEditOutcome(
            applied: false,
            sidecar: final,
            digest: IndexedContainer.digest(of: final),
            findings: findings.map { located($0, at: path) },
            moves: planned.moves
        )
        guard outcome.errors.isEmpty else { throw EditRefused(outcome: outcome) }
        guard !dryRun else { return outcome }

        try written.write(to: url, options: .atomic)
        let moved = Relayout.layOut(node, under: parent, in: library.root, dryRun: false)
        outcome.moves = moved.moves
        outcome.findings += moved.findings
        if moved.moves.isEmpty {
            _ = try Indexer.refresh(
                folder: row.folder,
                parent: row.parent.flatMap(ContainerID.init),
                in: library,
                index: index
            )
        } else if moved.paths.count != planned.paths.count {
            // A rename failed: the sidecar is what the moves that were made left.
            let now = try recording(moved, in: sidecar, written: written)
            outcome.sidecar = now
            outcome.digest = IndexedContainer.digest(of: now)
        }
        if !moved.moves.isEmpty {
            outcome.toFollow = MovedContainer(
                id: id,
                folder: row.folder,
                parent: row.parent.flatMap(ContainerID.init),
                moves: moved.moves,
                complete: moved.findings.isEmpty
            )
        }
        outcome.applied = true
        return outcome
    }

    /// The edit's document as a container, refused when it cannot be read, names another container
    /// than the route's, or comes with an artwork kind's attribution, which is the artwork route's.
    static func reading(
        _ document: String,
        as id: ContainerID,
        attributions: [Attribution]?
    ) throws -> Container {
        let container: Container
        do {
            container = try ContainerFile.container(from: Data(document.utf8))
        } catch {
            throw BadEdit(reason: "the container document cannot be read: \(error.localizedDescription)")
        }
        guard container.id == id else { throw BadEdit(reason: "the document describes \(container.id), not \(id)") }
        if let artwork = attributions?.first(where: { $0.subject.artworkKind != nil }) {
            throw BadEdit(reason: "\(artwork.subject) is artwork, whose attribution is the artwork route's")
        }
        return container
    }

    /// The sidecar with the container's own fields set, and, when the edit carries them, the
    /// attributions of those fields and the references it declines. The artwork's attributions stay as
    /// the artwork route left them.
    static func setting(
        _ container: Container,
        attributions: [Attribution]?,
        declined: [ExternalRef]?,
        in held: Data
    ) throws -> Data {
        var setting = try SidecarFile.data(settingContainer: container, in: held)
        if let attributions {
            let artwork = try SidecarFile.sidecar(from: held).attributions.filter { $0.subject.artworkKind != nil }
            setting = try SidecarFile.data(settingAttributions: attributions + artwork, in: setting)
        }
        if let declined {
            setting = try SidecarFile.data(settingDeclined: declined, in: setting)
        }
        return setting
    }

    /// The conflict of an edit based on another sidecar than the one held. A sidecar changed behind the
    /// index's back is read now, so the editor's next read finds the digest the conflict names.
    private static func conflict(
        _ row: IndexedContainer,
        held: Data,
        basedOn: String,
        in library: LibraryConfig,
        index: Index,
        rereading: Bool
    ) throws -> EditConflict {
        if rereading, held != row.document {
            _ = try Indexer.refresh(
                folder: row.folder,
                parent: row.parent.flatMap(ContainerID.init),
                in: library,
                index: index
            )
        }
        return EditConflict(reason: "the sidecar is now \(IndexedContainer.digest(of: held)), not \(basedOn)")
    }

    /// Whether the sidecar already holds the container's own fields, and the attributions and declined
    /// references an edit carries.
    static func holds(
        _ held: Data,
        _ container: Container,
        attributions: [Attribution]?,
        declined: [ExternalRef]?
    ) -> Bool {
        (try? setting(container, attributions: attributions, declined: declined, in: held)) == held
    }

    private static func located(_ finding: Finding, at path: String) -> Finding {
        var located = finding
        if located.path == nil { located.path = path }
        return located
    }

    /// The container as the layout sees it: its folder as it is with the sidecar as it will be, and
    /// the holder it is numbered in. Its children are laid out with it only when the edit changes
    /// their order, which is what their names are made from.
    private static func layout(
        of row: IndexedContainer,
        as sidecar: Sidecar,
        held: Data,
        in library: LibraryConfig,
        index: Index
    ) throws -> (LibraryNode, Relayout.Parent?) {
        let before = try SidecarFile.sidecar(from: held).container
        var children: [LibraryNode] = []
        if distinct(before.childContainerIDs) != distinct(sidecar.container.childContainerIDs) {
            for child in distinct(sidecar.container.childContainerIDs) {
                guard let folder = LibraryLayout.recordedFolder(of: child, in: sidecar),
                    let childSidecar = try index.sidecar(child, in: library.id)
                else { continue }
                let relative = "\(row.folder)/\(folder)"
                children.append(
                    LibraryNode(
                        folder: library.root.appendingPathComponent(relative, isDirectory: true),
                        relativeFolder: relative,
                        sidecar: childSidecar
                    )
                )
            }
        }
        let node = LibraryNode(
            folder: library.root.appendingPathComponent(row.folder, isDirectory: true),
            relativeFolder: row.folder,
            sidecar: sidecar,
            children: children
        )
        let parent = try row.parent.flatMap(ContainerID.init).flatMap { id -> Relayout.Parent? in
            guard let parentRow = try index.container(id, in: library.id),
                let parentSidecar = try index.sidecar(id, in: library.id)
            else { return nil }
            return Relayout.Parent(container: parentSidecar.container, folder: parentRow.folder)
        }
        return (node, parent)
    }

    private static func distinct(_ ids: [ContainerID]) -> [ContainerID] {
        var seen: Set<ContainerID> = []
        return ids.filter { seen.insert($0).inserted }
    }

    /// The sidecar's bytes with the new paths of the children that moved recorded, as the layout
    /// writes them; the written bytes when none of its children moved.
    private static func recording(_ outcome: RelayoutOutcome, in sidecar: Sidecar, written: Data) throws -> Data {
        var recorded = sidecar
        for child in sidecar.children.keys {
            if let path = outcome.paths[child] { recorded.children[child] = path }
        }
        guard recorded.children != sidecar.children else { return written }
        return try SidecarFile.data(for: recorded, updating: written)
    }

    /// What the silo finds in an edit: the validator's findings, and what it would take away that the
    /// library still names. A folder no longer named as the layout would name it is moved, not found.
    private static func findings(
        of sidecar: Sidecar,
        editing held: Data,
        to container: Container,
        in library: LibraryConfig,
        index: Index
    ) throws -> [Finding] {
        Validator.check(sidecar)
            + (try taken(from: SidecarFile.sidecar(from: held), by: container, in: library, index: index).map {
                Finding(.error, $0)
            })
    }

    /// What an edit would take away that the library still names: an item the document no longer
    /// declares, of which the library holds presentations or whose container it holds a sidecar for.
    /// What the validator finds of the result — a presentation naming an alternative that is gone, a
    /// track for a feature that is gone — it reports itself.
    private static func taken(
        from held: Sidecar,
        by container: Container,
        in library: LibraryConfig,
        index: Index
    ) throws -> [String] {
        let declared = Set((container.sequences.flatMap(\.items) + container.extras).compactMap { $0.id?.value })
        var reasons: [String] = []
        for entry in held.container.sequences.flatMap(\.items) + held.container.extras {
            guard let item = entry.id?.value, !declared.contains(item) else { continue }
            if !(held.presentations[item] ?? []).isEmpty {
                reasons.append("item \(item) has presentations in this library")
            }
            if let child = entry.childContainer, try index.container(child, in: library.id) != nil {
                reasons.append("item \(item) is a container this library holds")
            }
        }
        return reasons
    }
}
