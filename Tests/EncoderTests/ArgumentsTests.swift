// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloKit
import SmdKit
import Testing

@testable import Encoder

struct ArgumentsTests {
    static let household = Ruleset(
        name: "household",
        rules: [
            Rule(
                id: "small-extras",
                scope: .video,
                conditions: [Condition(.kind, .equal("featurette")), Condition(.videoWidth, .less(576))],
                action: .encode(
                    EncodeSettings(
                        codec: "libx264",
                        preset: "slow",
                        crf: 22,
                        pixelFormat: "yuv420p",
                        filters: [.deinterlace(.auto)]
                    )
                )
            ),
            Rule(
                id: "lossless-main",
                scope: .audio,
                conditions: [
                    Condition(.audioLossless, .equal("true")), Condition(.audioRole, .notEqual("commentary")),
                ],
                action: .encode(EncodeSettings(codec: "flac", options: ["compression_level": "8"]))
            ),
            Rule(
                id: "commentary",
                scope: .audio,
                conditions: [Condition(.audioRole, .equal("commentary"))],
                action: .encode(EncodeSettings(codec: "aac", bitrate: "160k", channels: 2))
            ),
            Rule(id: "no-core", scope: .audio, conditions: [Condition(.audioCore, .equal("true"))], action: .drop),
            Rule(scope: .video, action: .copy),
            Rule(scope: .audio, action: .copy),
            Rule(scope: .subtitle, action: .copy),
        ]
    )

    static let episode = SourceFacts(
        kind: .episode,
        video: VideoFacts(absoluteIndex: 0, codec: "h264", width: 1920, height: 1080),
        audio: [
            AudioFacts(
                index: 1,
                absoluteIndex: 1,
                codec: "dts",
                profile: "DTS-HD MA",
                lossless: true,
                channels: 6,
                role: .main
            ),
            AudioFacts(index: 2, absoluteIndex: 2, codec: "dts", lossless: false, channels: 6, role: .main, core: true),
            AudioFacts(index: 3, absoluteIndex: 3, codec: "ac3", lossless: false, channels: 2, role: .commentary),
        ],
        subtitles: [SubtitleFacts(index: 1, absoluteIndex: 4, codec: "hdmv_pgs_subtitle")]
    )

