// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import GRDB
import SmdKit
import SmdSidecar

/// The containers a walk no longer reaches: kept with their rows and marked, read, judged and forgotten.
/// `Attention.md`.
extension Index {
    // MARK: - Reading

    /// Whether the library's container is missing, and why.
    public func missing(_ id: ContainerID, in library: String) throws -> IndexedMissing? {
        try queue.read { db in try IndexedMissing.fetchOne(db, key: ["library": library, "id": id.value]) }
    }

    /// The library's missing containers.
    public func missing(in library: String) throws -> [IndexedMissing] {
        try queue.read { db in
            try IndexedMissing.filter(Column("library") == library).order(Column("id")).fetchAll(db)
        }
    }

    /// Where each of the library's containers is held, by id: what a walk judges against what it
    /// reached, without the sidecars' bytes.
    func places(in library: String) throws -> [IndexedPlace] {
        try queue.read { db in
            try IndexedPlace.fetchAll(
                db,
                sql: "SELECT id, folder, parent FROM container WHERE library = ? ORDER BY folder",
                arguments: [library]
            )
        }
    }

    // MARK: - Writing

    /// Holds again each missing container the store records for the library that the index does not
    /// hold, as it was last read: an index thrown away and rebuilt keeps what is missing. A record
    /// whose bytes no longer parse is left out, and kept.
    func restoreMissing(in library: String) throws {
        for record in missingStore.records(in: library) {
            guard let id = ContainerID(record.id), try container(id, in: library) == nil,
                let sidecar = try? SidecarFile.sidecar(from: record.document)
            else { continue }
            let folder =
                record.path == SidecarFile.fileName ? "" : String(record.path.dropLast(SidecarFile.fileName.count + 1))
            let entry = IndexEntry(
                sidecar: sidecar,
                document: record.document,
                library: library,
                folder: folder,
                parent: record.parent.flatMap(ContainerID.init),
                modified: nil,
                size: nil
            )
            try queue.write { db in
                guard try IndexedContainer.fetchOne(db, key: ["library": library, "id": record.id]) == nil else {
                    return
                }
                try entry.container.insert(db)
                for item in entry.items { try item.insert(db) }
                for presentation in entry.presentations { try presentation.insert(db) }
                for ref in entry.externalRefs { try ref.insert(db) }
                try IndexedMissing(
                    library: library,
                    id: record.id,
                    reason: record.reason.rawValue,
                    since: record.since,
                    path: record.path
                ).insert(db)
            }
        }
    }

    /// Applies a walk's judgement of the containers it did not reach: forgets these, and holds these as
    /// the library's missing containers in place of those it held, in one write. Then records the
    /// missing ones' last readings in the store.
    func judge(forgetting forgotten: [String], missing: [IndexedMissing], in library: String) throws {
        let records = try queue.write { db -> [MissingStore.Record] in
            for id in forgotten {
                try IndexedContainer.deleteOne(db, key: ["library": library, "id": id])
            }
            try IndexedMissing.filter(Column("library") == library).deleteAll(db)
            var records: [MissingStore.Record] = []
            for entry in missing {
                guard let row = try IndexedContainer.fetchOne(db, key: ["library": library, "id": entry.id]) else {
                    continue
                }
                try entry.insert(db)
                records.append(
                    MissingStore.Record(
                        library: library,
                        id: entry.id,
                        reason: MissingReason(rawValue: entry.reason) ?? .gone,
                        since: entry.since,
                        path: entry.path,
                        parent: row.parent,
                        document: row.document
                    )
                )
            }
            return records
        }
        try missingStore.replace(records, in: library)
    }

    /// Forgets a missing container of the library, and every container missing beneath it because it
    /// is: their rows and their records. A container beneath it that is not missing is kept. Answers
    /// the ids forgotten, or nil when the library holds no such container, and throws `ContainerNotMissing`
    /// for one it holds that is not missing.
    public func forgetMissing(_ id: ContainerID, in library: String) throws -> [String]? {
        let forgotten = try queue.write { db -> [String]? in
            guard try IndexedContainer.fetchOne(db, key: ["library": library, "id": id.value]) != nil else {
                return nil
            }
            guard try IndexedMissing.fetchOne(db, key: ["library": library, "id": id.value]) != nil else {
                throw ContainerNotMissing()
            }
            var forgotten: [String] = []
            var pending = [id.value]
            while let next = pending.popLast() {
                forgotten.append(next)
                pending += try String.fetchAll(
                    db,
                    sql: """
                        SELECT container.id FROM container JOIN missing
                        ON missing.library = container.library AND missing.id = container.id
                        WHERE container.library = ? AND container.parent = ?
                        """,
                    arguments: [library, next]
                )
            }
            for gone in forgotten { try IndexedContainer.deleteOne(db, key: ["library": library, "id": gone]) }
            return forgotten
        }
        if let forgotten { try missingStore.forget(Set(forgotten), in: library) }
        return forgotten
    }

    /// Forgets the records of sidecars at these paths, keeping the containers they described: a walk
    /// that no longer reaches a sidecar judges its container, and does not remove it.
    func forgetRecords(ofSidecarsAt paths: [String], in library: String) throws {
        try queue.write { db in
            for path in paths {
                try IndexedSidecar.filter(Column("library") == library && Column("path") == path).deleteAll(db)
            }
        }
    }
}
