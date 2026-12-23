// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloKit
import SiloLibrary
import SmdKit
import SmdSidecar

/// A library the silo serves: a name, and the folder it is.
public struct LibraryConfig: Hashable, Sendable, Codable {
    public var id: String
    public var root: URL
    /// The library's standard: the ruleset an application to one of its bindings takes when it
    /// names none. Nil for a library with no standard.
    public var ruleset: String?

    public init(id: String, root: URL, ruleset: String? = nil) {
        self.id = id
        self.root = root
        self.ruleset = ruleset
    }
}

/// What a scan did.
public struct ScanReport: Hashable, Sendable {
    public var read: Int = 0
    public var unchanged: Int = 0
    /// The containers the walk forgot: those whose last path now holds another container's sidecar.
    public var removed: Int = 0
    /// The containers this walk first judged missing.
    public var missing: Int = 0
    /// The containers missing before this walk that it reached.
    public var found: Int = 0
    public var findings: [Finding] = []

    public init() {}
}

/// Why a walk was not applied: the library is unavailable, and the index keeps what it holds for it.
public enum LibraryUnavailable: Error, Hashable, Sendable, CustomStringConvertible {
    /// The library's folder does not exist.
    case missing
    /// The folder holds no container at its top level, where the index holds some: an unmounted
    /// Linux mount point is an empty folder, and applying the walk would forget the whole library.
    case empty

    public var description: String {
        switch self {
        case .missing: "its folder does not exist"
        case .empty: "its folder holds no container, where the index holds some"
        }
    }
}

