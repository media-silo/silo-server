// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SmdKit
import SmdSidecar
import Testing

@testable import SiloKit

struct BindingTests {
    /// A play-all title of four episodes, each a chapter.
    static let playAll = InputSpec(
        duration: 5990.4,
        chapters: [
            InputSpec.Chapter(index: 1, start: 0), InputSpec.Chapter(index: 2, start: 1497.6),
            InputSpec.Chapter(index: 3, start: 2995.2), InputSpec.Chapter(index: 4, start: 4492.8),
        ],
        streams: [
            InputSpec.Stream(index: 0, kind: .video, codec: "mpeg2video", width: 720, height: 576),
            InputSpec.Stream(index: 1, kind: .audio, codec: "ac3", channels: 2),
        ]
    )

    static func segment(_ source: String, _ from: Int? = nil, _ to: Int? = nil) -> Binding.Segment {
        Binding.Segment(source: source, chapters: from.map { Binding.ChapterSpan(from: $0, to: to ?? $0) })
    }

    @Test func anEpisodeOutOfAPlayAllTitleIsItsChapterSpan() throws {
        let joined = try JoinedMedia([Self.segment("title", 2)], specs: ["title": Self.playAll])
        #expect(joined.segments.count == 1)
        #expect(joined.segments[0].start == 1497.6)
        #expect(joined.segments[0].end == 2995.2)
        #expect(!joined.segments[0].isWhole)
        #expect(joined.duration == 1497.6)

        let last = try JoinedMedia([Self.segment("title", 4)], specs: ["title": Self.playAll])
        #expect(last.segments[0].end == 5990.4, "the last chapter runs to the source's end")
        let two = try JoinedMedia([Self.segment("title", 2, 3)], specs: ["title": Self.playAll])
        #expect(two.duration.map { abs($0 - 2995.2) < 0.0001 } == true, "a span of two chapters")
    }

    @Test func aFilmAcrossTwoDiscsIsBothWhole() throws {
        let joined = try JoinedMedia(
            [Self.segment("one"), Self.segment("two")],
            specs: ["one": Self.playAll, "two": Self.playAll]
        )
        #expect(joined.segments.map(\.source) == ["one", "two"])
        #expect(joined.segments.allSatisfy { $0.isWhole })
        #expect(joined.duration == 5990.4 * 2)
    }

    @Test func theJoinedMediaHasItsSegmentsChaptersNumberedFromOne() throws {
        var titled = Self.playAll
        for index in titled.chapters.indices { titled.chapters[index].title = "Chapter 0\(index + 1)" }

        let whole = try JoinedMedia([Self.segment("title")], specs: ["title": titled])
        #expect(whole.isOneWholeSource)
        #expect(whole.chapters.map(\.start) == [0, 1497.6, 2995.2, 4492.8])
        #expect(whole.chapters.last?.end == 5990.4)

        let span = try JoinedMedia([Self.segment("title", 2, 3)], specs: ["title": titled])
        #expect(!span.isOneWholeSource)
        #expect(span.chapters.map(\.title) == ["Chapter 02", "Chapter 03"])
        #expect(span.chapters.first?.start == 0, "moved to where the output begins")
        #expect(span.chapters.last?.end.map { abs($0 - 2995.2) < 0.001 } == true)

        let joined = try JoinedMedia([Self.segment("title", 4), Self.segment("title")], specs: ["title": titled])
        #expect(joined.chapters.count == 5)
        #expect(joined.chapters[1].start == joined.chapters[0].end)
        #expect(abs(joined.chapters[1].start - 1497.6) < 0.001, "the second segment's begin where it does")

        var endless = titled
        endless.duration = nil
        let unknown = try JoinedMedia(
            [Self.segment("one"), Self.segment("two")],
            specs: ["one": endless, "two": titled]
        )
        #expect(unknown.chapters.count == 4, "nothing after a segment of unknown length can be placed")
        #expect(unknown.chapters.last?.end == nil)
    }

