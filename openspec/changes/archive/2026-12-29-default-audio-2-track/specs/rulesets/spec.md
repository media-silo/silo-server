<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: An output may ask for its best audio track to be the default
An `<output>` MAY carry `defaultAudio`, whose only value SHALL be `best`: the output's default audio stream is
chosen as [recipes](../recipes/spec.md) describes. Any other value SHALL be refused as a value the reader does
not accept. Without it, the output's streams keep the source's `default` flags.

#### Scenario: the best track asked for
- **WHEN** a ruleset holds `<output container="mkv" defaultAudio="best"/>`
- **THEN** it reads, and each recipe made for that output has its default audio stream chosen

#### Scenario: a value it does not take
- **WHEN** a ruleset holds `<output defaultAudio="first"/>`
- **THEN** it is refused with `<output defaultAudio="first"> is not a value this reader accepts`

Pinned by: `Tests/SiloKitTests/RulesetFileTests.swift` (`anOutputMayAskForItsBestAudioTrack`).
