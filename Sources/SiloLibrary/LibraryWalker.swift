// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloKit
import SmdKit
import SmdSidecar

/// Something a walk or a check noticed. An error is a fact a client would be misled by; a warning
/// is one a person should know. Neither is resolved by whoever found it.
public struct Finding: Hashable, Sendable, Codable, CustomStringConvertible {
    public enum Severity: String, Hashable, Sendable, Codable {
        case error, warning
    }

    /// What a walk's finding is, from a fixed list, so that a reader can count findings and offer what
    /// settles each without reading its words. A kind is added when the walk gains a finding, and never
    /// reused.
    public enum Kind: String, Hashable, Sendable, Codable, CaseIterable {
        /// A sidecar that cannot be read.
        case unreadable
        /// A sidecar on disk that nothing references.
        case unreferenced
        /// A sidecar describing another container than its parent expects.
        case unexpectedChild
        /// A child whose path is not a sidecar inside its parent's folder.
        case childEscapes
        /// A child whose sidecar is not where its parent says.
        case childNotThere
        /// A second sidecar for a container the library holds already.
        case filedTwice
        /// A folder whose name is not the one the layout would give it.
        case layoutName
        /// Content kept longer than its provider's terms allow.
        case attributionExpired
        /// Artwork in two formats, or attributed with no file.
        case artwork
        /// A sidecar whose contents are wrong in themselves, such as two presentations of one item
        /// with the same alternative and profile.
        case invalid
        /// A walk that was not applied, its library unavailable.
        case notApplied
    }

    public var severity: Severity
    /// What the finding is, when it is a walk's: nil for one a placement or a check makes.
    public var kind: Kind?
    /// The sidecar or file the finding is about, relative to the library root, when it is about one.
    public var path: String?
    /// The container the finding is about, when the walk knows it.
    public var container: String?
    public var text: String

    public init(
        _ severity: Severity,
        kind: Kind? = nil,
        path: String? = nil,
        container: String? = nil,
        _ text: String
    ) {
        self.severity = severity
        self.kind = kind
        self.path = path
        self.container = container
        self.text = text
    }

    public var description: String {
        "\(severity.rawValue): \(path.map { "\($0): " } ?? "")\(text)"
    }
}

/// One container's folder as the walk found it.
public struct LibraryNode: Sendable {
    public var folder: URL
    /// The folder relative to the library root, `""` for a root's own.
    public var relativeFolder: String
    public var sidecar: Sidecar
    public var children: [LibraryNode]
    /// The sidecar file's modification time and size: what an index remembers to know whether
    /// to read it again.
    public var modified: Date?
    public var size: Int?

    public var sidecarURL: URL { folder.appendingPathComponent(LibraryLayout.sidecarFileName) }
    public var relativeSidecar: String {
        relativeFolder.isEmpty ? LibraryLayout.sidecarFileName : "\(relativeFolder)/\(LibraryLayout.sidecarFileName)"
    }

    public init(
        folder: URL,
        relativeFolder: String,
        sidecar: Sidecar,
        children: [LibraryNode] = [],
        modified: Date? = nil,
        size: Int? = nil
    ) {
        self.folder = folder
        self.relativeFolder = relativeFolder
        self.sidecar = sidecar
        self.children = children
        self.modified = modified
        self.size = size
    }

    /// This node and every node under it, parents first.
    public var flattened: [LibraryNode] {
        [self] + children.flatMap(\.flattened)
    }
}

public struct LibraryTree: Sendable {
    public var root: URL
    public var roots: [LibraryNode]
    public var findings: [Finding]

    public var nodes: [LibraryNode] { roots.flatMap(\.flattened) }

    public func node(for id: ContainerID) -> LibraryNode? {
        nodes.first { $0.sidecar.container.id == id }
    }
}