/// Brings the index up to date with a library. The walk is `LibraryWalker`'s, from the top-level
/// folders down each sidecar's `smd` paths, with one difference: a sidecar whose modification
/// time and size are what the index recorded is not read again, and its children are taken from
/// the index instead. A placement re-reads one container by calling this on its folder.
public enum Indexer {
    /// Walks the library and applies what it found, or throws `LibraryUnavailable` having changed
    /// nothing: a folder that is missing, or that holds no container where the index holds some, is
    /// far more often a drive not yet mounted than a library emptied.
    public static func scan(
        _ library: LibraryConfig,
        into index: Index,
        today: CalendarDate = .today
    ) throws -> ScanReport {
        guard folderExists(library) else {
            throw LibraryUnavailable.missing
        }
        // The index is derived from the sidecars and from the records of what is missing: an index
        // rebuilt holds a missing container again before the walk judges it.
        try index.restoreMissing(in: library.id)
        // Taken before the walk: a read of a missing container's sidecar replaces its rows, and its mark
        // with them.
        let missingBefore = Dictionary(uniqueKeysWithValues: try index.missing(in: library.id).map { ($0.id, $0) })
        let known = Dictionary(uniqueKeysWithValues: try index.sidecars(in: library.id).map { ($0.path, $0) })
        var walk = Walk(library: library, index: index, known: known, today: today)

        let folders = try FileManager.default.contentsOfDirectory(
            at: library.root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        .filter { folder in
            (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                && FileManager.default.fileExists(atPath: folder.appendingPathComponent(SidecarFile.fileName).path)
        }
        let holdsNone = try known.isEmpty && index.places(in: library.id).isEmpty
        guard !folders.isEmpty || holdsNone else { throw LibraryUnavailable.empty }
        for folder in folders.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            try visit(folder: folder.lastPathComponent, parent: nil, expecting: nil, walk: &walk)
        }
        var report = walk.report
        let reached = walk.reached

        try index.forgetRecords(ofSidecarsAt: Array(Set(known.keys).subtracting(reached)), in: library.id)
        try judge(library, in: index, found: walk.found, missingBefore: missingBefore, report: &report)

        reportUnreferenced(in: library, reached: reached, found: walk.found, report: &report)
        return report
    }

    /// Warns of each sidecar on disk that the walk did not reach, and gives each finding on a sidecar it
    /// reached the container that sidecar holds.
    private static func reportUnreferenced(
        in library: LibraryConfig,
        reached: Set<String>,
        found: [ContainerID: String],
        report: inout ScanReport
    ) {
        // Sorted, as the walker sorts them: the enumerator's order is the filesystem's.
        var unreferenced: [String] = []
        if let enumerator = FileManager.default.enumerator(
            at: library.root,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator where url.lastPathComponent == SidecarFile.fileName {
                let relative = relativePath(of: url, in: library.root)
                if !reached.contains(relative) { unreferenced.append(relative) }
            }
        }
        for relative in unreferenced.sorted() {
            report.findings.append(
                Finding(
                    .warning,
                    kind: .unreferenced,
                    path: relative,
                    container: containerID(ofSidecarAt: relative, in: library)?.value,
                    "a sidecar nothing references"
                )
            )
        }
        nameContainers(in: &report, found: found)
    }

    /// Gives each finding on a sidecar that was reached the container that sidecar holds.
    private static func nameContainers(in report: inout ScanReport, found: [ContainerID: String]) {
        let held = Dictionary(found.map { ("\($0.value)/\(SidecarFile.fileName)", $0.key.value) }) { first, _ in
            first
        }
        for position in report.findings.indices where report.findings[position].container == nil {
            if let path = report.findings[position].path { report.findings[position].container = held[path] }
        }
    }

    /// Whether the library's folder is there, as a folder. Asked of the filesystem each time, since a
    /// URL's resource values are cached and a drive comes and goes.
    public static func folderExists(_ library: LibraryConfig) -> Bool {
        isFolder(atPath: library.root.path) == true
    }

    /// Whether something is at `path` and is a folder, following links: nil when nothing is there.
    public static func isFolder(atPath path: String) -> Bool? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return nil }
        return isDirectory.boolValue
    }

    /// Re-reads one container's sidecar, after a placement wrote it or a request found one of its
    /// files gone. The container must already be reachable, or the next full scan will find it; a
    /// sidecar that is no longer there is left for the walk to judge missing, and nothing is read.
    public static func refresh(
        folder: String,
        parent: ContainerID?,
        in library: LibraryConfig,
        index: Index
    ) throws -> ScanReport {
        var report = ScanReport()
        let path = "\(folder)/\(SidecarFile.fileName)"
        guard FileManager.default.fileExists(atPath: library.root.appendingPathComponent(path).path) else {
            return report
        }
        var walk = Walk(library: library, index: index, known: [:], descend: false, report: report)
        try visit(folder: folder, parent: parent, expecting: nil, walk: &walk)
        return walk.report
    }

    /// One walk's settings, and what it has gathered so far.
    private struct Walk {
        let library: LibraryConfig
        let index: Index
        /// The sidecars the index held before the walk, by path.
        let known: [String: IndexedSidecar]
        /// Whether to go on to each sidecar's children; a refresh reads one sidecar alone.
        var descend = true
        /// The folder whose contents the silo moved, when the walk is of them alone: a container the
        /// index holds outside it is held elsewhere, and one it holds within it has only moved.
        var movedFrom: String?
        var reached: Set<String> = []
        var found: [ContainerID: String] = [:]
        var report = ScanReport()
        /// The day the attributions' ages are reckoned on.
        var today = CalendarDate.today
    }

    /// A sidecar's modification time and size, as the index records them to tell it is unchanged.
    private struct SidecarStamp {
        var modified: Date?
        var size: Int?
    }

    /// The container a visited sidecar describes, the paths of its children's sidecars, and its
    /// attributions, which say which artwork kinds the folder should hold.
    private struct VisitedSidecar {
        var id: ContainerID
        var children: [ContainerID: String]
        var attributions: [Attribution] = []
    }

    private static func visit(
        folder: String,
        parent: ContainerID?,
        expecting: ContainerID?,
        walk: inout Walk
    ) throws {
        let path = "\(folder)/\(SidecarFile.fileName)"
        guard walk.reached.insert(path).inserted else { return }
        let url = walk.library.root.appendingPathComponent(path)
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let stamp = SidecarStamp(
            modified: attributes?[.modificationDate] as? Date,
            size: (attributes?[.size] as? NSNumber)?.intValue
        )

        let visited: VisitedSidecar
        if let unchanged = try unchangedSidecar(folder: folder, parent: parent, stamp: stamp, walk: &walk) {
            visited = unchanged
        } else {
            guard
                let read = try readSidecar(
                    folder: folder,
                    parent: parent,
                    expecting: expecting,
                    stamp: stamp,
                    walk: &walk
                )
            else { return }
            visited = read
        }

        walk.report.findings += Artwork.findings(
            in: walk.library.root.appendingPathComponent(folder, isDirectory: true),
            sidecar: path,
            attributions: visited.attributions
        )
        walk.report.findings += AttributionAge.findings(visited.attributions, sidecar: path, today: walk.today)

        guard walk.descend else { return }
        try visitChildren(of: visited, folder: folder, walk: &walk)
    }

    /// The sidecar as the index holds it, when its time and size are what the index recorded and the
    /// index holds its container at this folder, not yet reached by the walk. Its children are taken
    /// from the index.
    private static func unchangedSidecar(
        folder: String,
        parent: ContainerID?,
        stamp: SidecarStamp,
        walk: inout Walk
    ) throws -> VisitedSidecar? {
        let path = "\(folder)/\(SidecarFile.fileName)"
        let library = walk.library
        let index = walk.index
        guard let recorded = walk.known[path], recorded.modified == stamp.modified?.timeIntervalSince1970,
            recorded.size == stamp.size,
            let container = try index.container(ContainerID(recorded.container)!, in: library.id),
            container.folder == folder,
            walk.found[container.containerID] == nil
        else { return nil }
        walk.report.unchanged += 1
        let id = container.containerID
        walk.found[id] = folder
        // The children its own items name, as its sidecar names them: a container kept beneath it as
        // missing, which it no longer names, is not reached through it.
        let named = Set(try index.items(of: id, in: library.id).compactMap(\.childContainer))
        let children = Dictionary(
            uniqueKeysWithValues: try index.children(of: id, in: library.id).filter { named.contains($0.id) }.map {
                ($0.containerID, "\($0.folder.dropFirst(folder.count + 1))/\(SidecarFile.fileName)")
            }
        )
        if container.parent != parent?.value { try index.setParent(parent, of: id, in: library.id) }
        if let finding = LibraryLayout.folderFinding(
            folder: folder,
            displayTitle: container.displayTitle,
            id: id,
            position: try position(of: id, under: parent, in: library.id, index: index)
        ) {
            walk.report.findings.append(finding)
        }
        // An unchanged sidecar is not parsed again, unless it attributes something whose file the
        // walk has to look for.
        let attributions =
            container.document.range(of: Data("<attribution".utf8)) == nil
            ? [] : (try? SidecarFile.sidecar(from: container.document).attributions) ?? []
        return VisitedSidecar(id: id, children: children, attributions: attributions)
    }

    /// Reads the sidecar and stores what it holds, or nil having reported why it was not: it is
    /// unreadable, describes another container than its parent expects, or describes one the
    /// library already holds elsewhere.
    private static func readSidecar(
        folder: String,
        parent: ContainerID?,
        expecting: ContainerID?,
        stamp: SidecarStamp,
        walk: inout Walk
    ) throws -> VisitedSidecar? {
        let path = "\(folder)/\(SidecarFile.fileName)"
        let library = walk.library
        let index = walk.index
        let document: Data
        let sidecar: Sidecar
        do {
            document = try Data(contentsOf: library.root.appendingPathComponent(path))
            sidecar = try SidecarFile.sidecar(from: document)
        } catch {
            walk.report.findings.append(
                Finding(.error, kind: .unreadable, path: path, "unreadable: \(error.localizedDescription)")
            )
            return nil
        }
        if let expecting, sidecar.container.id != expecting {
            walk.report.findings.append(
                Finding(
                    .error,
                    kind: .unexpectedChild,
                    path: path,
                    container: sidecar.container.id.value,
                    "describes \(sidecar.container.id) where its parent expects \(expecting)"
                )
            )
            return nil
        }
        // A library holds a container once. The walk keeps the first sidecar it reaches for it and
        // reports any other; a refresh, which walks nothing, keeps the one the index holds while
        // that one is still there.
        let id = sidecar.container.id
        if let first = try walk.found[id]
            ?? (walk.descend && walk.movedFrom == nil
                ? nil : heldElsewhere(id, than: folder, movedFrom: walk.movedFrom, in: library, index: index))
        {
            walk.report.findings.append(
                Finding(
                    .error,
                    kind: .filedTwice,
                    path: path,
                    container: id.value,
                    "container \(id) is already at \"\(first)\""
                )
            )
            try index.remove(sidecarsAt: [path], in: library.id)
            return nil
        }
        walk.found[id] = folder
        if let finding = LibraryLayout.folderFinding(
            folder: folder,
            displayTitle: sidecar.container.displayTitle,
            id: id,
            position: try position(of: id, under: parent, in: library.id, index: index)
        ) {
            walk.report.findings.append(finding)
        }
        let entry = IndexEntry(
            sidecar: sidecar,
            document: document,
            library: library.id,
            folder: folder,
            parent: parent,
            modified: stamp.modified,
            size: stamp.size
        )
        walk.report.findings += entry.findings.map {
            Finding($0.severity, kind: .invalid, path: path, container: id.value, $0.text)
        }
        try index.store(entry)
        walk.report.read += 1
        return VisitedSidecar(id: id, children: sidecar.children, attributions: sidecar.attributions)
    }

    /// Visits each child the sidecar points at, in the order of their paths, reporting any that is
    /// not a sidecar inside this folder or is not there.
    private static func visitChildren(of visited: VisitedSidecar, folder: String, walk: inout Walk) throws {
        let path = "\(folder)/\(SidecarFile.fileName)"
        for (child, childPath) in visited.children.sorted(by: { $0.value < $1.value }) {
            guard LibraryLayout.isInside(childPath), childPath.hasSuffix("/\(SidecarFile.fileName)") else {
                walk.report.findings.append(
                    Finding(
                        .error,
                        kind: .childEscapes,
                        path: path,
                        container: visited.id.value,
                        "child \(child) is at \"\(childPath)\", which is not a sidecar inside this folder"
                    )
                )
                continue
            }
            let childFolder = "\(folder)/\(childPath.dropLast(SidecarFile.fileName.count + 1))"
            guard
                FileManager.default.fileExists(
                    atPath: walk.library.root.appendingPathComponent("\(childFolder)/\(SidecarFile.fileName)").path
                )
            else {
                walk.report.findings.append(
                    Finding(
                        .error,
                        kind: .childNotThere,
                        path: path,
                        container: visited.id.value,
                        "child \(child) is at \"\(childPath)\", which does not exist"
                    )
                )
                continue
            }
            try visit(folder: childFolder, parent: visited.id, expecting: child, walk: &walk)
        }
    }

    /// The folder of the library's sidecar for the container, when the index holds it at a folder other
    /// than this one and that sidecar is still there. A folder within the one things moved from is not
    /// elsewhere: what is there now may be another container that has taken its place.
    private static func heldElsewhere(
        _ id: ContainerID,
        than folder: String,
        movedFrom: String?,
        in library: LibraryConfig,
        index: Index
    ) throws -> String? {
        guard let row = try index.container(id, in: library.id), row.folder != folder,
            movedFrom.map({ row.folder != $0 && !row.folder.hasPrefix($0 + "/") }) ?? true,
            FileManager.default.fileExists(
                atPath: library.root.appendingPathComponent("\(row.folder)/\(SidecarFile.fileName)").path
            )
        else { return nil }
        return row.folder
    }

    /// The container's place among its parent's children, as the index holds the parent: nil for a
    /// root, or for a parent the index does not hold or that does not name it.
    public static func position(
        of id: ContainerID,
        under parent: ContainerID?,
        in library: String,
        index: Index
    ) throws -> LibraryLayout.Position? {
        guard let parent else { return nil }
        let children = try index.items(of: parent, in: library).compactMap {
            $0.childContainer.flatMap(ContainerID.init)
        }
        return LibraryLayout.Position(of: id, among: children)
    }

    private static func relativePath(of url: URL, in root: URL) -> String {
        let rootPath = root.resolvingSymlinksInPath().path
        let path = url.resolvingSymlinksInPath().path
        guard path.hasPrefix(rootPath + "/") else { return path }
        return String(path.dropFirst(rootPath.count + 1))
    }
}

