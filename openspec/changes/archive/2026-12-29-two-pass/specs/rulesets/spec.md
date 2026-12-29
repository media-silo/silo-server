<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: A video encode may take two passes
An `<encode>` MAY carry `passes`, whose only value SHALL be `2`: the video is measured by a first pass and
encoded to its `bitrate` by a second. Without it an encode takes one pass. The document SHALL be refused, in
these words, when:

| Case | Refusal |
|---|---|
| `passes` is anything but `2` | `<encode passes="<value>"> is not a value this reader accepts` |
| the rule is an audio or a subtitle rule | `rule <rule>: only a video encode takes two passes` |
| the encode has a `crf` | `rule <rule>: two passes aim at a bitrate, and take no crf` |
| the encode has no `bitrate` | `rule <rule>: two passes need a bitrate` |
| the codec is neither `libx264` nor `libx265` | `rule <rule>: two passes are made with libx264 or libx265, not <codec>` |

#### Scenario: an average bitrate in two passes
- **WHEN** a `<video>` rule's action is `<encode codec="libx265" preset="fast" bitrate="15000k" passes="2"/>`
- **THEN** the ruleset reads, and a stream the rule decides is encoded in two passes at 15000k

#### Scenario: two passes at a constant quality
- **WHEN** a `<video>` rule named `film` encodes with `crf="20" passes="2"`
- **THEN** the ruleset is refused with `rule film: two passes aim at a bitrate, and take no crf`

#### Scenario: an encoder that is not known to take them
- **WHEN** a `<video>` rule named `film` encodes with `codec="hevc_videotoolbox" bitrate="8000k" passes="2"`
- **THEN** the ruleset is refused with
  `rule film: two passes are made with libx264 or libx265, not hevc_videotoolbox`

Pinned by: `Tests/SiloKitTests/RulesetFileTests.swift` (`aVideoEncodeMayTakeTwoPasses`,
`twoPassesThatCannotBeMadeAreRefused`).