    @Test func chaptersAreNamedByTheirNumberInTheJoinedMedia() throws {
        let span = try JoinedMedia([Self.segment("title", 3, 4)], specs: ["title": Self.playAll])
        try span.check([Chapter(index: 1, title: "The Tomb")])
        #expect(span.chapters(named: [Chapter(index: 1, title: "The Tomb")]).map(\.title) == ["The Tomb", nil])
        #expect(
            span.chapters(named: [Chapter(index: 3, title: "Nowhere")]) == span.chapters,
            "a name an old binding has for a chapter there is not"
        )
        #expect(throws: BindingError.noChapterToName(3, of: 2)) { try span.check([Chapter(index: 3, title: "No")]) }
        #expect(throws: BindingError.noChapterToName(0, of: 2)) { try span.check([Chapter(index: 0, title: "No")]) }
        #expect(throws: BindingError.chapterNamedTwice(1)) {
            try span.check([Chapter(index: 1, title: "One"), Chapter(index: 1, title: "Two")])
        }
        #expect(throws: BindingError.emptyChapterName(2)) { try span.check([Chapter(index: 2, title: " ")]) }
    }

    @Test func tracksAreNamedByTheirPlaceAmongTheirKind() throws {
        var media = Self.playAll
        media.streams.append(InputSpec.Stream(index: 2, kind: .subtitle, codec: "dvd_subtitle"))
        let joined = try JoinedMedia([Self.segment("title")], specs: ["title": media])
        func name(_ kind: NamedTrackKind, _ index: Int, _ name: String = "One") -> TrackName {
            TrackName(kind: kind, index: index, name: name)
        }
        try joined.check([name(.audio, 1), name(.subtitle, 1)])
        #expect(throws: BindingError.noTrackToName(.audio, 2, of: 1)) { try joined.check([name(.audio, 2)]) }
        #expect(throws: BindingError.noTrackToName(.subtitle, 0, of: 1)) { try joined.check([name(.subtitle, 0)]) }
        #expect(throws: BindingError.trackNamedTwice(.audio, 1)) {
            try joined.check([name(.audio, 1), name(.audio, 1, "Two")])
        }
        #expect(throws: BindingError.emptyTrackName(.audio, 1)) { try joined.check([name(.audio, 1, " ")]) }
        let silent = InputSpec(streams: [InputSpec.Stream(index: 0, kind: .video, codec: "h264")])
        #expect(throws: BindingError.noTrackToName(.audio, 1, of: 0)) {
            try JoinedMedia([Self.segment("s")], specs: ["s": silent]).check([name(.audio, 1)])
        }
    }

    @Test func aTrackIsTitledByTheFirstThatNamesIt() throws {
        // The lossless mix is made FLAC, the commentary dropped, and the rest copied.
        var ruleset = Ruleset.household
        ruleset.rules.insert(
            Rule(scope: .audio, conditions: [Condition(.audioRole, .equal("commentary"))], action: .drop),
            at: 0
        )
        let recipe = try RecipeResolver.resolve(.episode, with: ruleset)
        let spec = InputSpec(
            streams: [
                InputSpec.Stream(index: 0, kind: .video, codec: "h264"),
                InputSpec.Stream(index: 1, kind: .audio, codec: "truehd", title: "Surround 7.1"),
                InputSpec.Stream(index: 2, kind: .audio, codec: "ac3", title: "Stereo"),
                InputSpec.Stream(index: 3, kind: .audio, codec: "ac3", title: "Stereo"),
                InputSpec.Stream(index: 4, kind: .subtitle, codec: "hdmv_pgs_subtitle", title: "English"),
                InputSpec.Stream(index: 5, kind: .subtitle, codec: "hdmv_pgs_subtitle"),
            ]
        )
        let feature = Feature(id: "music", type: .isolatedMusic, title: "The Score")
        let mapping = TrackMapping(feature: "music", audio: 3, subtitle: 2)
        func titles(_ names: [TrackName] = [], _ mappings: [TrackMapping] = []) -> [TrackTitle] {
            recipe.titles(named: names, mappings: mappings, features: [feature], of: spec)
        }
        let english = TrackTitle(kind: .subtitle, index: 1, title: "English")
        #expect(
            titles() == [
                TrackTitle(kind: .audio, index: 1), TrackTitle(kind: .audio, index: 2, title: "Stereo"),
                english, TrackTitle(kind: .subtitle, index: 2),
            ],
            "a copied stream keeps its source's title, and an encoded one does not"
        )
        #expect(
            titles([], [mapping]) == [
                TrackTitle(kind: .audio, index: 1), TrackTitle(kind: .audio, index: 2, title: "The Score"),
                english, TrackTitle(kind: .subtitle, index: 2, title: "The Score"),
            ],
            "a feature's title comes before the source's"
        )
        let names = [
            TrackName(kind: .audio, index: 1, name: "Main mix"), TrackName(kind: .audio, index: 2, name: "Dropped"),
            TrackName(kind: .audio, index: 3, name: "Music only"),
        ]
        #expect(
            titles(names, [mapping]).map(\.title) == ["Main mix", "Music only", "English", "The Score"],
            "the binding's name comes first, renumbered past the dropped stream, whose own is left out"
        )
    }

    @Test func aBindingMadeBeforeTracksWereNamedNamesNone() throws {
        var binding = Binding(library: "main", containers: [], item: "part1", segments: [Self.segment("s")])
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let old = String(decoding: try encoder.encode(binding), as: UTF8.self)
            .replacingOccurrences(of: #""names":[],"#, with: "")
        #expect(!old.contains("names"))
        #expect(try JSONDecoder().decode(Binding.self, from: Data(old.utf8)) == binding)
        binding.names = [TrackName(kind: .subtitle, index: 2, name: "English SDH")]
        #expect(try JSONDecoder().decode(Binding.self, from: encoder.encode(binding)) == binding)
    }

    @Test func segmentsThatCannotBeJoinedAreRefused() {
        var dts = Self.playAll
        dts.streams[1].codec = "dts"
        #expect(throws: BindingError.layoutDiffers(segment: 2, stream: 1, first: "audio ac3", other: "audio dts")) {
            try JoinedMedia([Self.segment("one"), Self.segment("two")], specs: ["one": Self.playAll, "two": dts])
        }
        #expect(
            BindingError.layoutDiffers(segment: 2, stream: 1, first: "audio ac3", other: "audio dts").description
                == "segments cannot be joined: segment 2's stream 1 is audio dts, where segment 1's is audio ac3"
        )
        #expect(throws: BindingError.unknownChapter(source: "title", chapter: 5)) {
            try JoinedMedia([Self.segment("title", 3, 5)], specs: ["title": Self.playAll])
        }
        #expect(throws: BindingError.spanBackwards(source: "title", from: 3, to: 2)) {
            try JoinedMedia([Self.segment("title", 3, 2)], specs: ["title": Self.playAll])
        }
        #expect(throws: BindingError.unknownSource("nothing")) {
            try JoinedMedia([Self.segment("nothing")], specs: [:])
        }
    }

    @Test func factsAreDerivedFromWhatWasObserved() throws {
        let spec = InputSpec(
            medium: .bluray,
            streams: [
                InputSpec.Stream(
                    index: 0,
                    kind: .video,
                    codec: "hevc",
                    width: 3840,
                    height: 2160,
                    frameRate: FrameRate(24000, 1001),
                    transfer: "smpte2084",
                    bitDepth: 10
                ),
                InputSpec.Stream(
                    index: 1,
                    kind: .audio,
                    codec: "truehd",
                    channels: 8,
                    language: LanguageTag(canonicalizing: "es-419")
                ),
                InputSpec.Stream(index: 2, kind: .audio, codec: "ac3", channels: 6, coreOf: 1),
                InputSpec.Stream(
                    index: 3,
                    kind: .audio,
                    codec: "ac3",
                    channels: 2,
                    title: "Commentary with the director"
                ),
                InputSpec.Stream(index: 4, kind: .audio, codec: "aac", channels: 2, marks: [.descriptive]),
                InputSpec.Stream(index: 5, kind: .audio, codec: "aac", channels: 2, marks: [.commentary]),
                InputSpec.Stream(
                    index: 6,
                    kind: .subtitle,
                    codec: "hdmv_pgs_subtitle",
                    language: LanguageTag(canonicalizing: "zh-Hant"),
                    marks: [.forced]
                ),
                InputSpec.Stream(index: 7, kind: .other, codec: "ttf"),
            ],
            notes: [InputSpec.Note(stream: 2, text: "a core")]
        )
        let facts = SourceFacts(
            input: spec,
            roles: [5: .isolatedMusic],
            kind: .movie,
            extra: true,
            profile: "mobile",
            duration: 100
        )
        #expect(facts.kind == .movie)
        #expect(facts.value(.extra, for: .video) == .flag(true), "a file fact, visible to a rule of every scope")
        #expect(SourceFacts(input: spec).value(.extra, for: .video) == .absent, "absent when nothing says")
        #expect(facts.profile == "mobile")
        #expect(facts.format == .bluray, "the medium stands in for the format")
        #expect(facts.duration == 100)
        #expect(facts.video?.hdr == .hdr10)
        #expect(facts.video?.interlaced == false, "absent means progressive")
        #expect(facts.value(.videoFrameRate, for: .video) == .number(24000.0 / 1001.0))
        #expect(Condition(.videoFrameRate, .less(24)).holds(facts.value(.videoFrameRate, for: .video)))

        #expect(facts.audio.map(\.index) == [1, 2, 3, 4, 5])
        #expect(facts.audio.map(\.absoluteIndex) == [1, 2, 3, 4, 5])
        #expect(facts.audio[0].lossless)
        #expect(facts.audio[0].language == "es")
        #expect(facts.audio[0].region == "419")
        #expect(facts.audio[0].script == nil)
        #expect(facts.audio.map(\.core) == [false, true, false, false, false])
        #expect(
            facts.audio.map(\.role) == [.main, .main, .main, .descriptive, .isolatedMusic],
            "the feature map outranks the marks"
        )
        #expect(facts.subtitles[0].language == "zh")
        #expect(facts.subtitles[0].script == "Hant")
        #expect(facts.subtitles[0].region == nil)
        #expect(facts.subtitles[0].forced)
        #expect(facts.hints.contains(FactHint(stream: 2, text: "a core")), "the producer's notes join the hints")
        #expect(
            facts.hints.contains(
                FactHint(
                    stream: 3,
                    text:
                        "titled \"Commentary with the director\" but nothing marks it a commentary; assign it to a feature if it is one"
                )
            )
        )

        var sdr = spec
        sdr.streams[0].transfer = "bt709"
        #expect(SourceFacts(input: sdr).video?.hdr == nil)
        #expect(SourceFacts(input: spec).audio[4].role == .commentary, "the commentary mark, when no feature is mapped")
    }

    /// An original and a dub are told apart by the primary language alone, and a stream that may be
    /// either is called neither.
    @Test func aStreamIsOriginalInTheLanguageItsTitleWasMadeIn() throws {
        func originals(_ tags: [String?], of title: String?) -> [FactValue] {
            let spec = InputSpec(
                streams: tags.enumerated().map { position, tag in
                    InputSpec.Stream(
                        index: position,
                        kind: .audio,
                        codec: "ac3",
                        channels: 2,
                        language: tag.flatMap(LanguageTag.init(canonicalizing:))
                    )
                }
            )
            let facts = SourceFacts(input: spec, originalLanguage: title.flatMap(LanguageTag.init(canonicalizing:)))
            return tags.indices.map { facts.value(.audioOriginal, for: .audio($0 + 1)) }
        }
        #expect(originals(["ja", "en-US"], of: "ja") == [.flag(true), .flag(false)])
        #expect(originals(["en-GB", "en"], of: "en") == [.flag(true), .flag(true)], "a region that differs")
        #expect(originals([nil, "en"], of: "ja") == [.absent, .flag(false)], "a stream with no language")
        #expect(originals(["ja", nil], of: nil) == [.absent, .absent], "a title with none")
        #expect(!Condition(.audioOriginal, .equal("false")).holds(.absent), "an unknown is not a dub")

        #expect(FactKey.audioOriginal.values == ["true", "false"])
        let xml = #"""
            <ruleset format="1" name="t"><audio id="dub"><when fact="audio.original" is="false"/><drop/></audio></ruleset>
            """#
        let rules = try RulesetFile.ruleset(from: Data(xml.utf8)).rules
        #expect(rules.map(\.conditions) == [[Condition(.audioOriginal, .equal("false"))]])
    }

    @Test func aBindingsOriginalLanguageIsPartOfItsRecord() throws {
        var binding = Binding(library: "main", containers: [], item: "part1", segments: [Binding.Segment(source: "s")])
        let old = try JSONEncoder().encode(binding)
        #expect(!String(decoding: old, as: UTF8.self).contains("originalLanguage"), "as a record made before it was")
        #expect(try JSONDecoder().decode(Binding.self, from: old).originalLanguage == nil)
        binding.originalLanguage = LanguageTag(canonicalizing: "ja")
        let record = try JSONEncoder().encode(binding)
        #expect(String(decoding: record, as: UTF8.self).contains(#""originalLanguage":"ja""#))
        #expect(try JSONDecoder().decode(Binding.self, from: record) == binding)
    }
}
