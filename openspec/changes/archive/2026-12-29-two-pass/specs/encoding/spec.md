<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: An encode of two passes is two argument lists
A recipe whose video takes two passes SHALL give two argument lists, to be run in order, for a statistics
path given with the input and output; any other recipe SHALL give one, as before. The second list SHALL be
the recipe's one list with the second pass's options added to the video's. The first SHALL take the same
input, map the video stream alone, carry the same options for it with the first pass's in place of the
second's, take no chapters file, and end `-f null -`. The options SHALL be, addressed to `v:0`:

- for `libx264`, `-pass 1 -passlogfile <path> -fastfirstpass 0`, then `-pass 2 -passlogfile <path>`;
- for `libx265`, one `-x265-params` holding the rule's own `x265-params` option, when it has one, followed by
  `slow-firstpass=1`, `stats=<path>` and `pass=1`, then `pass=2`, joined by colons, a backslash, colon or
  quote in the path escaped.

`silo-ctl encode` SHALL run both lists, keeping the statistics in a temporary folder it removes.

#### Scenario: two passes with libx265
- **WHEN** a recipe encodes the video with `libx265`, `bitrate` `15000k`, two passes and the option
  `x265-params` of `aq-mode=3`, and encodes the audio as FLAC
- **THEN** the first list maps only the video, carries
  `-x265-params:v:0 aq-mode=3:slow-firstpass=1:stats=<path>:pass=1` and ends `-f null -`, and the second maps
  both streams, carries the same with `pass=2`, and ends with the output

#### Scenario: a path with a colon
- **WHEN** the statistics path is `/work/a:b/stats.log` and the encoder is `libx265`
- **THEN** the parameters carry `stats=/work/a\:b/stats.log`

#### Scenario: one pass
- **WHEN** a recipe's video is copied, or encoded with no `passes`
- **THEN** it gives one argument list, the same as it gave before

Pinned by: `Tests/EncoderTests/ArgumentsTests.swift` (`twoPassesAreTwoArgumentLists`), `Tests/EncoderTests/IntegrationTests.swift`
(`twoPassesMeasureAndThenEncode`, for what `ffmpeg` makes of them).
