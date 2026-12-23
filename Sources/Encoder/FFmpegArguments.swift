// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloKit

extension Recipe {
    /// The recipe as `ffmpeg`'s argument list. Pure: the same recipe and paths give the same
    /// arguments, which is what the tests compare.
    ///
    /// Streams are mapped in layout order, so the output's stream order is the layout's, and each
    /// kept stream's options are addressed by its place among output streams of its kind —
    /// `a:1` is the second audio stream of the output, whatever it was in the source.
    public func ffmpegArguments(input: URL, output: URL) -> [String] {
        ffmpegArguments(input: .file(input), output: output)
    }

    /// The same, for an input that may be a concat list: only how the input is given differs, so the
    /// stream indices are the joined media's either way. Given a chapters file, a `ChapterList`'s text,
    /// the output's chapters are read from it as a second input, and no longer copied from the first.
    public func ffmpegArguments(input: EncodeInput, chapters: URL? = nil, output: URL) -> [String] {
        var arguments = [
            "-y", "-nostdin", "-hide_banner", "-loglevel", "error",
            "-progress", "pipe:1", "-nostats",
        ]
        switch input {
        case .file(let file): arguments += ["-i", file.path]
        case .concat(let list): arguments += ["-f", "concat", "-safe", "0", "-i", list.path]
        }
        if let chapters { arguments += ["-f", "ffmetadata", "-i", chapters.path] }
        for stream in layout.streams {
            arguments += ["-map", "0:\(stream.sourceAbsoluteIndex)"]
        }
        for (stream, decision) in zip(layout.streams, kept) {
            let specifier = "\(stream.kind.ffmpegSpecifier):\(stream.outputIndex - 1)"
            switch decision.action {
            case .copy:
                arguments += ["-c:\(specifier)", "copy"]
            case .drop:
                continue
            case .encode(let settings):
                arguments += ["-c:\(specifier)", settings.codec]
                if let preset = settings.preset { arguments += ["-preset:\(specifier)", preset] }
                if let crf = settings.crf { arguments += ["-crf:\(specifier)", String(crf)] }
                if let bitrate = settings.bitrate { arguments += ["-b:\(specifier)", bitrate] }
                if let channels = settings.channels { arguments += ["-ac:\(specifier)", String(channels)] }
                if let pixelFormat = settings.pixelFormat { arguments += ["-pix_fmt:\(specifier)", pixelFormat] }
                let filters = settings.filters.map(\.ffmpegText)
                if !filters.isEmpty { arguments += ["-filter:\(specifier)", filters.joined(separator: ",")] }
                for (name, value) in settings.options.sorted(by: { $0.key < $1.key }) {
                    arguments += ["-\(name):\(specifier)", value]
                }
            }
        }
        arguments += ["-map_metadata", "0", "-map_chapters", chapters == nil ? "0" : "1"]
        arguments += ["-f", self.output.ffmpegFormat, output.path]
        return arguments
    }
}

/// What an encode reads: one file, or a concat list joining and cutting several.
public enum EncodeInput: Hashable, Sendable {
    case file(URL)
    case concat(list: URL)
}

/// The concat demuxer's list: a `file` line for each piece in order and, for a piece that is part of
/// its file, `inpoint` and `outpoint` lines in seconds. Several segments, or a span of one, are
/// encoded as one input through it.
public struct ConcatList: Hashable, Sendable {
    public struct Piece: Hashable, Sendable {
        public var file: URL
        public var inpoint: Double?
        public var outpoint: Double?

        public init(file: URL, inpoint: Double? = nil, outpoint: Double? = nil) {
            self.file = file
            self.inpoint = inpoint
            self.outpoint = outpoint
        }
    }

    public var pieces: [Piece]

    public init(_ pieces: [Piece]) {
        self.pieces = pieces
    }

    /// The list as the demuxer reads it. A path is quoted, a quote in it closed, escaped and reopened.
    public var text: String {
        var lines = ["ffconcat version 1.0"]
        for piece in pieces {
            lines.append("file '\(piece.file.path.replacingOccurrences(of: "'", with: "'\\''"))'")
            if let inpoint = piece.inpoint { lines.append("inpoint \(inpoint)") }
            if let outpoint = piece.outpoint { lines.append("outpoint \(outpoint)") }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// An output's chapters in `ffmpeg`'s metadata format, which it reads as an input of its own.
public struct ChapterList: Hashable, Sendable {
    public var chapters: [OutputChapter]

    public init(_ chapters: [OutputChapter]) {
        self.chapters = chapters
    }

    /// The list as `ffmpeg` reads it. An end is always written, since it complains of a chapter without
    /// one: the start stands in for an end that is not known.
    public var text: String {
        var lines = [";FFMETADATA1"]
        for chapter in chapters {
            lines += ["[CHAPTER]", "TIMEBASE=1/1000", "START=\(Self.milliseconds(chapter.start))"]
            lines.append("END=\(Self.milliseconds(max(chapter.start, chapter.end ?? chapter.start)))")
            if let title = chapter.title { lines.append("title=\(Self.escaped(title))") }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func milliseconds(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }

    private static func escaped(_ text: String) -> String {
        var escaped = ""
        for scalar in text.unicodeScalars {
            if "=;#\\\n".unicodeScalars.contains(scalar) { escaped.append("\\") }
            escaped.unicodeScalars.append(scalar)
        }
        return escaped
    }

    /// Whether a probed file has these chapters, by how many there are and what each is called.
    public func matches(_ probed: ProbedSource) -> Bool {
        probed.chapters.map { $0.title ?? "" } == chapters.map { $0.title ?? "" }
    }
}

extension StreamKind {
    var ffmpegSpecifier: String {
        switch self {
        case .video: "v"
        case .audio: "a"
        case .subtitle: "s"
        }
    }
}

extension Filter {
    public var ffmpegText: String {
        switch self {
        case .deinterlace(.auto): "yadif=deint=interlaced"
        case .deinterlace(.always): "yadif"
        case .scale(let width, let height): "scale=\(width ?? -2):\(height ?? -2)"
        case .custom(let text): text
        }
    }
}
