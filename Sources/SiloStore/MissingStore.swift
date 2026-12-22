// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import Synchronization

/// Why a container a walk no longer reaches is missing.
public enum MissingReason: String, Hashable, Sendable, Codable {
    /// No sidecar is at the path it was last read from, and the container above it is not missing.
    case gone
    /// It is missing because a container above it is, or its sidecar is there and nothing the walk
    /// reached names it.
    case unreached
}

/// The last reading of each container a walk judged missing, kept in one file, `missing.json` in the
/// state directory, written whole and atomically. The index is derived from the sidecars and from
/// this, so a missing container is held again when the index is thrown away and rebuilt: what the
/// walk cannot find any more is forgotten only when the operator forgets it. `Attention.md`.
public final class MissingStore: Sendable {
    /// One missing container, as the library last read it.
    public struct Record: Hashable, Sendable, Codable {
        public var library: String
        public var id: String
        public var reason: MissingReason
        /// When a walk first missed it, to the second.
        public var since: Date
        /// Its sidecar, relative to the library root, as it was last read.
        public var path: String
        public var parent: String?
        /// The sidecar's bytes as they were last read.
        public var document: Data

        public init(
            library: String,
            id: String,
            reason: MissingReason,
            since: Date,
            path: String,
            parent: String?,
            document: Data
        ) {
            self.library = library
            self.id = id
            self.reason = reason
            self.since = since
            self.path = path
            self.parent = parent
            self.document = document
        }
    }

    public let file: URL?
    private let held: Mutex<[Record]>

    public init(file: URL) throws {
        self.file = file
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        held = Mutex((try? Data(contentsOf: file)).flatMap { try? decoder.decode([Record].self, from: $0) } ?? [])
    }

    /// In memory only, for tests and for an index kept in memory.
    public init() {
        file = nil
        held = Mutex([])
    }

    /// The library's missing containers, by id.
    public func records(in library: String) -> [Record] {
        held.withLock { $0.filter { $0.library == library }.sorted { $0.id < $1.id } }
    }

    /// Holds these as the library's missing containers, in place of those it held, writing the file
    /// only when that changes something.
    public func replace(_ records: [Record], in library: String) throws {
        try held.withLock { held in
            let kept = held.filter { $0.library != library } + records.sorted { $0.id < $1.id }
            guard Set(kept) != Set(held) else { return }
            try write(kept)
            held = kept
        }
    }

    /// Forgets these of the library's missing containers.
    public func forget(_ ids: Set<String>, in library: String) throws {
        try held.withLock { held in
            let kept = held.filter { !($0.library == library && ids.contains($0.id)) }
            guard kept.count != held.count else { return }
            try write(kept)
            held = kept
        }
    }

    /// Forgets every missing container of a library: a library removed is no longer served.
    public func forget(library: String) throws {
        try held.withLock { held in
            let kept = held.filter { $0.library != library }
            guard kept.count != held.count else { return }
            try write(kept)
            held = kept
        }
    }

    private func write(_ records: [Record]) throws {
        guard let file else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(records).write(to: file, options: .atomic)
    }
}
