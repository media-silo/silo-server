<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: The default audio stream is flagged
For a recipe with a `defaultAudio`, the argument list SHALL carry, directly before `-map_metadata 0` and any
titles, `-disposition:a:<n> +default` for that stream and `-disposition:a:<n> -default` for every other audio
stream of the output, `<n>` its place among them from zero, whether the stream is copied or encoded, so that
each keeps its other flags. For a recipe without one the list SHALL carry none of these. `silo-ctl encode` SHALL
print the choice as `default -> audio <n>`, `<n>` its place in the output from one.

#### Scenario: the flag moved to a copied stream
- **WHEN** a recipe drops audio 1, makes FLAC of audio 2, copies audio 3, and its `defaultAudio` is 3
- **THEN** the list carries `-disposition:a:0 -default` and `-disposition:a:1 +default`

#### Scenario: another flag kept
- **WHEN** the source flags audio 1 `default` and audio 2 `comment`, and the recipe chooses audio 2
- **THEN** the output's audio 1 is not flagged `default`, and its audio 2 is flagged `default` and `comment`

Pinned by: `Tests/EncoderTests/ArgumentsTests.swift` (`theDefaultAudioStreamIsFlagged`),
`Tests/EncoderTests/IntegrationTests.swift` (`theDefaultFlagIsMovedAndTheOthersKept`). What `silo-ctl` prints is
pinned by nothing.
