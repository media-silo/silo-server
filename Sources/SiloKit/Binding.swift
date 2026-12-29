// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SmdKit
import SmdSidecar

/// What one entry of a library is made from: segments of one or more sources, joined in order, with
/// the entry and its feature map. A fact about the library, so it names no ruleset: applying a
/// ruleset to it is a separate act, made as often as the rules change. Made once and never changed —
/// a correction is a new binding.
public struct Binding: Hashable, Sendable, Codable {
    /// A lowercased UUID, minted by the silo.
    public var id: String
    public var library: String
    /// The item's container and every one above it, root first, as repository documents.
    public var containers: [String]
    public var item: String
    public var alternative: String?
    /// The last container's features, mapped to streams of the joined media.
    public var tracks: [TrackMapping]
    /// The names of the output's chapters, by their number among the joined media's, from one.
    public var chapters: [Chapter]
    /// The names of the output's audio and subtitle tracks, by their streams in the joined media.
    public var names: [TrackName]
    /// The language the title was made in. Nil when nothing says, and then none is assumed.
    public var originalLanguage: LanguageTag?
    public var segments: [Segment]
    public var createdAt: Date

    public init(
        id: String = UUID().uuidString.lowercased(),
        library: String,
        containers: [String],
        item: String,
        alternative: String? = nil,
        tracks: [TrackMapping] = [],
        chapters: [Chapter] = [],
        names: [TrackName] = [],
        originalLanguage: LanguageTag? = nil,
        segments: [Segment],
        createdAt: Date = .now
    ) {
        self.id = id
        self.library = library
        self.containers = containers
        self.item = item
        self.alternative = alternative
        self.tracks = tracks
        self.chapters = chapters
        self.names = names
        self.originalLanguage = originalLanguage
        self.segments = segments
        self.createdAt = createdAt
    }

    /// A source, or a span of its chapters, as one piece of a binding.
    public struct Segment: Hashable, Sendable, Codable {
        /// The source's id.
        public var source: String
        public var chapters: ChapterSpan?

        public init(source: String, chapters: ChapterSpan? = nil) {
            self.source = source
            self.chapters = chapters
        }
    }

    /// Chapters `from` to `to`, inclusive, by their index from one.
    public struct ChapterSpan: Hashable, Sendable, Codable {
        public var from: Int
        public var to: Int

        public init(from: Int, to: Int) {
            self.from = from
            self.to = to
        }
    }
}

extension Binding {
    /// A binding made before tracks were named has no `names`, and names none.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            library: try container.decode(String.self, forKey: .library),
            containers: try container.decode([String].self, forKey: .containers),
            item: try container.decode(String.self, forKey: .item),
            alternative: try container.decodeIfPresent(String.self, forKey: .alternative),
            tracks: try container.decode([TrackMapping].self, forKey: .tracks),
            chapters: try container.decode([Chapter].self, forKey: .chapters),
            names: try container.decodeIfPresent([TrackName].self, forKey: .names) ?? [],
            originalLanguage: try container.decodeIfPresent(LanguageTag.self, forKey: .originalLanguage),
            segments: try container.decode([Segment].self, forKey: .segments),
            createdAt: try container.decode(Date.self, forKey: .createdAt)
        )
    }

    /// Whether this says what another says, and so is that binding: its library; its item, as the
    /// item's container's id and the item's id; its alternative; its segments, in order; its feature
    /// map; its chapter names; its track names; and its original language. The copies of the lineage's documents are not compared, since the
    /// silo reads the lineage from the library whenever it resolves or checks a binding, so a newer
    /// copy does not make another entry.
    public func says(whatIsSaidBy other: Binding) -> Bool {
        library == other.library && item == other.item && alternative == other.alternative
            && segments == other.segments && tracks == other.tracks && chapters == other.chapters
            && names == other.names && originalLanguage == other.originalLanguage
            && itemContainer != nil && itemContainer == other.itemContainer
    }

    /// The id of the item's container, as the last of the lineage's documents gives it; nil when
    /// that cannot be read, which a binding the silo keeps never is.
    public var itemContainer: ContainerID? {
        containers.last.flatMap { try? ContainerFile.container(from: Data($0.utf8)).id }
    }
}

