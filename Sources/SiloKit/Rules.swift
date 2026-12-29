// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

/// A named, ordered list of encoding rules and the outputs they make. What a source keeps is its
/// producer's to decide; one that can choose reads the rules for what every output drops.
/// `Silo.md`, *Encoding rules*.
public struct Ruleset: Hashable, Sendable, Codable {
    public var name: String
    /// Assigned by the silo when the ruleset is stored; nil in a file that has not been. A recipe
    /// names the version it resolved against, and a version is immutable once stored.
    public var version: Int?
    public var rules: [Rule]
    /// What the ruleset makes of every entry, in the document's order: never empty, at most one
    /// output for each profile, and at most one unqualified.
    public var outputs: [OutputPolicy]

    public init(
        name: String,
        version: Int? = nil,
        rules: [Rule],
        outputs: [OutputPolicy] = [OutputPolicy()]
    ) {
        self.name = name
        self.version = version
        self.rules = rules
        self.outputs = outputs.isEmpty ? [OutputPolicy()] : outputs
    }

    /// The output a file being made into `profile` is made as: the one declared for that profile,
    /// else the unqualified one, else the first. Until a binding resolves once for every output, a
    /// resolution makes the one output its profile names, and falls back so that a ruleset written
    /// with one output serves every profile it served before.
    public func output(for profile: String?) -> OutputPolicy {
        outputs.first { $0.profile == profile } ?? outputs.first { $0.profile == nil } ?? outputs[0]
    }

    public func rules(in scope: Scope) -> [(position: Int, rule: Rule)] {
        rules.enumerated().compactMap { $0.element.scope == scope ? (position: $0.offset + 1, rule: $0.element) : nil }
    }
}

/// Which streams a rule is about.
public enum Scope: String, Hashable, Sendable, Codable, CaseIterable {
    case video, audio, subtitle
}

/// One rule: every condition must hold, and then the action is what happens to the stream. The
/// first rule in a scope whose conditions all hold decides; a stream no rule decides is an error.
public struct Rule: Hashable, Sendable, Codable {
    public var id: String?
    public var scope: Scope
    public var conditions: [Condition]
    public var action: Action

    public init(id: String? = nil, scope: Scope, conditions: [Condition] = [], action: Action) {
        self.id = id
        self.scope = scope
        self.conditions = conditions
        self.action = action
    }
}

public struct Condition: Hashable, Sendable, Codable {
    public var fact: FactKey
    public var test: Test

    public init(_ fact: FactKey, _ test: Test) {
        self.fact = fact
        self.test = test
    }

    /// `is` and `ne` compare the fact's text; `in` is membership in a set of texts; the four
    /// ordering tests compare numbers, and a fact that is not a number refuses them at parse.
    public enum Test: Hashable, Sendable, Codable {
        case equal(String)
        case notEqual(String)
        case oneOf([String])
        case less(Double)
        case lessOrEqual(Double)
        case greater(Double)
        case greaterOrEqual(Double)

        public var isNumeric: Bool {
            switch self {
            case .equal, .notEqual, .oneOf: false
            case .less, .lessOrEqual, .greater, .greaterOrEqual: true
            }
        }

        /// The values the test compares a fact's text with; none for an ordering test.
        public var values: [String] {
            switch self {
            case .equal(let value), .notEqual(let value): [value]
            case .oneOf(let values): values
            case .less, .lessOrEqual, .greater, .greaterOrEqual: []
            }
        }
    }

    public func holds(_ value: FactValue) -> Bool {
        switch test {
        case .equal(let expected):
            return value.matches(expected)
        case .notEqual(let expected):
            // An absent fact is not equal to anything: `hdr ne hdr10` holds for SDR video.
            return !value.matches(expected)
        case .oneOf(let expected):
            return expected.contains { value.matches($0) }
        case .less(let bound):
            return value.number.map { $0 < bound } ?? false
        case .lessOrEqual(let bound):
            return value.number.map { $0 <= bound } ?? false
        case .greater(let bound):
            return value.number.map { $0 > bound } ?? false
        case .greaterOrEqual(let bound):
            return value.number.map { $0 >= bound } ?? false
        }
    }
}