    @Test func theRecipeIsTheArgumentList() throws {
        let recipe = try RecipeResolver.resolve(Self.episode, with: Self.household)
        let arguments = recipe.ffmpegArguments(
            input: URL(fileURLWithPath: "/in/t00.mkv"),
            output: URL(fileURLWithPath: "/out/Part One.mkv")
        )
        #expect(
            arguments == [
                "-y", "-nostdin", "-hide_banner", "-loglevel", "error", "-progress", "pipe:1", "-nostats",
                "-i", "/in/t00.mkv",
                "-map", "0:0", "-map", "0:1", "-map", "0:3", "-map", "0:4",
                "-c:v:0", "copy",
                "-c:a:0", "flac", "-compression_level:a:0", "8",
                "-c:a:1", "aac", "-b:a:1", "160k", "-ac:a:1", "2",
                "-c:s:0", "copy",
                "-map_metadata", "0", "-map_chapters", "0", "-f", "matroska", "/out/Part One.mkv",
            ]
        )
        #expect(
            recipe.tracks(for: [TrackMapping(feature: "commentary1", audio: 3)]) == [
                TrackMapping(feature: "commentary1", audio: 2)
            ]
        )
    }

    @Test func severalSegmentsOrASpanAreOneConcatInput() throws {
        let recipe = try RecipeResolver.resolve(Self.episode, with: Self.household)
        let list = URL(fileURLWithPath: "/work/j.concat")
        let concat = recipe.ffmpegArguments(
            input: .concat(list: list),
            output: URL(fileURLWithPath: "/out/Part One.mkv")
        )
        let file = recipe.ffmpegArguments(
            input: URL(fileURLWithPath: "/in/t00.mkv"),
            output: URL(fileURLWithPath: "/out/Part One.mkv")
        )
        #expect(
            Array(concat[8..<14]) == ["-f", "concat", "-safe", "0", "-i", "/work/j.concat"],
            "given in place of -i <input>"
        )
        #expect(
            Array(concat[14...]) == Array(file[10...]),
            "and the rest as for one file, so the stream indices are the joined media's"
        )

        // An episode out of a play-all title, then a film across two discs, one of them oddly named.
        #expect(
            ConcatList([
                ConcatList.Piece(file: URL(fileURLWithPath: "/rips/title.mkv"), inpoint: 1497.6, outpoint: 2995.2)
            ]).text
                == "ffconcat version 1.0\nfile '/rips/title.mkv'\ninpoint 1497.6\noutpoint 2995.2\n"
        )
        #expect(
            ConcatList([
                ConcatList.Piece(file: URL(fileURLWithPath: "/rips/disc1.mkv")),
                ConcatList.Piece(file: URL(fileURLWithPath: "/rips/Joe's disc2.mkv")),
            ]).text
                == "ffconcat version 1.0\nfile '/rips/disc1.mkv'\nfile '/rips/Joe'\\''s disc2.mkv'\n"
        )
    }

    @Test func chaptersOfItsOwnAreASecondInput() throws {
        let recipe = try RecipeResolver.resolve(Self.episode, with: Self.household)
        let input = EncodeInput.file(URL(fileURLWithPath: "/in/t00.mkv"))
        let output = URL(fileURLWithPath: "/out/Part One.mkv")
        let copied = recipe.ffmpegArguments(input: input, output: output)
        let named = recipe.ffmpegArguments(
            input: input,
            chapters: URL(fileURLWithPath: "/work/j.chapters"),
            output: output
        )
        #expect(Array(named[8..<14]) == ["-i", "/in/t00.mkv", "-f", "ffmetadata", "-i", "/work/j.chapters"])
        #expect(Array(named[14...].dropLast(4)) == Array(copied[10...].dropLast(4)), "mapped from input 0 still")
        #expect(named.suffix(5) == ["-map_chapters", "1", "-f", "matroska", output.path])

        #expect(
            ChapterList([
                OutputChapter(start: 0, end: 1.5004, title: #"A=B; #1 \ C"#), OutputChapter(start: 1.5004),
            ]).text
                == [
                    ";FFMETADATA1",
                    "[CHAPTER]", "TIMEBASE=1/1000", "START=0", "END=1500", ##"title=A\=B\; \#1 \\ C"##,
                    "[CHAPTER]", "TIMEBASE=1/1000", "START=1500", "END=1500", "",
                ].joined(separator: "\n")
        )
    }

    @Test func aReencodedVideoCarriesItsFilters() throws {
        let facts = SourceFacts(
            kind: .featurette,
            video: VideoFacts(absoluteIndex: 0, codec: "mpeg2video", width: 352, height: 288, interlaced: true)
        )
        let recipe = try RecipeResolver.resolve(facts, with: Self.household)
        let arguments = recipe.ffmpegArguments(input: URL(fileURLWithPath: "/a"), output: URL(fileURLWithPath: "/b"))
        #expect(
            arguments.contains([
                "-c:v:0", "libx264", "-preset:v:0", "slow", "-crf:v:0", "22", "-pix_fmt:v:0", "yuv420p", "-filter:v:0",
                "yadif=deint=interlaced",
            ])
        )
        #expect(Filter.scale(width: 1280, height: nil).ffmpegText == "scale=1280:-2")
        #expect(Filter.deinterlace(.always).ffmpegText == "yadif")
    }

    @Test func theLayoutIsVerifiedAgainstAProbe() throws {
        let recipe = try RecipeResolver.resolve(Self.episode, with: Self.household)
        let good = ProbedSource(streams: [
            ProbedStream(absoluteIndex: 0, kind: .video, codec: "h264"),
            ProbedStream(absoluteIndex: 1, kind: .audio, codec: "flac"),
            ProbedStream(absoluteIndex: 2, kind: .audio, codec: "aac"),
            ProbedStream(absoluteIndex: 3, kind: .subtitle, codec: "hdmv_pgs_subtitle"),
            ProbedStream(absoluteIndex: 4, kind: .attachment, codec: "ttf"),
        ])
        #expect(recipe.verify(against: good, source: Self.episode).isEmpty)

        let renumbered = ProbedSource(streams: [
            ProbedStream(absoluteIndex: 0, kind: .video, codec: "h264"),
            ProbedStream(absoluteIndex: 1, kind: .audio, codec: "aac"),
            ProbedStream(absoluteIndex: 2, kind: .audio, codec: "flac"),
            ProbedStream(absoluteIndex: 3, kind: .subtitle, codec: "hdmv_pgs_subtitle"),
            ProbedStream(absoluteIndex: 4, kind: .audio, codec: "ac3"),
        ])
        #expect(
            recipe.verify(against: renumbered, source: Self.episode) == [
                LayoutMismatch(position: 1, expected: "audio flac", found: "audio aac"),
                LayoutMismatch(position: 2, expected: "audio aac", found: "audio flac"),
                LayoutMismatch(position: 4, expected: "nothing", found: "audio ac3"),
            ]
        )

        let short = ProbedSource(streams: [ProbedStream(absoluteIndex: 0, kind: .video, codec: "hevc")])
        #expect(
            recipe.verify(against: short, source: Self.episode).map(\.description) == [
                "stream 0: expected video h264, found video hevc",
                "stream 1: expected audio, found nothing",
                "stream 2: expected audio, found nothing",
                "stream 3: expected subtitle, found nothing",
            ]
        )
    }

    @Test func progressBlocksBecomeReports() {
        let parser = ProgressParser()
        #expect(parser.consume("frame=10") == nil)
        #expect(parser.consume("fps=25.0") == nil)
        #expect(parser.consume("out_time_us=400000") == nil)
        #expect(parser.consume("speed=1.5x") == nil)
        #expect(parser.consume("progress=continue") == EncodeProgress(frame: 10, fps: 25, seconds: 0.4, speed: 1.5))
        #expect(parser.consume("out_time_ms=800000") == nil)
        #expect(parser.consume("speed=N/A") == nil)
        #expect(parser.consume("progress=end") == EncodeProgress(seconds: 0.8, finished: true))
    }

    @Test func linesAreSplitAcrossChunks() {
        let splitter = LineSplitter()
        #expect(splitter.append(Data("frame=1\nfps=".utf8)) == ["frame=1"])
        #expect(splitter.append(Data("2\r\nprogress=end\n".utf8)) == ["fps=2", "", "progress=end"])
        #expect(splitter.append(Data("tail".utf8)) == [])
        #expect(splitter.finish() == ["tail"])
    }

    /// The episode's video in two passes, its main mix as FLAC and everything else dropped.
    static func twoPasses(_ codec: String, options: [String: String] = [:]) throws -> Recipe {
        try RecipeResolver.resolve(
            episode,
            with: Ruleset(
                name: "two",
                rules: [
                    Rule(
                        scope: .video,
                        action: .encode(
                            EncodeSettings(
                                codec: codec,
                                preset: "fast",
                                bitrate: "15000k",
                                passes: .two,
                                filters: [.custom("crop=1440:1080:240:0")],
                                options: options
                            )
                        )
                    ),
                    Rule(
                        scope: .audio,
                        conditions: [Condition(.audioLossless, .equal("true"))],
                        action: .encode(EncodeSettings(codec: "flac"))
                    ),
                    Rule(scope: .audio, action: .drop),
                    Rule(scope: .subtitle, action: .drop),
                ]
            )
        )
    }

    @Test func theOutputsTracksAreTitled() throws {
        let titles = [
            TrackTitle(kind: .audio, index: 1), TrackTitle(kind: .audio, index: 2, title: "Q&A Commentary"),
            TrackTitle(kind: .subtitle, index: 1, title: "English SDH"),
        ]
        let recipe = try Self.twoPasses("libx265")
        let input = EncodeInput.file(URL(fileURLWithPath: "/in/t00.mkv"))
        let output = URL(fileURLWithPath: "/out/One.mkv")
        let written = [
            "-metadata:s:a:0", "title=", "-metadata:s:a:1", "title=Q&A Commentary",
            "-metadata:s:s:0", "title=English SDH",
        ]
        let untitled = recipe.ffmpegArguments(input: input, output: output)
        #expect(!untitled.contains { $0.hasPrefix("-metadata:s") }, "given none, the source's are copied")
        let place = try #require(untitled.firstIndex(of: "-map_metadata"))
        var expected = untitled
        expected.insert(contentsOf: written, at: place)
        #expect(recipe.ffmpegArguments(input: input, titles: titles, output: output) == expected)

        let passes = try recipe.ffmpegPasses(
            input: input,
            titles: titles,
            output: output,
            statistics: URL(fileURLWithPath: "/work/stats")
        )
        #expect(passes.map { $0.contains("title=Q&A Commentary") } == [false, true], "the pass that makes the output")
    }

    @Test func twoPassesAreTwoArgumentLists() throws {
        let input = EncodeInput.file(URL(fileURLWithPath: "/in/t00.mkv"))
        let output = URL(fileURLWithPath: "/out/One.mkv")
        let statistics = URL(fileURLWithPath: "/work/a:b/stats")
        let start = [
            "-y", "-nostdin", "-hide_banner", "-loglevel", "error", "-progress", "pipe:1", "-nostats",
            "-i", "/in/t00.mkv",
        ]
        let settings = ["-preset:v:0", "fast", "-b:v:0", "15000k", "-filter:v:0", "crop=1440:1080:240:0"]

        let x265 = try Self.twoPasses("libx265", options: ["x265-params": "aq-mode=3"])
        #expect(x265.requirements == ["libx265", "flac", "two-pass"])
        let parameters = #"aq-mode=3:slow-firstpass=1:stats=/work/a\:b/stats:pass="#
        let passes = try x265.ffmpegPasses(
            input: input,
            chapters: URL(fileURLWithPath: "/work/j.chapters"),
            output: output,
            statistics: statistics
        )
        #expect(
            passes == [
                start + ["-map", "0:0", "-c:v:0", "libx265"] + settings
                    + ["-x265-params:v:0", parameters + "1", "-f", "null", "-"],
                start + [
                    "-f", "ffmetadata", "-i", "/work/j.chapters", "-map", "0:0", "-map", "0:1", "-c:v:0", "libx265",
                ]
                    + settings + ["-x265-params:v:0", parameters + "2", "-c:a:0", "flac"]
                    + ["-map_metadata", "0", "-map_chapters", "1", "-f", "matroska", "/out/One.mkv"],
            ]
        )

        let x264 = try Self.twoPasses("libx264").ffmpegPasses(input: input, output: output, statistics: statistics)
        #expect(
            x264 == [
                start + ["-map", "0:0", "-c:v:0", "libx264"] + settings
                    + ["-fastfirstpass:v:0", "0", "-pass:v:0", "1", "-passlogfile:v:0", "/work/a:b/stats"]
                    + ["-f", "null", "-"],
                start + ["-map", "0:0", "-map", "0:1", "-c:v:0", "libx264"] + settings
                    + ["-pass:v:0", "2", "-passlogfile:v:0", "/work/a:b/stats", "-c:a:0", "flac"]
                    + ["-map_metadata", "0", "-map_chapters", "0", "-f", "matroska", "/out/One.mkv"],
            ]
        )

        let one = try RecipeResolver.resolve(Self.episode, with: Self.household)
        #expect(
            try one.ffmpegPasses(input: input, output: output, statistics: statistics)
                == [one.ffmpegArguments(input: input, output: output)],
            "a recipe of one pass gives its one list"
        )
        #expect(!one.requirements.contains("two-pass"))

        let unknown = try Self.twoPasses("libsvtav1")
        #expect(throws: TwoPassError(codec: "libsvtav1"), "a recipe from a silo that knows more is not made in one") {
            try unknown.ffmpegPasses(input: input, output: output, statistics: statistics)
        }
    }

    @Test func eachPassIsAnEqualPartOfTheEncode() {
        func fraction(_ seconds: Double?, pass done: Int, of count: Int, duration: Double? = 10) -> Double? {
            EncodeProgress(seconds: seconds).fraction(ofPass: done, of: count, duration: duration)
        }
        #expect(fraction(5, pass: 0, of: 1) == 0.5)
        #expect(fraction(11, pass: 0, of: 1) == 1, "never above 1")
        #expect(fraction(10, pass: 0, of: 2) == 0.5, "halfway as the first ends")
        #expect(fraction(nil, pass: 1, of: 2) == 0.5, "and still, until the second says how far it is")
        #expect(fraction(5, pass: 1, of: 2) == 0.75)
        #expect(fraction(nil, pass: 0, of: 2) == nil)
        #expect(fraction(5, pass: 1, of: 2, duration: nil) == nil)
    }

    @Test func theDefaultAudioStreamIsFlagged() throws {
        var facts = Self.episode
        facts.audio[2].role = .main
        let ruleset = Ruleset(
            name: "t",
            rules: [
                Rule(scope: .video, action: .copy),
                Rule(scope: .audio, conditions: [Condition(.audioIndex, .equal("1"))], action: .drop),
                Rule(
                    scope: .audio,
                    conditions: [Condition(.audioIndex, .equal("2"))],
                    action: .encode(EncodeSettings(codec: "aac", channels: 2))
                ),
                Rule(scope: .audio, action: .copy),
                Rule(scope: .subtitle, action: .copy),
            ],
            outputs: [OutputPolicy(defaultAudio: .best)]
        )
        facts.audio[2].channels = 6
        var recipe = try RecipeResolver.resolve(facts, with: ruleset)
        #expect(recipe.defaultAudio == 3)
        #expect(recipe.defaultAudioOutput == 2, "renumbered, as the first is dropped")
        func arguments() -> [String] {
            recipe.ffmpegArguments(input: URL(fileURLWithPath: "/a"), output: URL(fileURLWithPath: "/b"))
        }
        let flags = ["-disposition:a:0", "-default", "-disposition:a:1", "+default"]
        let flagged = arguments()
        let end = try #require(flagged.firstIndex(of: "-map_metadata"))
        #expect(Array(flagged[(end - 4)..<end]) == flags)
        recipe.defaultAudio = nil
        #expect(arguments() == Array(flagged[..<(end - 4)] + flagged[end...]), "and none without a choice")

        func probed(_ flags: Set<String>...) -> ProbedSource {
            ProbedSource(
                streams: flags.enumerated().map {
                    ProbedStream(absoluteIndex: $0.offset, kind: .audio, codec: "aac", dispositions: $0.element)
                }
            )
        }
        #expect(recipe.defaultMatches(probed(["default"], [])) == nil, "nothing was chosen")
        recipe.defaultAudio = 3
        #expect(recipe.defaultMatches(probed([], ["default", "comment"])) == true)
        #expect(recipe.defaultMatches(probed(["default"], ["default"])) == false, "another is flagged too")
        #expect(recipe.defaultMatches(probed([], [])) == false)
    }
}
