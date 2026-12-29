<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: The default audio stream is checked, and never fails the encode
From the probe it makes of the output, a worker SHALL report `defaultMatched` in the result of a job whose recipe
has a `defaultAudio`: whether that audio stream is flagged `default` and no other audio stream is. One that does
not match SHALL be logged and reported, and SHALL NOT fail the job. The result of a recipe without a
`defaultAudio`, and of a node that does not know of it, carries no `defaultMatched`.

#### Scenario: the best track is the default
- **WHEN** a worker encodes a recipe whose `defaultAudio` is 2, from a source flagging audio 1
- **THEN** the output's second audio stream alone is flagged `default`, and the result says the default matched

Pinned by: `Tests/SiloTests/JobTests.swift` (`theBestAudioTrackIsTheOutputsDefault`, and
`namesThatDidNotArriveAreReportedAndFailNothing`, for a default that did not match),
`Tests/EncoderTests/ArgumentsTests.swift` (`theDefaultAudioStreamIsFlagged`).
