<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: The output's tracks are titled
Given titles for the output's streams, the argument list SHALL carry
`-metadata:s:<specifier> title=<title>` for each, directly before `-map_metadata 0`, the specifier the
stream's kind and place as its other options have it, and the title empty for a stream that is to have
none, which removes the source's. Given no titles, the list SHALL carry none of these, and the source's
titles are copied.

#### Scenario: one title given and one removed
- **WHEN** output audio 1 is to have no title and output audio 2 is titled `Q&A Commentary`
- **THEN** the list carries `-metadata:s:a:0 title=` and `-metadata:s:a:1 title=Q&A Commentary`

Pinned by: `Tests/EncoderTests/ArgumentsTests.swift` (`theOutputsTracksAreTitled`), and `Tests/SiloTests/JobTests.swift`
(`aSpanOfOneHeldSourceAndAWholeFetchedOneAreEncodedAsOneInput`) for what `ffmpeg` makes of them.
