// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloLibrary
import SmdKit
import Testing

@testable import SiloApp
@testable import SiloStore

/// The silo's copy of each library's artwork, on `LibrariesTests`' bench: what a request is served as
/// the library's file changes, and what the running pass copies ahead of it and removes after it.
struct ArtworkMirrorTests {
    static let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0] + Array(repeating: 0x11, count: 64))
    static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + Array(repeating: 0x22, count: 64))

    struct Bench {
        let libraries: LibrariesTests.Bench
        let mirror: ArtworkMirror
        let library: LibraryConfig
        /// The film's folder in the library.
        let folder: URL

        init() throws {
            libraries = try LibrariesTests.Bench()
            try libraries.libraries.walkAtBoot()
            library = libraries.present
            mirror = ArtworkMirror(
                folder: libraries.root.appendingPathComponent("State/artwork"),
                libraries: libraries.libraries,
                index: libraries.index,
                interval: .milliseconds(20)
            )
            let row = try #require(try libraries.index.container(Fixture.thirdMan.id, in: library.id))
            folder = library.root.appendingPathComponent(row.folder, isDirectory: true)
        }

        /// The film's copies, by name.
        func copies() -> [String] {
            let place = mirror.folder.appendingPathComponent("main/\(Fixture.thirdMan.id.value)")
            return ((try? FileManager.default.contentsOfDirectory(atPath: place.path)) ?? []).sorted()
        }

        func served(_ kind: String) -> (url: URL, format: Artwork.Format)? {
            mirror.file(of: kind, of: Fixture.thirdMan.id, in: library, at: folder)
        }

        func remove() { libraries.remove() }
    }

    /// A request is served a copy made from the library's file as it is: copied at the first request,
    /// the same copy at the next, and a new one once the file is replaced, so a copy never answers for
    /// a file that has changed since. A kind the library holds no file of is none, copy or not.
    @Test func aRequestIsServedACopyOfTheFileAsItIsNow() throws {
        let bench = try Bench()
        defer { bench.remove() }
        try Self.jpeg.write(to: bench.folder.appendingPathComponent("poster.jpg"))

        let first = try #require(bench.served("poster"))
        #expect(first.url.path.hasPrefix(bench.mirror.folder.path), "served from the copy")
        #expect(first.format == .jpg)
        #expect(try Data(contentsOf: first.url) == Self.jpeg)
        #expect(bench.served("poster")?.url == first.url, "the same copy at the next request")

        try FileManager.default.removeItem(at: bench.folder.appendingPathComponent("poster.jpg"))
        try Self.png.write(to: bench.folder.appendingPathComponent("poster.png"))
        let replaced = try #require(bench.served("poster"))
        #expect(replaced.url != first.url && replaced.format == .png)
        #expect(try Data(contentsOf: replaced.url) == Self.png, "the file as it is now")

        try FileManager.default.removeItem(at: bench.folder.appendingPathComponent("poster.png"))
        #expect(bench.served("poster") == nil, "a kind the library no longer holds")
        #expect(bench.served("fanart") == nil)
    }

    /// The running pass copies what the library holds before anyone asks, and removes a copy once the
    /// file it was made from changes or goes. A library unavailable keeps its copies; one the silo no
    /// longer serves loses them.
    @Test func thePassCopiesAheadAndRemovesWhatIsGone() async throws {
        let bench = try Bench()
        defer { bench.remove() }
        try Self.jpeg.write(to: bench.folder.appendingPathComponent("poster.jpg"))
        try Self.png.write(to: bench.folder.appendingPathComponent("thumb.png"))

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { await bench.mirror.run() }
            defer { group.cancelAll() }
            #expect(await Self.until { bench.copies().count == 2 }, "both copied at start")
            let poster = try #require(bench.copies().first { $0.hasPrefix("poster.") })
            #expect(bench.served("poster")?.url.lastPathComponent == poster, "and served")

            try Data(Self.jpeg + [0x33]).write(to: bench.folder.appendingPathComponent("poster.jpg"))
            #expect(
                await Self.until { bench.copies().count == 2 && !bench.copies().contains(poster) },
                "a changed file is copied again, and its old copy removed"
            )
            try FileManager.default.removeItem(at: bench.folder.appendingPathComponent("thumb.png"))
            #expect(await Self.until { bench.copies().count == 1 }, "a file gone loses its copy")

            let away = bench.libraries.root.appendingPathComponent("Away")
            try FileManager.default.moveItem(at: bench.library.root, to: away)
            try await Task.sleep(for: .milliseconds(100))
            #expect(bench.copies().count == 1, "an unavailable library keeps its copies")
            try FileManager.default.moveItem(at: away, to: bench.library.root)

            _ = try bench.libraries.settings.update { $0.libraries.removeAll { $0.id == "main" } }
            #expect(
                await Self.until {
                    !FileManager.default.fileExists(atPath: bench.mirror.folder.appendingPathComponent("main").path)
                },
                "a library no longer served loses its copies"
            )
        }
    }

    /// Whether the condition holds within five seconds.
    private static func until(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<500 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }
}
