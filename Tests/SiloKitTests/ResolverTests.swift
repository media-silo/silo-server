// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import Testing

@testable import SiloKit

struct ResolverTests {
    @Test func theThreeRulesDecideAnEpisode() throws {
        let recipe = try RecipeResolver.resolve(.episode, with: .household)
        #expect(recipe.ruleset.description == "household")
        #expect(recipe.decisions.map(\.rule) == ["#4", "lossless-main", "commentary", "#5", "#6", "#6"])
        #expect(recipe.video?.action == .copy)
        #expect(recipe.audio[0].action == .encode(EncodeSettings(codec: "flac")))
        #expect(recipe.audio[1].action == .encode(EncodeSettings(codec: "aac", bitrate: "160k", channels: 2)))
        #expect(recipe.audio[2].action == .copy)
        #expect(recipe.subtitles.allSatisfy { $0.action == .copy })
        #expect(recipe.layout.kinds == [.video, .audio, .audio, .audio, .subtitle, .subtitle])
        #expect(recipe.layout.streams.map(\.outputAbsoluteIndex) == [0, 1, 2, 3, 4, 5])
        #expect(recipe.encoders == ["flac", "aac"])
        #expect(recipe.warnings.isEmpty)
    }

    @Test func aSmallExtraIsReencoded() throws {
        let recipe = try RecipeResolver.resolve(.featurette, with: .household)
        #expect(recipe.video?.rule == "small-extras")
        #expect(
            recipe.video?.action
                == .encode(
                    EncodeSettings(
                        codec: "libx264",
                        preset: "slow",
                        crf: 22,
                        pixelFormat: "yuv420p",
                        filters: [.deinterlace(.auto)]
                    )
                )
        )
        #expect(recipe.audio.map(\.rule) == ["#5"])
    }

    @Test func aResolutionMakesTheOutputItsProfileNames() throws {
        var ruleset = Ruleset.household
        ruleset.outputs = [OutputPolicy(container: "mkv"), OutputPolicy(profile: "mobile", container: "matroska")]
        var mobile = SourceFacts.featurette
        mobile.profile = "mobile"
        #expect(
            try RecipeResolver.resolve(mobile, with: ruleset).output
                == OutputPolicy(profile: "mobile", container: "matroska")
        )
        #expect(
            try RecipeResolver.resolve(.featurette, with: ruleset).output == OutputPolicy(container: "mkv"),
            "no profile, the unqualified output"
        )
        var other = SourceFacts.featurette
        other.profile = "hdr"
        #expect(
            try RecipeResolver.resolve(other, with: ruleset).output == OutputPolicy(container: "mkv"),
            "a profile no output names falls back to the unqualified one"
        )
    }

    @Test func theFirstMatchingRuleWins() throws {
        // A lossless commentary: lossless-main is written first but excludes commentaries, so
        // the commentary rule decides. Reorder the two and the answer changes, which is the
        // point of order being the only precedence there is.
        var facts = SourceFacts.episode
        facts.audio[1].codec = "truehd"
        facts.audio[1].lossless = true
        let recipe = try RecipeResolver.resolve(facts, with: .household)
        #expect(recipe.audio[1].rule == "commentary")

        var reordered = Ruleset.household
        reordered.rules[1].conditions = [Condition(.audioLossless, .equal("true"))]
        let byLossless = try RecipeResolver.resolve(facts, with: reordered)
        #expect(byLossless.audio[1].rule == "lossless-main")
    }

    @Test func aStreamNoRuleDecidesIsAnError() {
        var ruleset = Ruleset.household
        ruleset.rules.removeLast(3)
        #expect(throws: ResolutionError(kind: .video, sourceIndex: 1, facts: "h264 1920x1080")) {
            try RecipeResolver.resolve(.episode, with: ruleset)
        }
        ruleset.rules.append(Rule(scope: .video, action: .copy))
        #expect(throws: ResolutionError(kind: .audio, sourceIndex: 3, facts: "ac3 2ch en main")) {
            try RecipeResolver.resolve(.episode, with: ruleset)
        }
    }

    @Test func aDroppedStreamRenumbersWhatFollowsAndWarnsAboutAMappedOne() throws {
        var ruleset = Ruleset.household
        ruleset.rules.insert(
            Rule(
                id: "no-lossless",
                scope: .audio,
                conditions: [Condition(.audioLossless, .equal("true"))],
                action: .drop
            ),
            at: 0
        )
        ruleset.rules.insert(
            Rule(
                id: "no-forced",
                scope: .subtitle,
                conditions: [Condition(.subtitleForced, .equal("true"))],
                action: .drop
            ),
            at: 0
        )
        let mappings = [
            TrackMapping(feature: "commentary1", audio: 2), TrackMapping(feature: "music1", audio: 1),
            TrackMapping(feature: "signs", subtitle: 2),
        ]
        let recipe = try RecipeResolver.resolve(.episode, with: ruleset, mappings: mappings)
        #expect(recipe.layout.kinds == [.video, .audio, .audio, .subtitle])
        #expect(recipe.layout.outputIndex(of: .audio, sourceIndex: 2) == 1)
        #expect(recipe.layout.outputIndex(of: .audio, sourceIndex: 3) == 2)
        #expect(recipe.layout.outputIndex(of: .audio, sourceIndex: 1) == nil)
        #expect(recipe.tracks(for: mappings) == [TrackMapping(feature: "commentary1", audio: 1)])
        #expect(
            recipe.warnings == [
                "feature music1 is mapped to audio 1, which this recipe drops",
                "feature signs is mapped to subtitle 2, which this recipe drops",
            ]
        )
        #expect(recipe.kept.map(\.rule) == ["#6", "commentary", "#7", "#8"])
    }

    @Test func aRecipeSurvivesJSON() throws {
        let recipe = try RecipeResolver.resolve(
            .featurette,
            with: .household,
            mappings: [TrackMapping(feature: "c", audio: 1)]
        )
        let data = try JSONEncoder().encode(recipe)
        #expect(try JSONDecoder().decode(Recipe.self, from: data) == recipe)
    }

    /// One source audio stream and what is done with it.
    struct Track {
        var codec: String
        var channels: Int
        var role = AudioRole.main
        var original: Bool? = true
        var action = Action.encode(EncodeSettings(codec: "flac"))
    }

    /// The default chosen for an output of these tracks, each decided by a rule of its own.
    private func chosen(_ tracks: Track..., asking: OutputPolicy.DefaultAudio? = .best) throws -> Int? {
        let audio = tracks.enumerated().map { position, track in
            AudioFacts(
                index: position + 1,
                absoluteIndex: position,
                codec: track.codec,
                lossless: AudioFacts.isLossless(codec: track.codec, profile: nil),
                channels: track.channels,
                role: track.role,
                original: track.original
            )
        }
        let rules = tracks.enumerated().map { position, track in
            Rule(
                scope: .audio,
                conditions: [Condition(.audioIndex, .equal(String(position + 1)))],
                action: track.action
            )
        }
        let ruleset = Ruleset(name: "t", rules: rules, outputs: [OutputPolicy(defaultAudio: asking)])
        return try RecipeResolver.resolve(SourceFacts(audio: audio), with: ruleset).defaultAudio
    }

    @Test func theDefaultIsTheBestMainStreamInTheOriginalLanguage() throws {
        let stereo = Track(codec: "pcm_s24le", channels: 2)
        let surround = Track(codec: "pcm_s24le", channels: 6)
        #expect(try chosen(stereo, surround) == 2, "a surround mix after a stereo one")
        #expect(try chosen(stereo, surround, asking: nil) == nil, "an output that does not ask")
        #expect(try chosen(surround, surround) == 1, "the earlier of equals")

        let dub = Track(codec: "pcm_s24le", channels: 6, original: false)
        #expect(try chosen(dub, stereo) == 2, "a larger dub")
        #expect(try chosen(stereo, dub, dub) == 1)
        let unknown = Track(codec: "pcm_s24le", channels: 6, original: nil)
        let unknownStereo = Track(codec: "pcm_s24le", channels: 2, original: nil)
        #expect(try chosen(unknownStereo, unknown) == 2, "no language known")
        #expect(try chosen(dub, unknownStereo) == 1, "none known to be the original, so all are considered")

        let score = Track(codec: "pcm_s24le", channels: 6, role: .isolatedMusic)
        #expect(try chosen(stereo, score) == 1, "an isolated score")
        #expect(try chosen(score) == nil, "no main stream")
        #expect(try chosen(stereo, Track(codec: "truehd", channels: 8, action: .drop)) == 1, "one that is dropped")
    }

    /// A stream is scored as the output will have it, not as the source does.
    @Test func aStreamIsScoredAsTheOutputHasIt() throws {
        let atmos = Track(codec: "truehd", channels: 8, action: .copy)
        #expect(try chosen(Track(codec: "pcm_s24le", channels: 8), atmos) == 2, "TrueHD copied beside FLAC")
        let made = Track(codec: "truehd", channels: 8)
        #expect(try chosen(Track(codec: "pcm_s24le", channels: 8), made) == 1, "TrueHD made FLAC is FLAC")
        let lossy = Track(codec: "truehd", channels: 8, action: .encode(EncodeSettings(codec: "aac")))
        #expect(try chosen(lossy, Track(codec: "flac", channels: 6, action: .copy)) == 2, "100 for 8ch AAC, 150")
        let downmixed = Track(codec: "flac", channels: 8, action: .encode(EncodeSettings(codec: "flac", channels: 2)))
        #expect(try chosen(downmixed, Track(codec: "flac", channels: 6, action: .copy)) == 2)
        let lossySurround = Track(codec: "ac3", channels: 6, action: .copy)
        #expect(try chosen(lossySurround, Track(codec: "flac", channels: 7, action: .copy)) == 2)
    }
}
