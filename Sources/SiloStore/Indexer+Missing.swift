// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SmdKit
import SmdSidecar

/// What a walk makes of the containers it did not reach. `Attention.md`.
extension Indexer {
    /// Judges each container the index holds for the library that the walk did not reach, by its id.
    /// One whose last path holds a sidecar naming another container is forgotten, as a read of that
    /// sidecar forgets it. Every other is missing: `unreached` when a container above it is missing or
    /// its sidecar is still there, and `gone` when it is not. Kept, never removed: the operator forgets
    /// a missing container. `Attention.md`.
    static func judge(
        _ library: LibraryConfig,
        in index: Index,
        found: [ContainerID: String],
        missingBefore before: [String: IndexedMissing],
        report: inout ScanReport
    ) throws {
        let reached = Set(found.keys.map(\.value))
        let reachedAt = Dictionary(found.map { ($0.value, $0.key.value) }) { first, _ in first }
        report.found = before.keys.filter(reached.contains).count

        var forgotten: [String] = []
        var unreachedPlaces: [String: IndexedPlace] = [:]
        for place in try index.places(in: library.id) where !reached.contains(place.id) {
            let path = sidecarPath(of: place.folder)
            if let other = reachedAt[place.folder], other != place.id {
                forgotten.append(place.id)
            } else if FileManager.default.fileExists(atPath: library.root.appendingPathComponent(path).path),
                let other = containerID(ofSidecarAt: path, in: library), other.value != place.id
            {
                forgotten.append(place.id)
            } else {
                unreachedPlaces[place.id] = place
            }
        }
        let now = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down))
        let missing = unreachedPlaces.values.sorted { $0.folder < $1.folder }.map { place in
            let path = sidecarPath(of: place.folder)
            let above = place.parent.map { unreachedPlaces[$0] != nil } ?? false
            let there = FileManager.default.fileExists(atPath: library.root.appendingPathComponent(path).path)
            return IndexedMissing(
                library: library.id,
                id: place.id,
                reason: (above || there ? MissingReason.unreached : .gone).rawValue,
                since: before[place.id]?.since ?? now,
                path: path
            )
        }
        report.removed += forgotten.count
        report.missing = missing.filter { before[$0.id] == nil }.count
        try index.judge(forgetting: forgotten, missing: missing, in: library.id)
    }

    static func sidecarPath(of folder: String) -> String {
        folder.isEmpty ? SidecarFile.fileName : "\(folder)/\(SidecarFile.fileName)"
    }

    /// The container a sidecar on disk names, or nil when it cannot be read.
    static func containerID(ofSidecarAt path: String, in library: LibraryConfig) -> ContainerID? {
        (try? Data(contentsOf: library.root.appendingPathComponent(path)))
            .flatMap { try? SidecarFile.sidecar(from: $0) }?.container.id
    }
}