/// The closed vocabulary of things a rule may test. A key carries its scope as a prefix; a
/// file-level key is visible in every scope. An unknown key is a parse error, not a rule that
/// never matches.
public enum FactKey: String, Hashable, Sendable, Codable, CaseIterable {
    case kind
    case extra
    case profile
    case format
    case duration
    case videoCodec = "video.codec"
    case videoWidth = "video.width"
    case videoHeight = "video.height"
    case videoFrameRate = "video.frameRate"
    case videoInterlaced = "video.interlaced"
    case videoHDR = "video.hdr"
    case videoBitDepth = "video.bitDepth"
    case audioIndex = "audio.index"
    case audioCodec = "audio.codec"
    case audioLossless = "audio.lossless"
    case audioChannels = "audio.channels"
    case audioLanguage = "audio.language"
    case audioScript = "audio.script"
    case audioRegion = "audio.region"
    case audioRole = "audio.role"
    case audioCore = "audio.core"
    case audioOriginal = "audio.original"
    case subtitleIndex = "subtitle.index"
    case subtitleCodec = "subtitle.codec"
    case subtitleLanguage = "subtitle.language"
    case subtitleScript = "subtitle.script"
    case subtitleRegion = "subtitle.region"
    case subtitleForced = "subtitle.forced"

    /// Nil for a file-level fact.
    public var scope: Scope? {
        switch self {
        case .kind, .extra, .profile, .format, .duration: nil
        case .videoCodec, .videoWidth, .videoHeight, .videoFrameRate, .videoInterlaced, .videoHDR, .videoBitDepth:
            .video
        case .audioIndex, .audioCodec, .audioLossless, .audioChannels, .audioLanguage, .audioScript, .audioRegion,
            .audioRole, .audioCore, .audioOriginal:
            .audio
        case .subtitleIndex, .subtitleCodec, .subtitleLanguage, .subtitleScript, .subtitleRegion, .subtitleForced:
            .subtitle
        }
    }

    public var isNumeric: Bool {
        switch self {
        case .duration, .videoWidth, .videoHeight, .videoFrameRate, .videoBitDepth, .audioIndex, .audioChannels,
            .subtitleIndex:
            true
        default: false
        }
    }

    public func isVisible(in scope: Scope) -> Bool {
        self.scope == nil || self.scope == scope
    }

    /// The tests a condition on the fact may apply, as the document writes them: all seven for a
    /// number, and otherwise only those that compare text.
    public var tests: [String] {
        isNumeric ? ["is", "ne", "in", "lt", "le", "gt", "ge"] : ["is", "ne", "in"]
    }

    /// The values the fact takes when they are a closed set; nil when they are open.
    public var values: [String]? {
        switch self {
        case .format: SourceFormat.allCases.map(\.rawValue)
        case .videoHDR: HDRKind.allCases.map(\.rawValue)
        case .audioRole: AudioRole.allCases.map(\.rawValue)
        case .extra, .videoInterlaced, .audioLossless, .audioCore, .audioOriginal, .subtitleForced: ["true", "false"]
        default: nil
        }
    }
}

/// A fact's value at the moment a condition reads it.
public enum FactValue: Hashable, Sendable {
    case text(String)
    case number(Double)
    case flag(Bool)
    case absent

    public var number: Double? {
        switch self {
        case .number(let value): value
        case .text(let text): Double(text)
        case .flag, .absent: nil
        }
    }

    /// Text comparison, with a number compared as a number when the expected text is one, so
    /// that `frameRate is 25` holds for `25.0`.
    public func matches(_ expected: String) -> Bool {
        switch self {
        case .text(let text): text == expected
        case .number(let value): Double(expected) == value || String(value) == expected
        case .flag(let flag): (flag ? "true" : "false") == expected
        case .absent: false
        }
    }
}