/// A ruleset applied to a binding: which ruleset — the binding's library's standard when nil — on
/// which branch — the standard when nil — at which version — the branch's head when nil — and
/// which of its outputs to make — every one when nil.
public struct Application: Hashable, Sendable, Codable {
    public var ruleset: String?
    public var branch: String?
    public var version: Int?
    public var outputs: [OutputChoice]?

    public init(ruleset: String? = nil, branch: String? = nil, version: Int? = nil, outputs: [OutputChoice]? = nil) {
        self.ruleset = ruleset
        self.branch = branch
        self.version = version
        self.outputs = outputs
    }

    /// One of a ruleset's outputs, named by its profile; `{}` names the unqualified one.
    public struct OutputChoice: Hashable, Sendable, Codable {
        public var profile: String?

        public init(profile: String? = nil) {
            self.profile = profile
        }
    }
}

// MARK: - The joined media

/// A binding's segments, joined: the first segment's input spec describes every stream, since the
/// segments share a layout, and each segment is placed in seconds as a `TimedSegment` — named so,
/// not `Span`, so as not to shadow the standard library's `Span` inside this type.
public struct JoinedMedia: Hashable, Sendable {
    public var spec: InputSpec
    public var segments: [TimedSegment]
    /// The segments' chapters, each where it falls in the joined media and titled as its source titles
    /// it. A chapter's number, by which a binding names it, is its place here from one.
    public private(set) var chapters: [OutputChapter]

    /// One of a binding's segments placed in seconds: from `start`, to `end` or the source's end when
    /// that is unknown.
    public struct TimedSegment: Hashable, Sendable {
        public var source: String
        public var start: Double
        public var end: Double?
        /// Whether the segment is its whole source, so needs no cutting.
        public var isWhole: Bool
    }

    /// The joined segments' length, or nil when any segment's end is unknown.
    public var duration: Double? {
        var total = 0.0
        for segment in segments {
            guard let end = segment.end else { return nil }
            total += end - segment.start
        }
        return total
    }

    /// Joins segments, given the input spec of each source they name. Refused, naming why, when a
    /// source is unknown, a span names a chapter its source does not have or runs backwards, or the
    /// segments do not describe the same streams.
    public init(_ segments: [Binding.Segment], specs: [String: InputSpec]) throws(BindingError) {
        guard !segments.isEmpty else { throw .noSegments }
        var timed: [TimedSegment] = []
        var first: InputSpec?
        var chapters: [OutputChapter] = []
        // Where the next segment falls, until one's end is not known: nothing after it can be placed.
        var offset: Double? = 0
        /// Adds a segment's chapters, moved from its place in its source to its place in the whole.
        func add(_ inside: [InputSpec.Chapter], of segment: TimedSegment) {
            guard let from = offset else { return }
            chapters += inside.map { OutputChapter(start: from + $0.start - segment.start, title: $0.title) }
            offset = segment.end.map { from + $0 - segment.start }
        }
        for (position, segment) in segments.enumerated() {
            guard let spec = specs[segment.source] else { throw .unknownSource(segment.source) }
            if let first {
                try Self.compare(first, spec, segment: position + 1)
            } else {
                first = spec
            }
            guard let span = segment.chapters else {
                let whole = TimedSegment(source: segment.source, start: 0, end: spec.duration, isWhole: true)
                timed.append(whole)
                add(spec.chapters, of: whole)
                continue
            }
            guard span.to >= span.from else {
                throw .spanBackwards(source: segment.source, from: span.from, to: span.to)
            }
            guard let start = spec.chapters.first(where: { $0.index == span.from }) else {
                throw .unknownChapter(source: segment.source, chapter: span.from)
            }
            guard spec.chapters.contains(where: { $0.index == span.to }) else {
                throw .unknownChapter(source: segment.source, chapter: span.to)
            }
            let after = spec.chapters.first { $0.index > span.to }
            let part = TimedSegment(
                source: segment.source,
                start: start.start,
                end: after?.start ?? spec.duration,
                isWhole: false
            )
            timed.append(part)
            add(spec.chapters.filter { $0.index >= span.from && $0.index <= span.to }, of: part)
        }
        for position in chapters.indices {
            chapters[position].end = position + 1 < chapters.count ? chapters[position + 1].start : offset
        }
        self.spec = first!
        self.segments = timed
        self.chapters = chapters
    }

