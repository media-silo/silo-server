// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import ArgumentParser
import Encoder
import Foundation
import SiloKit
import SmdKit

/// Encode one file by one ruleset, with no server: describe it — from an input spec a producer
/// wrote, or with the silo's own plain-file producer — resolve the recipe for one of the ruleset's
/// outputs, show it, run it, and check the output has the layout the recipe promised.
struct Encode: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Encode one file from a ruleset file, and verify the output's stream layout."
    )

    @Option(name: .customLong("ruleset"), help: "The ruleset XML file.")
    var rulesetPath: String

    @Option(help: "The item's kind: episode, movie, featurette, interview, trailer…")
    var kind: String?

    /// A file encoded on its own is a main item unless it is said to be otherwise, so the fact is
    /// false rather than absent when this is left out.
    @Flag(help: "The item is an extra, held in its container's extras rather than a sequence.")
    var extra = false

    @Option(
        help: "Which of the ruleset's outputs to make, by its profile: mobile…; the unqualified output when left out."
    )
    var profile: String?

    @Option(help: "The medium the file came from, which a plain file cannot say: dvd, bluray or uhd.")
    var format: SourceFormat?

    @Option(
        name: .customLong("input"),
        help: "A JSON file holding the file's input spec; the plain-file producer describes it when left out."
    )
    var inputSpecPath: String?

    @Option(
        help: "An audio stream, from one, that is a commentary. Repeatable; also maps it as feature \"commentary\"."
    )
    var commentary: [Int] = []

    @Option(help: "An audio stream, from one, that is descriptive audio. Repeatable.")
    var descriptive: [Int] = []

    @Option(
        help: "An audio stream, from one, that is an isolated music track. Repeatable; maps it as feature \"music\"."
    )
    var music: [Int] = []

    @Option(
        name: .customLong("original-language"),
        help: "The language the title was made in, as a BCP 47 tag: en, ja…; tells an original from a dub.",
        transform: { try LanguageTag(canonical: $0) }
    )
    var originalLanguage: LanguageTag?

    @Flag(name: .customLong("dry-run"), help: "Resolve and show the recipe; encode nothing.")
    var dryRun = false

    @Flag(help: "Print the recipe as JSON instead of a table.")
    var json = false

    @Argument(help: "The file to encode.")
    var input: String

    @Argument(help: "Where to write the result. Required unless --dry-run.")
    var output: String?

    mutating func validate() throws {
        if !dryRun && output == nil {
            throw ValidationError("an output path is required unless --dry-run is given")
        }
    }

    /// The file's input spec: read from --input when given, probed otherwise, with --format over it.
    private func inputSpec(of inputURL: URL, probe: FFprobe) async throws -> InputSpec {
        var spec: InputSpec
        if let inputSpecPath {
            do {
                spec = try InputSpec.read(from: Data(contentsOf: URL(fileURLWithPath: inputSpecPath)))
            } catch let error as InputSpecError {
                throw ValidationError("\(inputSpecPath): \(error.description)")
            }
        } else {
            spec = InputSpec(probe: try await probe.probe(inputURL))
        }
        if let format { spec.medium = format }
        return spec
    }

    mutating func run() async throws {
        let ruleset = try RulesetFile.ruleset(from: Data(contentsOf: URL(fileURLWithPath: rulesetPath)))
        guard let made = ruleset.outputs.first(where: { $0.profile == profile }) else {
            let names = ruleset.outputs.map { $0.profile ?? "the unqualified output" }.joined(separator: ", ")
            throw ValidationError(
                "\(ruleset.name) makes no output for \(profile.map { "the profile \($0)" } ?? "no profile"); it makes \(names)"
            )
        }

        let inputURL = URL(fileURLWithPath: input)
        let probe = try FFprobe()
        let spec = try await inputSpec(of: inputURL, probe: probe)

        var roles: [Int: AudioRole] = [:]
        var mappings: [TrackMapping] = []
        for index in commentary {
            roles[index] = .commentary
            mappings.append(TrackMapping(feature: "commentary", audio: index))
        }
        for index in descriptive { roles[index] = .descriptive }
        for index in music {
            roles[index] = .isolatedMusic
            mappings.append(TrackMapping(feature: "music", audio: index))
        }

        let facts = SourceFacts(
            input: spec,
            roles: roles,
            kind: kind.flatMap(EntryType.init(rawValue:)),
            extra: extra,
            profile: made.profile,
            originalLanguage: originalLanguage
        )

        let recipe: Recipe
        do {
            recipe = try RecipeResolver.resolve(facts, with: ruleset, mappings: mappings)
        } catch {
            for hint in facts.hints { printError("hint: \(hint)") }
            printError("error: \(error)")
            throw ExitCode.failure
        }

        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            print(String(decoding: try encoder.encode(recipe), as: UTF8.self))
        } else {
            print(Self.describe(recipe, facts: facts, mappings: mappings))
        }
        for hint in facts.hints { print("hint: \(hint)") }
        for warning in recipe.warnings { print("warning: \(warning)") }

        guard !dryRun, let output else { return }
        let outputURL = URL(fileURLWithPath: output)
        let ffmpeg = try FFmpeg()
        // Where a first pass of two keeps what it measures; empty for an encode of one.
        let statistics = FileManager.default.temporaryDirectory
            .appendingPathComponent("silo-ctl-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: statistics, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: statistics) }
        let passes = try recipe.ffmpegPasses(
            input: .file(inputURL),
            output: outputURL,
            statistics: statistics.appendingPathComponent("statistics")
        )
        try await ffmpeg.run(passes: passes, duration: facts.duration) { progress, fraction in
            Self.show(progress, fraction: fraction)
        }
        FileHandle.standardError.write(Data("\n".utf8))

        let result = try await probe.probe(outputURL)
        let mismatches = recipe.verify(against: result, source: facts)
        if mismatches.isEmpty {
            print("layout verified: \(recipe.layout.streams.count) streams as the recipe promised")
            if recipe.defaultMatches(result) == false {
                printError("warning: the output's default audio track is not the one the recipe chose")
            }
        } else {
            for mismatch in mismatches { printError("layout mismatch: \(mismatch)") }
            throw ExitCode.failure
        }
    }

    /// Writes one step of an encode over the last, on the line it keeps for them.
    private static func show(_ progress: EncodeProgress, fraction: Double?) {
        var line = "encoding"
        if let fraction { line += String(format: " %3.0f%%", fraction * 100) }
        if let seconds = progress.seconds { line += String(format: " %.1fs", seconds) }
        if let fps = progress.fps { line += String(format: " %.0f fps", fps) }
        if let speed = progress.speed { line += String(format: " %.2fx", speed) }
        FileHandle.standardError.write(Data(("\r" + line.padding(toLength: 60, withPad: " ", startingAt: 0)).utf8))
    }

    static func describe(_ recipe: Recipe, facts: SourceFacts, mappings: [TrackMapping]) -> String {
        var lines = ["ruleset \(recipe.ruleset)"]
        for decision in recipe.decisions {
            let what: String =
                switch decision.kind {
                case .video:
                    facts.video.map {
                        "\($0.codec) \($0.width)x\($0.height)\($0.interlaced ? " interlaced" : "")\($0.hdr.map { " \($0.rawValue)" } ?? "")"
                    } ?? "?"
                case .audio:
                    facts.audio.first { $0.index == decision.sourceIndex }.map {
                        "\($0.codec)\($0.profile.map { " \($0)" } ?? "") \($0.channels)ch \($0.language ?? "und") \($0.role.rawValue)\($0.lossless ? " lossless" : "")\($0.core ? " core" : "")"
                    } ?? "?"
                case .subtitle:
                    facts.subtitles.first { $0.index == decision.sourceIndex }.map {
                        "\($0.codec) \($0.language ?? "und")\($0.forced ? " forced" : "")"
                    } ?? "?"
                }
            let action: String =
                switch decision.action {
                case .copy: "copy"
                case .drop: "drop"
                case .encode(let settings): "encode \(settings.codec)"
                }
            let placed =
                recipe.layout.outputIndex(of: decision.kind, sourceIndex: decision.sourceIndex).map {
                    " => \(decision.kind.rawValue) \($0)"
                } ?? ""
            lines.append(
                "\(decision.kind.rawValue.padding(toLength: 8, withPad: " ", startingAt: 0)) \(decision.sourceIndex)  \(what) -> \(action) (\(decision.rule))\(placed)"
            )
        }
        if let chosen = recipe.defaultAudioOutput { lines.append("default -> audio \(chosen)") }
        for track in recipe.tracks(for: mappings) {
            var placements = [String]()
            if let audio = track.audio { placements.append("audio \(audio)") }
            if let subtitle = track.subtitle { placements.append("subtitle \(subtitle)") }
            lines.append("track \(track.feature) -> \(placements.joined(separator: ", "))")
        }
        return lines.joined(separator: "\n")
    }

    private func printError(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }
}

extension SourceFormat: ExpressibleByArgument {}