/// What happens to a stream a rule decided.
public enum Action: Hashable, Sendable, Codable {
    case copy
    case drop
    case encode(EncodeSettings)
}

public struct EncodeSettings: Hashable, Sendable, Codable {
    /// The encoder as `ffmpeg` names it: `libx264`, `libx265`, `flac`, `aac`.
    public var codec: String
    public var preset: String?
    public var crf: Int?
    /// As `ffmpeg` takes it: `160k`.
    public var bitrate: String?
    /// How many passes a video encode takes to reach its bitrate, when more than one. The reader
    /// refuses it where they cannot be made: `TwoPassEncoder`.
    public var passes: Passes?
    public var channels: Int?
    public var pixelFormat: String?
    public var filters: [Filter]
    /// Anything else, handed to `ffmpeg` as `-<name>:<stream> <value>`. Kept sorted by name so
    /// that two settings that mean the same thing compare equal and encode the same way.
    public var options: [String: String]

    public init(
        codec: String,
        preset: String? = nil,
        crf: Int? = nil,
        bitrate: String? = nil,
        passes: Passes? = nil,
        channels: Int? = nil,
        pixelFormat: String? = nil,
        filters: [Filter] = [],
        options: [String: String] = [:]
    ) {
        self.codec = codec
        self.preset = preset
        self.crf = crf
        self.bitrate = bitrate
        self.passes = passes
        self.channels = channels
        self.pixelFormat = pixelFormat
        self.filters = filters
        self.options = options
    }
}

extension EncodeSettings {
    /// The passes an encode may ask for. One is what an encode takes when it asks for none.
    public enum Passes: Int, Hashable, Sendable, Codable {
        case two = 2
    }
}

/// An encoder the silo knows how to run twice, by `ffmpeg`'s name: each is told of its passes in a way
/// of its own, and one that is not known may ignore what it is told. `TwoPass.md`.
public enum TwoPassEncoder: String, Hashable, Sendable, CaseIterable {
    case libx264, libx265
}

public enum Filter: Hashable, Sendable, Codable {
    /// `auto` deinterlaces frames the stream marks interlaced and leaves the rest; `always` does
    /// every frame.
    case deinterlace(DeinterlaceMode)
    /// Either dimension nil keeps the aspect ratio.
    case scale(width: Int?, height: Int?)
    /// Raw `ffmpeg` filter text, for the one a rule needs that has no element of its own.
    case custom(String)

    public enum DeinterlaceMode: String, Hashable, Sendable, Codable, CaseIterable {
        case auto, always
    }
}

/// One presentation a ruleset makes of every entry: its profile, or none for the unqualified one,
/// the container it is written in, and how its default audio track is chosen.
public struct OutputPolicy: Hashable, Sendable, Codable {
    /// `mobile`, say; nil for the unqualified presentation.
    public var profile: String?
    /// The container format: `mkv` or `matroska`, both `ffmpeg`'s `matroska`. The reader refuses any
    /// other, since only Matroska is known to hold the layouts a recipe makes.
    public var container: String

    /// How the output's default audio track is chosen; nil to keep the source's flags.
    public var defaultAudio: DefaultAudio?

    /// A way of choosing a default audio track.
    public enum DefaultAudio: String, Hashable, Sendable, Codable {
        /// The best main track in the title's original language: `RecipeResolver`.
        case best
    }

    /// The containers a ruleset may name.
    public static let containers: Set<String> = ["mkv", "matroska"]

    public init(profile: String? = nil, container: String = "mkv", defaultAudio: DefaultAudio? = nil) {
        self.profile = profile
        self.container = container
        self.defaultAudio = defaultAudio
    }

    public var fileExtension: String { container == "matroska" ? "mkv" : container }
    public var ffmpegFormat: String { container == "mkv" ? "matroska" : container }
}