    /// Whether the joined media is one source, uncut, so that its file's own chapters are its chapters.
    public var isOneWholeSource: Bool { segments.count == 1 && segments[0].isWhole }

    /// Refuses names that cannot be the chapters': one for a chapter there is not, a second for one, or
    /// an empty one.
    public func check(_ names: [Chapter]) throws(BindingError) {
        var named: Set<Int> = []
        for name in names {
            guard chapters.indices.contains(name.index - 1) else {
                throw .noChapterToName(name.index, of: chapters.count)
            }
            guard named.insert(name.index).inserted else { throw .chapterNamedTwice(name.index) }
            guard !name.title.allSatisfy(\.isWhitespace) else { throw .emptyChapterName(name.index) }
        }
    }

    /// The chapters, with a binding's names in place of the sources' titles. A name for a chapter there
    /// is not, which only a binding made before names were checked has, is left out.
    public func chapters(named names: [Chapter]) -> [OutputChapter] {
        var chapters = chapters
        for name in names where chapters.indices.contains(name.index - 1) {
            chapters[name.index - 1].title = name.title
        }
        return chapters
    }

    /// Segments are joined as the concat demuxer joins them, so a stream's index must mean the same
    /// in each: the same kind and codec at every index.
    private static func compare(_ first: InputSpec, _ other: InputSpec, segment: Int) throws(BindingError) {
        let firstStreams = Dictionary(first.streams.map { ($0.index, $0) }, uniquingKeysWith: { lhs, _ in lhs })
        let otherStreams = Dictionary(other.streams.map { ($0.index, $0) }, uniquingKeysWith: { lhs, _ in lhs })
        for index in Set(firstStreams.keys).union(otherStreams.keys).sorted() {
            let firstStream = firstStreams[index]
            let otherStream = otherStreams[index]
            guard firstStream?.kind == otherStream?.kind, firstStream?.codec == otherStream?.codec else {
                throw .layoutDiffers(
                    segment: segment,
                    stream: index,
                    first: firstStream.map { "\($0.kind.rawValue) \($0.codec)" },
                    other: otherStream.map { "\($0.kind.rawValue) \($0.codec)" }
                )
            }
        }
    }
}

/// A chapter of an encode's output: where it starts and ends in it, in seconds, with no end when that
/// is not known, and its title when it has one.
public struct OutputChapter: Hashable, Sendable, Codable {
    public var start: Double
    public var end: Double?
    public var title: String?

    public init(start: Double, end: Double? = nil, title: String? = nil) {
        self.start = start
        self.end = end
        self.title = title
    }
}

public enum BindingError: Error, Hashable, Sendable, CustomStringConvertible {
    case noSegments
    case unknownSource(String)
    case unknownChapter(source: String, chapter: Int)
    case spanBackwards(source: String, from: Int, to: Int)
    case layoutDiffers(segment: Int, stream: Int, first: String?, other: String?)
    case noChapterToName(Int, of: Int)
    case chapterNamedTwice(Int)
    case emptyChapterName(Int)
    case noTrackToName(NamedTrackKind, Int, of: Int)
    case trackNamedTwice(NamedTrackKind, Int)
    case emptyTrackName(NamedTrackKind, Int)

    public var description: String {
        switch self {
        case .noSegments: "a binding needs at least one segment"
        case .unknownSource(let source): "no source \(source)"
        case .unknownChapter(let source, let chapter): "source \(source) has no chapter \(chapter)"
        case .spanBackwards(let source, let from, let to):
            "the span of source \(source) runs backwards, from chapter \(from) to \(to)"
        case .layoutDiffers(let segment, let stream, let first, let other):
            "segments cannot be joined: segment \(segment)'s stream \(stream) is \(other ?? "missing"), where segment 1's is \(first ?? "missing")"
        case .noChapterToName(let chapter, let count):
            "chapter \(chapter) is named, which the joined media does not have; it has \(count)"
        case .chapterNamedTwice(let chapter): "chapter \(chapter) is named twice"
        case .emptyChapterName(let chapter): "chapter \(chapter) is given an empty name"
        case .noTrackToName(let kind, let index, let count):
            "\(kind.rawValue) \(index) is named, which the joined media does not have; it has \(count)"
        case .trackNamedTwice(let kind, let index): "\(kind.rawValue) \(index) is named twice"
        case .emptyTrackName(let kind, let index): "\(kind.rawValue) \(index) is given an empty name"
        }
    }
}