// MARK: - Following a move

extension Indexer {
    /// Reads a container the silo moved, or whose children it moved, and everything beneath it, where
    /// they are now, and its parent when its own folder moved, whose sidecar records the new path.
    /// Nothing else in the library is looked at, and nothing is judged missing, which is a walk's to do.
    /// `folder` is where the container was, and the report is of the container and what is beneath it.
    public static func follow(
        _ moves: [FolderMove],
        of id: ContainerID,
        from folder: String,
        parent: ContainerID?,
        in library: LibraryConfig,
        index: Index
    ) throws -> ScanReport {
        let now = moves.first { $0.from == folder }?.to ?? folder
        // The parent first, so that the container is placed among its children as they are now.
        if now != folder, let parent, let row = try index.container(parent, in: library.id) {
            _ = try refresh(
                folder: row.folder,
                parent: row.parent.flatMap(ContainerID.init),
                in: library,
                index: index
            )
        }
        let recorded = try index.sidecars(in: library.id, within: folder)
        var known = Dictionary(uniqueKeysWithValues: recorded.map { ($0.path, $0) })
        // Its own sidecar was written, so it is read whatever its time and size say.
        known["\(folder)/\(SidecarFile.fileName)"] = nil
        var walk = Walk(library: library, index: index, known: known, movedFrom: folder)
        try visit(folder: now, parent: parent, expecting: id, walk: &walk)
        try index.forgetRecords(
            ofSidecarsAt: Array(Set(recorded.map(\.path)).subtracting(walk.reached)),
            in: library.id
        )
        nameContainers(in: &walk.report, found: walk.found)
        return walk.report
    }
}