// MARK: - Reading a fact

/// Which stream a condition is being evaluated for.
public enum StreamSelector: Hashable, Sendable {
    case video
    /// By index from one among streams of the kind.
    case audio(Int)
    case subtitle(Int)
}

extension SourceFacts {
    public func value(_ key: FactKey, for stream: StreamSelector) -> FactValue {
        switch key {
        case .kind, .extra, .profile, .format, .duration:
            return entryValue(key)
        case .videoCodec, .videoWidth, .videoHeight, .videoFrameRate, .videoInterlaced, .videoHDR, .videoBitDepth:
            return video.map { $0.value(key) } ?? .absent
        case .audioIndex, .audioCodec, .audioLossless, .audioChannels, .audioLanguage, .audioScript, .audioRegion,
            .audioRole, .audioCore, .audioOriginal:
            return audioFacts(stream).map { $0.value(key) } ?? .absent
        case .subtitleIndex, .subtitleCodec, .subtitleLanguage, .subtitleScript, .subtitleRegion, .subtitleForced:
            return subtitleFacts(stream).map { $0.value(key) } ?? .absent
        }
    }

    /// A fact of the entry and the output being made, rather than of one stream.
    private func entryValue(_ key: FactKey) -> FactValue {
        switch key {
        case .kind: kind.map { .text($0.rawValue) } ?? .absent
        case .extra: extra.map(FactValue.flag) ?? .absent
        case .profile: profile.map(FactValue.text) ?? .absent
        case .format: format.map { .text($0.rawValue) } ?? .absent
        case .duration: duration.map(FactValue.number) ?? .absent
        default: .absent
        }
    }

    private func audioFacts(_ stream: StreamSelector) -> AudioFacts? {
        guard case .audio(let index) = stream else { return nil }
        return audio.first { $0.index == index }
    }

    private func subtitleFacts(_ stream: StreamSelector) -> SubtitleFacts? {
        guard case .subtitle(let index) = stream else { return nil }
        return subtitles.first { $0.index == index }
    }
}

// Each kind of stream reads its own facts; `SourceFacts.value(_:for:)` names which keys go to which.
extension VideoFacts {
    fileprivate func value(_ key: FactKey) -> FactValue {
        switch key {
        case .videoCodec: .text(codec)
        case .videoWidth: .number(Double(width))
        case .videoHeight: .number(Double(height))
        case .videoFrameRate: frameRate.map(FactValue.number) ?? .absent
        case .videoInterlaced: .flag(interlaced)
        case .videoHDR: hdr.map { .text($0.rawValue) } ?? .absent
        case .videoBitDepth: bitDepth.map { .number(Double($0)) } ?? .absent
        default: .absent
        }
    }
}

extension AudioFacts {
    fileprivate func value(_ key: FactKey) -> FactValue {
        switch key {
        case .audioIndex: .number(Double(index))
        case .audioCodec: .text(codec)
        case .audioLossless: .flag(lossless)
        case .audioChannels: .number(Double(channels))
        case .audioLanguage: language.map(FactValue.text) ?? .absent
        case .audioScript: script.map(FactValue.text) ?? .absent
        case .audioRegion: region.map(FactValue.text) ?? .absent
        case .audioRole: .text(role.rawValue)
        case .audioCore: .flag(core)
        case .audioOriginal: original.map(FactValue.flag) ?? .absent
        default: .absent
        }
    }
}

extension SubtitleFacts {
    fileprivate func value(_ key: FactKey) -> FactValue {
        switch key {
        case .subtitleIndex: .number(Double(index))
        case .subtitleCodec: .text(codec)
        case .subtitleLanguage: language.map(FactValue.text) ?? .absent
        case .subtitleScript: script.map(FactValue.text) ?? .absent
        case .subtitleRegion: region.map(FactValue.text) ?? .absent
        case .subtitleForced: .flag(forced)
        default: .absent
        }
    }
}