// MARK: - Facts from an input spec

extension SourceFacts {
    /// The facts a rule tests, derived in one place from what a producer observed, what the binding
    /// knows of the entry — its kind, whether it is an extra, and the role each mapped audio stream
    /// takes from its feature, and the language its title was made in — and the output being made. `Ingestion.md`: observed by the producer,
    /// derived by the silo.
    public init(
        input spec: InputSpec,
        roles: [Int: AudioRole] = [:],
        kind: EntryType? = nil,
        extra: Bool? = nil,
        profile: String? = nil,
        duration: Double? = nil,
        originalLanguage: LanguageTag? = nil
    ) {
        var hints = spec.notes.map { FactHint(stream: $0.stream, text: $0.text) }

        let videos = spec.streams.filter { $0.kind == .video }
        if videos.count > 1 {
            hints.append(FactHint(text: "the file has \(videos.count) video streams; only the first is described"))
        }
        let video = videos.first.map(Self.videoFacts)

        let audio = spec.streams.filter { $0.kind == .audio }.enumerated().map { position, stream -> AudioFacts in
            let index = position + 1
            let role =
                roles[index]
                ?? (stream.marks.contains(.commentary)
                    ? .commentary : stream.marks.contains(.descriptive) ? .descriptive : .main)
            if role == .main, let title = stream.title, title.range(of: "commentary", options: .caseInsensitive) != nil
            {
                hints.append(
                    FactHint(
                        stream: stream.index,
                        text:
                            "titled \"\(title)\" but nothing marks it a commentary; assign it to a feature if it is one"
                    )
                )
            }
            return AudioFacts(
                index: index,
                absoluteIndex: stream.index,
                codec: stream.codec,
                profile: stream.profile,
                lossless: AudioFacts.isLossless(codec: stream.codec, profile: stream.profile),
                channels: stream.channels ?? 0,
                layout: stream.layout,
                language: stream.language?.language,
                script: stream.language?.script,
                region: stream.language?.region,
                role: role,
                core: stream.coreOf != nil,
                original: AudioFacts.isOriginal(stream.language, of: originalLanguage),
                title: stream.title
            )
        }

        let subtitles = spec.streams.filter { $0.kind == .subtitle }.enumerated().map {
            Self.subtitleFacts(position: $0.offset, stream: $0.element)
        }

        self.init(
            kind: kind,
            extra: extra,
            profile: profile,
            format: spec.medium,
            duration: duration ?? spec.duration,
            video: video,
            audio: audio,
            subtitles: subtitles,
            hints: hints
        )
    }

    /// The facts of the video stream a rule tests.
    private static func videoFacts(_ stream: InputSpec.Stream) -> VideoFacts {
        let hdr: HDRKind? =
            switch stream.transfer {
            case "smpte2084": .hdr10
            case "arib-std-b67": .hlg
            default: nil
            }
        return VideoFacts(
            absoluteIndex: stream.index,
            codec: stream.codec,
            width: stream.width ?? 0,
            height: stream.height ?? 0,
            frameRate: stream.frameRate?.value,
            interlaced: stream.interlaced ?? false,
            hdr: hdr,
            bitDepth: stream.bitDepth
        )
    }

    /// The facts of the subtitle stream at `position` among the subtitle streams, counted from zero.
    private static func subtitleFacts(position: Int, stream: InputSpec.Stream) -> SubtitleFacts {
        SubtitleFacts(
            index: position + 1,
            absoluteIndex: stream.index,
            codec: stream.codec,
            language: stream.language?.language,
            script: stream.language?.script,
            region: stream.language?.region,
            forced: stream.marks.contains(.forced),
            hearingImpaired: stream.marks.contains(.hearingImpaired),
            title: stream.title
        )
    }
}
