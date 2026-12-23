// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import Logging
import ServiceLifecycle
import SiloLibrary
import SiloStore
import SmdKit
import Wire
import WireMVC

/// A copy of every library's artwork on the silo's own disk, which the artwork route serves: a library
/// on drives that spin down when idle would otherwise keep a request for a poster waiting while they
/// spin up, seconds for an image that is read in milliseconds.
///
/// A copy is named for what the library's file is: its size, its modification time and its file
/// number. A request asks the library's file what it is now, which its metadata answers without
/// waking the drives, and is served the copy made from the file as it is, so a copy never outlives a
/// change to its file, whatever made the change. One there is no copy of yet is copied then. A pass
/// at start and every five minutes copies what the libraries hold before anyone asks for it, and
/// removes copies of files changed or gone, of containers the index no longer holds and of libraries
/// the silo no longer serves. An unavailable library is passed over with its copies kept, since its
/// drive is more often not yet mounted than emptied.
@Singleton
@BackgroundService
package struct ArtworkMirror: Service, Sendable {
    /// Where the copies are: a folder per library, then one per container, named by its id.
    package let folder: URL
    private let libraries: Libraries
    private let index: Index
    private let interval: Duration
    private let logger = Logger(label: "silo.artwork")

    /// How long a copy being written is left before a pass takes it for one abandoned.
    static let abandoned: TimeInterval = 60 * 60

    @Inject
    package init(config: SiloConfig, libraries: Libraries, index: Index) {
        self.init(
            folder: config.stateDirectory.appendingPathComponent("artwork", isDirectory: true),
            libraries: libraries,
            index: index,
            interval: .seconds(300)
        )
    }

    /// The timing seam, for tests.
    package init(folder: URL, libraries: Libraries, index: Index, interval: Duration) {
        self.folder = folder
        self.libraries = libraries
        self.index = index
        self.interval = interval
    }

    /// A pass at start, then one every interval, until cancelled or the silo shuts down.
    package func run() async {
        await cancelWhenGracefulShutdown { [self] in
            while !Task.isCancelled {
                pass()
                do {
                    try await Task.sleep(for: interval)
                } catch {
                    return
                }
            }
        }
    }

    // MARK: - Serving

    /// The file to serve for a kind of a container's artwork, whose folder is `folder`: the copy made
    /// from the library's file as it is now, copied now when there is none, or the library's file
    /// itself when no copy can be made. Nil when the library holds no file of the kind.
    package func file(
        of kind: String,
        of container: ContainerID,
        in library: LibraryConfig,
        at folder: URL
    ) -> (url: URL, format: Artwork.Format)? {
        guard let source = Artwork.file(of: kind, in: folder) else { return nil }
        guard let stamp = Stamp(of: source.url) else { return source }
        let copy = place(of: container, in: library).appendingPathComponent(stamp.name(of: kind, as: source.format))
        if FileManager.default.fileExists(atPath: copy.path) { return (copy, source.format) }
        do {
            return try make(copy, from: source.url, as: stamp) ? (copy, source.format) : source
        } catch {
            logger.warning("\(kind) of \(container.value) in \(library.id) is served without a copy: \(error)")
            return source
        }
    }

    // MARK: - The pass

    /// Copies each kind of each container's artwork that has no copy of the file as it is, and removes
    /// every copy that is not of a file a library holds now. Checked for cancellation between
    /// containers; one stopped part way removes nothing of the library it was in.
    package func pass() {
        let started = ContinuousClock.now
        let served = libraries.all
        removeAll(but: Set(served.map(Self.folderName(of:))), in: folder)
        for library in served {
            if Task.isCancelled { return }
            guard libraries.availability(of: library) else { continue }
            do {
                let made = try pass(over: library)
                if made > 0 {
                    let seconds = String(format: "%.2f s", started.duration(to: .now) / .seconds(1))
                    logger.info("copied \(made) artwork files of \(library.id) in \(seconds)")
                }
            } catch {
                logger.error("the artwork pass over \(library.id) stopped: \(error)")
            }
        }
    }

    /// The pass over one library: how many copies it made.
    private func pass(over library: LibraryConfig) throws -> Int {
        var held: Set<String> = []
        var made = 0
        for sidecar in try index.sidecars(in: library.id) {
            if Task.isCancelled { return made }
            guard let id = ContainerID(sidecar.container) else { continue }
            held.insert(id.value)
            let folder = library.root.appendingPathComponent(sidecar.path).deletingLastPathComponent()
            let place = place(of: id, in: library)
            var kept: Set<String> = []
            for kind in Artwork.kinds {
                guard let source = Artwork.file(of: kind, in: folder), let stamp = Stamp(of: source.url) else {
                    continue
                }
                let copy = place.appendingPathComponent(stamp.name(of: kind, as: source.format))
                kept.insert(copy.lastPathComponent)
                guard !FileManager.default.fileExists(atPath: copy.path) else { continue }
                do {
                    if try make(copy, from: source.url, as: stamp) { made += 1 }
                } catch {
                    logger.warning("\(kind) of \(id.value) in \(library.id) could not be copied: \(error)")
                }
            }
            removeAll(but: kept, in: place)
        }
        removeAll(but: held, in: place(of: library))
        return made
    }

    // MARK: - Copies

    /// What a library's file is, as a copy is named for it: a file changed in place changes its size
    /// or its modification time, and one replaced by another is another file number.
    struct Stamp: Hashable {
        var size: Int64
        /// Microseconds since 1970.
        var modified: Int64
        var number: UInt64
        var modificationDate: Date

        init?(of url: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                let size = (attributes[.size] as? NSNumber)?.int64Value,
                let date = attributes[.modificationDate] as? Date,
                let number = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value
            else { return nil }
            self.size = size
            self.modified = Int64((date.timeIntervalSince1970 * 1_000_000).rounded())
            self.number = number
            self.modificationDate = date
        }

        func name(of kind: String, as format: Artwork.Format) -> String {
            "\(kind).\(size)-\(modified)-\(number).\(format.rawValue)"
        }
    }

    /// Copies the library's file beside the copy and renames it into place, with the file's modification
    /// time, so its entity tag is the one the file would have. False, with nothing kept, when the file
    /// changed while it was copied, since the copy may then be of neither.
    private func make(_ copy: URL, from source: URL, as stamp: Stamp) throws -> Bool {
        let place = copy.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let beside = place.appendingPathComponent(".\(UUID().uuidString)")
        do {
            try FileManager.default.copyItem(at: source, to: beside)
            try FileManager.default.setAttributes(
                [.modificationDate: stamp.modificationDate],
                ofItemAtPath: beside.path
            )
            guard Stamp(of: source) == stamp else {
                try? FileManager.default.removeItem(at: beside)
                return false
            }
            try FileManager.default.moveItem(at: beside, to: copy)
            return true
        } catch {
            try? FileManager.default.removeItem(at: beside)
            // A request beside this one made the same copy first.
            if FileManager.default.fileExists(atPath: copy.path) { return true }
            throw error
        }
    }

    /// Removes everything in the folder but what is named, and a copy being written only once it has
    /// been left an hour, as one abandoned by a silo stopped part way.
    private func removeAll(but kept: Set<String>, in folder: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where !kept.contains(name) {
            let url = folder.appendingPathComponent(name)
            if name.hasPrefix(".") {
                let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
                guard let written = attributes?[.modificationDate] as? Date,
                    Date().timeIntervalSince(written) > Self.abandoned
                else { continue }
            }
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func place(of library: LibraryConfig) -> URL {
        folder.appendingPathComponent(Self.folderName(of: library), isDirectory: true)
    }

    private func place(of container: ContainerID, in library: LibraryConfig) -> URL {
        place(of: library).appendingPathComponent(container.value, isDirectory: true)
    }

    /// A library's folder of copies: its id, with everything but letters and digits escaped, so that
    /// no id names a path outside the folder or another library's.
    static func folderName(of library: LibraryConfig) -> String {
        library.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? library.id
    }
}
