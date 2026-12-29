<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: The default audio stream is the best main one in the original language
For an output that asks for its best audio track, the resolver SHALL choose one source audio stream and record
it in the recipe as `defaultAudio`, by its index among the source's audio streams. It SHALL consider the streams
the recipe keeps whose role is `main`; of those, the ones whose `original` is true, or all of them when none is;
and choose the one with the highest score, the earliest of equals. A stream's score SHALL be the sum of a score
for its codec — 200 for TrueHD, 100 for any other lossless codec, 0 for a lossy one — and one for its channels
— 100 for eight or more, 75 for seven, 50 for six, 0 for fewer — both as the output will have them: the source's
for a stream copied, and for one encoded, the encoder's codec and the encode's `channels`, or the source's when
it names none. When the recipe keeps no `main` audio stream it SHALL choose none, and the source's flags stand.

#### Scenario: a surround mix after a stereo one
- **WHEN** a recipe makes FLAC of a two-channel main stream and then a six-channel one, both in the original
  language
- **THEN** its `defaultAudio` is 2

#### Scenario: an object track copied
- **WHEN** a recipe makes FLAC of an eight-channel PCM stream, and copies an eight-channel TrueHD stream after it
- **THEN** its `defaultAudio` is 2

#### Scenario: a larger dub
- **WHEN** the original language is `ja`, and a recipe keeps a two-channel FLAC stream in `ja` and a six-channel
  one in `en`
- **THEN** its `defaultAudio` is the stream in `ja`

#### Scenario: an isolated score
- **WHEN** a recipe keeps a two-channel main stream and a six-channel one whose role is `isolatedMusic`, both FLAC
- **THEN** its `defaultAudio` is the main stream

#### Scenario: no language known
- **WHEN** a binding gives no original language, and a recipe keeps main streams in two languages
- **THEN** both are considered, and the one with the higher score is chosen

#### Scenario: equals
- **WHEN** two main streams in the original language have the same score
- **THEN** the earlier is chosen

Pinned by: `Tests/SiloKitTests/ResolverTests.swift` (`theDefaultIsTheBestMainStreamInTheOriginalLanguage`,
`aStreamIsScoredAsTheOutputHasIt`).

### Requirement: A presentation whose default audio would be another is out of date
The background check SHALL also hold a placed presentation out of date when its rules would now choose a default
audio stream other than the one its recipe recorded, or choose one where the recipe recorded none, the reason
naming both, as `default audio: 1 → 2`, with `source` for a recipe that recorded none. That an output has come
to ask for its best audio track, or has ceased to, SHALL NOT by itself be a different output policy: what is
compared is the stream chosen.

#### Scenario: an output that comes to ask
- **WHEN** a presentation was made by an output with no `defaultAudio`, the output is given `best`, and audio 2
  is chosen
- **THEN** the presentation is out of date, the reason `default audio: source → 2`

#### Scenario: the same choice
- **WHEN** a ruleset's rules change and the choice for a presentation, and every decision, is what its recipe
  recorded
- **THEN** the presentation is current

Pinned by: `Tests/SiloTests/CheckTests.swift` (`anotherDefaultAudioLeavesThePresentationOutOfDate`).
