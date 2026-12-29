// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloKit
import SmdKit
import Synchronization
import Testing

@testable import Encoder

/// The one test that runs the real tools, on a sample the tools make: two seconds of test pattern
/// with two sine-wave tracks, the second titled and marked as a commentary. Skipped where `ffmpeg`
/// is not installed, which is why the argument list and the probe reduction are tested on their
/// own above; this checks the two agree with `ffmpeg` itself.
@Suite(.enabled(if: FFmpeg.isAvailable && FFprobe.isAvailable, "ffmpeg and ffprobe are needed"))
struct IntegrationTests {
    @Test func aSampleIsEncodedToTheLayoutTheRecipePromised() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("silo-encoder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sample = folder.appendingPathComponent("sample.mkv")
        let output = folder.appendingPathComponent("output.mkv")

        let ffmpeg = try FFmpeg()
        let probe = try FFprobe()
        try await ffmpeg.run([
            "-y", "-nostdin", "-hide_banner", "-loglevel", "error",
            "-f", "lavfi", "-i", "testsrc=size=320x240:rate=25:duration=2",
            "-f", "lavfi", "-i", "sine=frequency=440:duration=2",
            "-f", "lavfi", "-i", "sine=frequency=880:duration=2",
            "-map", "0:v", "-map", "1:a", "-map", "2:a",
            "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "flac",
            "-metadata:s:a:0", "title=Main", "-metadata:s:a:1", "title=Commentary",
            "-disposition:a:1", "comment",
            sample.path,
        ])

        let facts = SourceFacts(input: InputSpec(probe: try await probe.probe(sample)), kind: .featurette)
        #expect(facts.video?.width == 320)
        #expect(facts.audio.map(\.lossless) == [true, true])
        #expect(facts.audio.map(\.role) == [.main, .commentary])

        let ruleset = Ruleset(
            name: "test",
            rules: [
                Rule(
                    id: "small-extras",
                    scope: .video,
                    conditions: [Condition(.kind, .equal("featurette")), Condition(.videoWidth, .less(576))],
                    action: .encode(
                        EncodeSettings(
                            codec: "libx264",
                            preset: "ultrafast",
                            crf: 30,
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
                    action: .encode(EncodeSettings(codec: "flac"))
                ),
                Rule(
                    id: "commentary",
                    scope: .audio,
                    conditions: [Condition(.audioRole, .equal("commentary"))],
                    action: .encode(EncodeSettings(codec: "aac", bitrate: "96k", channels: 2))
                ),
                Rule(scope: .video, action: .copy),
                Rule(scope: .audio, action: .copy),
                Rule(scope: .subtitle, action: .copy),
            ]
        )
        let mappings = [TrackMapping(feature: "commentary1", audio: 2)]
        let recipe = try RecipeResolver.resolve(facts, with: ruleset, mappings: mappings)
        #expect(recipe.decisions.map(\.rule) == ["small-extras", "lossless-main", "commentary"])

        let reports = Reports()
        try await ffmpeg.run(recipe.ffmpegArguments(input: sample, output: output)) { reports.add($0) }
        #expect(reports.count > 0)
        #expect(reports.last?.finished == true)

        let result = try await probe.probe(output)
        #expect(recipe.verify(against: result, source: facts).isEmpty)
        #expect(result.streams.map(\.codec) == ["h264", "flac", "aac"])
        #expect(result.streams[2].title == "Commentary", "metadata travels with the stream")
        #expect(recipe.tracks(for: mappings) == [TrackMapping(feature: "commentary1", audio: 2)])
    }

    /// `ffmpeg` takes each encoder's passes as they are spelled, from a folder whose name has everything
    /// that needs escaping: the first pass leaves its statistics and no output, and the second makes a
    /// video that one pass does not.
    @Test(arguments: TwoPassEncoder.allCases)
    func twoPassesMeasureAndThenEncode(encoder: TwoPassEncoder) async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("silo a:b's \\ \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sample = folder.appendingPathComponent("sample.mkv")
        let ffmpeg = try FFmpeg()
        try await ffmpeg.run([
            "-y", "-nostdin", "-hide_banner", "-loglevel", "error",
            "-f", "lavfi", "-i", "testsrc2=size=320x240:rate=25:duration=2", "-pix_fmt", "yuv420p",
            "-c:v", "libx264", "-preset", "ultrafast", sample.path,
        ])
        let facts = SourceFacts(input: InputSpec(probe: try await FFprobe().probe(sample)))
        func recipe(_ passes: EncodeSettings.Passes?) throws -> Recipe {
            let settings = EncodeSettings(
                codec: encoder.rawValue,
                preset: "veryfast",
                bitrate: "150k",
                passes: passes,
                options: encoder == .libx265 ? ["x265-params": "log-level=error"] : [:]
            )
            return try RecipeResolver.resolve(
                facts,
                with: Ruleset(name: "t", rules: [Rule(scope: .video, action: .encode(settings))])
            )
        }

        let measured = folder.appendingPathComponent("measured", isDirectory: true)
        try FileManager.default.createDirectory(at: measured, withIntermediateDirectories: true)
        let twice = folder.appendingPathComponent("twice.mkv")
        let once = folder.appendingPathComponent("once.mkv")
        let passes = try recipe(.two).ffmpegPasses(
            input: .file(sample),
            output: twice,
            statistics: measured.appendingPathComponent("statistics")
        )
        try #require(passes.count == 2)
        try await ffmpeg.run(passes[0])
        let left = try FileManager.default.contentsOfDirectory(atPath: measured.path)
        let sizes = try left.map {
            try FileManager.default.attributesOfItem(atPath: measured.appendingPathComponent($0).path)[.size] as? Int
        }
        #expect(!left.isEmpty)
        #expect(sizes.allSatisfy { ($0 ?? 0) > 0 }, "statistics, and not the empty log of a pass ignored")
        #expect(!FileManager.default.fileExists(atPath: twice.path))

        try await ffmpeg.run(passes[1])
        try await ffmpeg.run(recipe(nil).ffmpegArguments(input: sample, output: once))
        #expect(try recipe(.two).verify(against: try await FFprobe().probe(twice), source: facts).isEmpty)
        #expect(try await Self.videoDigest(of: twice, with: ffmpeg) != Self.videoDigest(of: once, with: ffmpeg))

        let fractions = Mutex<[Double]>([])
        try await ffmpeg.run(passes: passes, duration: facts.duration) { _, fraction in
            if let fraction { fractions.withLock { $0.append(fraction) } }
        }
        let reported = fractions.withLock { $0 }
        #expect(reported == reported.sorted(), "the second pass goes on from the first")
        #expect(reported.contains { $0 <= 0.5 } && (reported.last ?? 0) > 0.5)
    }

    /// The MD5 of a file's video as it is encoded.
    private static func videoDigest(of file: URL, with ffmpeg: FFmpeg) async throws -> String {
        let digest = file.appendingPathExtension("md5")
        try await ffmpeg.run([
            "-y", "-nostdin", "-loglevel", "error", "-i", file.path, "-map", "0:v", "-c", "copy", "-f", "md5",
            digest.path,
        ])
        return try String(contentsOf: digest, encoding: .utf8)
    }

    /// The flag is moved from one stream to another, copied or encoded, and every other flag stays.
    @Test(arguments: [Action.copy, .encode(EncodeSettings(codec: "flac"))])
    func theDefaultFlagIsMovedAndTheOthersKept(second: Action) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("silo-default-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sample = folder.appendingPathComponent("sample.mkv")
        let output = folder.appendingPathComponent("output.mkv")
        let ffmpeg = try FFmpeg()
        let probe = try FFprobe()
        try await ffmpeg.run([
            "-y", "-nostdin", "-hide_banner", "-loglevel", "error",
            "-f", "lavfi", "-i", "testsrc=size=320x240:rate=25:duration=1",
            "-f", "lavfi", "-i", "sine=frequency=440:duration=1",
            "-map", "0:v", "-map", "1:a", "-map", "1:a",
            "-c:v", "libx264", "-preset", "ultrafast", "-c:a", "flac", "-ac:a:1", "6",
            "-disposition:a:0", "default+original", "-disposition:a:1", "comment",
            sample.path,
        ])
        let source = try await probe.probe(sample)
        #expect(source.streams(of: .audio).map(\.dispositions) == [["default", "original"], ["comment"]])
        // Its feature says it is a main mix, whatever the flag says.
        let facts = SourceFacts(input: InputSpec(probe: source), roles: [2: .main])
        let ruleset = Ruleset(
            name: "t",
            rules: [
                Rule(scope: .video, action: .copy),
                Rule(scope: .audio, conditions: [Condition(.audioIndex, .equal("2"))], action: second),
                Rule(scope: .audio, action: .copy),
            ],
            outputs: [OutputPolicy(defaultAudio: .best)]
        )
        let recipe = try RecipeResolver.resolve(facts, with: ruleset)
        #expect(recipe.defaultAudio == 2)
        try await ffmpeg.run(recipe.ffmpegArguments(input: sample, output: output))
        let made = try await probe.probe(output)
        #expect(made.streams(of: .audio).map(\.dispositions) == [["original"], ["comment", "default"]])
        #expect(recipe.defaultMatches(made) == true)
    }

    @Test func aFailureCarriesWhatFFmpegSaid() async throws {
        let ffmpeg = try FFmpeg()
        await #expect(throws: ToolError.self) {
            try await ffmpeg.run([
                "-nostdin", "-hide_banner", "-loglevel", "error", "-i", "/nonexistent/file.mkv", "-f", "null", "-",
            ])
        }
    }

    @Test func theEncodersAreListed() async throws {
        let encoders = try await FFmpeg().encoders()
        #expect(encoders.contains("flac"))
        #expect(encoders.contains("aac"))
    }
}

final class Reports: Sendable {
    private let reports = Mutex<[EncodeProgress]>([])
    func add(_ report: EncodeProgress) { reports.withLock { $0.append(report) } }
    var count: Int { reports.withLock { $0.count } }
    var last: EncodeProgress? { reports.withLock { $0.last } }
}