/// Finds every container in a library: the top-level folders holding a sidecar are the roots, and
/// each sidecar's `smd` paths lead to its children. A sidecar the walk never reaches is a warning,
/// because reachability is what keeps an abandoned draft from changing what a client renders.
public enum LibraryWalker {
    /// The library's tree as it stands, its attributions' ages reckoned on `today`.
    public static func walk(_ root: URL, today: CalendarDate = .today) -> LibraryTree {
        var findings: [Finding] = []
        var reached: Set<String> = []
        var found: [ContainerID: String] = [:]
        var roots: [LibraryNode] = []

        let folders =
            (try? FileManager.default.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
        for folder in folders.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            let sidecar = folder.appendingPathComponent(LibraryLayout.sidecarFileName)
            guard FileManager.default.fileExists(atPath: sidecar.path) else { continue }
            if let node = read(
                folder: folder,
                relativeFolder: folder.lastPathComponent,
                expecting: nil,
                reached: &reached,
                found: &found,
                findings: &findings
            ) {
                roots.append(node)
            }
        }

        for node in roots.flatMap(\.flattened) {
            findings += AttributionAge.findings(node.sidecar.attributions, sidecar: node.relativeSidecar, today: today)
        }

        // The enumerator's order is the filesystem's, which differs between platforms; the
        // findings are sorted so a report reads the same everywhere.
        var unreferenced: [String] = []
        if let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator where url.lastPathComponent == LibraryLayout.sidecarFileName {
                let relative = relativePath(of: url, in: root)
                if !reached.contains(relative) { unreferenced.append(relative) }
            }
        }
        for relative in unreferenced.sorted() {
            findings.append(Finding(.warning, path: relative, "a sidecar nothing references"))
        }
        return LibraryTree(root: root, roots: roots, findings: findings)
    }

    private static func read(
        folder: URL,
        relativeFolder: String,
        expecting: ContainerID?,
        position: LibraryLayout.Position? = nil,
        reached: inout Set<String>,
        found: inout [ContainerID: String],
        findings: inout [Finding]
    ) -> LibraryNode? {
        let url = folder.appendingPathComponent(LibraryLayout.sidecarFileName)
        let relative = "\(relativeFolder)/\(LibraryLayout.sidecarFileName)"
        reached.insert(relative)
        guard let sidecar = load(url, relative: relative, expecting: expecting, findings: &findings) else { return nil }
        // A library holds a container once: the first sidecar reached for it is the one walked, and
        // which of the two is right is not the walk's to decide.
        if let first = found[sidecar.container.id] {
            findings.append(
                Finding(.error, path: relative, "container \(sidecar.container.id) is already at \"\(first)\"")
            )
            return nil
        }
        found[sidecar.container.id] = relativeFolder
        if let finding = LibraryLayout.folderFinding(
            folder: relativeFolder,
            displayTitle: sidecar.container.displayTitle,
            id: sidecar.container.id,
            position: position
        ) {
            findings.append(finding)
        }
        findings += Artwork.findings(in: folder, sidecar: relative, attributions: sidecar.attributions)
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        var node = LibraryNode(
            folder: folder,
            relativeFolder: relativeFolder,
            sidecar: sidecar,
            modified: attributes?[.modificationDate] as? Date,
            size: (attributes?[.size] as? NSNumber)?.intValue
        )
        checkAllRules(of: sidecar, in: folder, sidecar: relative, findings: &findings)
        for (child, path) in sidecar.children.sorted(by: { $0.value < $1.value }) {
            guard LibraryLayout.isInside(path), path.hasSuffix("/\(LibraryLayout.sidecarFileName)") else {
                findings.append(
                    Finding(
                        .error,
                        path: relative,
                        "child \(child) is at \"\(path)\", which is not a sidecar inside this folder"
                    )
                )
                continue
            }
            let childFolder = folder.appendingPathComponent(
                String(path.dropLast(LibraryLayout.sidecarFileName.count + 1))
            )
            let childRelative = "\(relativeFolder)/\(String(path.dropLast(LibraryLayout.sidecarFileName.count + 1)))"
            guard
                FileManager.default.fileExists(
                    atPath: childFolder.appendingPathComponent(LibraryLayout.sidecarFileName).path
                )
            else {
                findings.append(
                    Finding(.error, path: relative, "child \(child) is at \"\(path)\", which does not exist")
                )
                continue
            }
            if let childNode = read(
                folder: childFolder,
                relativeFolder: childRelative,
                expecting: child,
                position: LibraryLayout.Position(of: child, in: sidecar.container),
                reached: &reached,
                found: &found,
                findings: &findings
            ) {
                node.children.append(childNode)
            }
        }
        return node
    }

    /// Reads the sidecar, or nil having reported why not: it is unreadable, or describes another
    /// container than its parent expects.
    private static func load(
        _ url: URL,
        relative: String,
        expecting: ContainerID?,
        findings: inout [Finding]
    ) -> Sidecar? {
        let sidecar: Sidecar
        do {
            sidecar = try SidecarFile.sidecar(from: Data(contentsOf: url))
        } catch {
            findings.append(Finding(.error, path: relative, "unreadable: \(error.localizedDescription)"))
            return nil
        }
        if let expecting, sidecar.container.id != expecting {
            findings.append(
                Finding(
                    .error,
                    path: relative,
                    "describes \(sidecar.container.id) where its parent expects \(expecting)"
                )
            )
            return nil
        }
        return sidecar
    }

    /// The container's own rules and each binding's, checked; and a warning for a binding's rules
    /// that no presentation of the item names.
    private static func checkAllRules(
        of sidecar: Sidecar,
        in folder: URL,
        sidecar relative: String,
        findings: inout [Finding]
    ) {
        if let rules = sidecar.rules {
            checkRules(rules, in: folder, sidecar: relative, findings: &findings)
        }
        for (item, bindings) in sidecar.bindingRules.sorted(by: { $0.key < $1.key }) {
            for binding in bindings {
                checkRules(
                    binding.rules,
                    in: folder,
                    sidecar: relative,
                    of: "binding \(binding.binding)",
                    findings: &findings
                )
                if !(sidecar.presentations[item]?.contains { $0.source?.binding == binding.binding } ?? false) {
                    findings.append(
                        Finding(
                            .warning,
                            path: relative,
                            "rules for binding \(binding.binding), which no presentation of \(item) names"
                        )
                    )
                }
            }
        }
    }

    /// A container's rules in force: inside its folder, there, and rules the reader takes. Each is
    /// an error, since an application through them would be refused.
    private static func checkRules(
        _ rules: SidecarRules,
        in folder: URL,
        sidecar relative: String,
        of owner: String? = nil,
        findings: inout [Finding]
    ) {
        let whose = owner.map { "\($0): " } ?? ""
        guard LibraryLayout.isInside(rules.activeFile) else {
            findings.append(
                Finding(
                    .error,
                    path: relative,
                    "\(whose)rules are at \"\(rules.path)\", which is not inside this folder"
                )
            )
            return
        }
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(rules.activeFile)) else {
            findings.append(
                Finding(.error, path: relative, "\(whose)rules version \(rules.activeVersion) is not there")
            )
            return
        }
        do {
            _ = try RulesetFile.layerRules(from: data)
        } catch {
            findings.append(Finding(.error, path: relative, "\(whose)rules version \(rules.activeVersion): \(error)"))
        }
    }

    /// A path under the root, relative to it. Textual first, because a placement names folders
    /// it is about to create and standardising resolves `/private` away only for a path that
    /// exists; then with symlinks resolved on both sides, because a directory enumerator hands
    /// back the resolved form of a root that was given as the link.
    public static func relativePath(of url: URL, in root: URL) -> String {
        if let relative = relative(url.path, under: root.path) { return relative }
        if let relative = relative(url.resolvingSymlinksInPath().path, under: root.resolvingSymlinksInPath().path) {
            return relative
        }
        return url.path
    }

    private static func relative(_ path: String, under root: String) -> String? {
        var rootPath = root
        while rootPath.hasSuffix("/") && rootPath.count > 1 { rootPath.removeLast() }
        guard path.hasPrefix(rootPath + "/") else { return nil }
        return String(path.dropFirst(rootPath.count + 1))
    }
}
