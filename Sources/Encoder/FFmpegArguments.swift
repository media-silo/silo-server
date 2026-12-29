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
    /// the output's chapters are read from it as a second input, and no longer copied from the first. Given
    /// titles for its tracks, each is written, or the source's removed where it is to have none.
    ///
    /// This is the encode in one pass. A recipe is run by its `ffmpegPasses`, which are this one list
    /// unless its video takes two.
    public func ffmpegArguments(
        input: EncodeInput,
        chapters: URL? = nil,
        titles: [TrackTitle] = [],
        output: URL
    ) -> [String] {
        wholeEncode(input: input, chapters: chapters, titles: titles, output: output, videoPass: nil)
    }

    /// The argument lists the recipe is encoded by, to be run in order: one, or two when its video takes
    /// two passes. The first of two measures the video, with the settings and filters it is encoded
    /// with, into files whose paths begin with `statistics`, and makes no output; the second reads them.
    /// `statistics` is used by nothing else.
    public func ffmpegPasses(
        input: EncodeInput,
        chapters: URL? = nil,
        titles: [TrackTitle] = [],
        output: URL,
        statistics: URL
    ) throws(TwoPassError) -> [[String]] {
        guard takesTwoPasses, let video, let stream = layout.streams.first, case .encode(let settings) = video.action
        else {
            return [ffmpegArguments(input: input, chapters: chapters, titles: titles, output: output)]
        }
        guard let encoder = TwoPassEncoder(rawValue: settings.codec) else {
            throw TwoPassError(codec: settings.codec)
        }
        let first = VideoPass(encoder: encoder, number: .first, statistics: statistics)
        let second = VideoPass(encoder: encoder, number: .second, statistics: statistics)
        return [
            Self.start + input.arguments + Self.map(stream) + Self.options(for: stream, video, pass: first)
                + ["-f", "null", "-"],
            wholeEncode(input: input, chapters: chapters, titles: titles, output: output, videoPass: second),
        ]
    }

    private static let start = [
        "-y", "-nostdin", "-hide_banner", "-loglevel", "error",
        "-progress", "pipe:1", "-nostats",
    ]

    private func wholeEncode(
        input: EncodeInput,
        chapters: URL?,
        titles: [TrackTitle],
        output: URL,
        videoPass: VideoPass?
    ) -> [String] {
        var arguments = Self.start + input.arguments
        if let chapters { arguments += ["-f", "ffmetadata", "-i", chapters.path] }
        arguments += layout.streams.flatMap(Self.map)
        for (stream, decision) in zip(layout.streams, kept) {
            arguments += Self.options(for: stream, decision, pass: stream.kind == .video ? videoPass : nil)
        }
        if let chosen = defaultAudioOutput {
            // Added to and taken from the source's flags, so that each stream keeps its others.
            for stream in layout.streams(of: .audio) {
                let flag = stream.outputIndex == chosen ? "+default" : "-default"
                arguments += ["-disposition:a:\(stream.outputIndex - 1)", flag]
            }
        }
        for title in titles {
            let specifier = "\(title.kind.stream.ffmpegSpecifier):\(title.index - 1)"
            arguments += ["-metadata:s:\(specifier)", "title=\(title.title ?? "")"]
        }
        arguments += ["-map_metadata", "0", "-map_chapters", chapters == nil ? "0" : "1"]
        arguments += ["-f", self.output.ffmpegFormat, output.path]
        return arguments
    }

    private static func map(_ stream: LayoutStream) -> [String] { ["-map", "0:\(stream.sourceAbsoluteIndex)"] }

    /// What is done to one stream of the output, addressed to it by its place among those of its kind.
    private static func options(for stream: LayoutStream, _ decision: StreamDecision, pass: VideoPass?) -> [String] {
        let specifier = "\(stream.kind.ffmpegSpecifier):\(stream.outputIndex - 1)"
        switch decision.action {
        case .copy:
            return ["-c:\(specifier)", "copy"]
        case .drop:
            return []
        case .encode(let settings):
            var arguments = ["-c:\(specifier)", settings.codec]
            if let preset = settings.preset { arguments += ["-preset:\(specifier)", preset] }
            if let crf = settings.crf { arguments += ["-crf:\(specifier)", String(crf)] }
            if let bitrate = settings.bitrate { arguments += ["-b:\(specifier)", bitrate] }
            if let channels = settings.channels { arguments += ["-ac:\(specifier)", String(channels)] }
            if let pixelFormat = settings.pixelFormat { arguments += ["-pix_fmt:\(specifier)", pixelFormat] }
            let filters = settings.filters.map(\.ffmpegText)
            if !filters.isEmpty { arguments += ["-filter:\(specifier)", filters.joined(separator: ",")] }
            let options = pass?.added(to: settings.options) ?? settings.options
            for (name, value) in options.sorted(by: { $0.key < $1.key }) {
                arguments += ["-\(name):\(specifier)", value]
            }
            return arguments
        }
    }
}

/// A recipe asking for two passes of an encoder this node does not know how to run twice, as one from a
/// newer silo may. Refused rather than made in one pass, which nothing would say of the file.
public struct TwoPassError: Error, Hashable, Sendable, CustomStringConvertible {
    public var codec: String

    public var description: String { "two passes cannot be made with \(codec)" }
}

/// One of a video's two passes, as its encoder is told of it.
private struct VideoPass {
    enum Number: Int {
        case first = 1
        case second
    }

    var encoder: TwoPassEncoder
    var number: Number
    /// Where the encoder keeps what the first pass measured; it adds endings of its own.
    var statistics: URL

    /// The encode's free options with the pass's among them. Neither encoder's first pass is made
    /// faster by coarser settings, as each may do of itself.
    func added(to options: [String: String]) -> [String: String] {
        var options = options
        switch encoder {
        case .libx264:
            options["pass"] = String(number.rawValue)
            options["passlogfile"] = statistics.path
            if number == .first { options["fastfirstpass"] = "0" }
        case .libx265:
            // ffmpeg's own `-pass` does nothing for libx265, which is told through its parameters.
            let own = options["x265-params"].map { [$0] } ?? []
            let pass = ["slow-firstpass=1", "stats=\(Self.escaped(statistics.path))", "pass=\(number.rawValue)"]
            options["x265-params"] = (own + pass).joined(separator: ":")
        }
        return options
    }

    /// A value in a list `ffmpeg` splits at colons, where a quote and a backslash also mean something.
    private static func escaped(_ value: String) -> String {
        var escaped = ""
        for character in value {
            if "\\:'".contains(character) { escaped.append("\\") }
            escaped.append(character)
        }
        return escaped
    }
}

/// What an encode reads: one file, or a concat list joining and cutting several.
public enum EncodeInput: Hashable, Sendable {
    case file(URL)
    case concat(list: URL)

    fileprivate var arguments: [String] {
        switch self {
        case .file(let file): ["-i", file.path]
        case .concat(let list): ["-f", "concat", "-safe", "0", "-i", list.path]
        }
    }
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
