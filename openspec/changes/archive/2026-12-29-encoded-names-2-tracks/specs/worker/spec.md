<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: The titles a claim carries are written and checked
A worker whose claim carries track titles SHALL encode with them, as [encoding](../encoding/spec.md)
describes, and `namesMatched` SHALL then also say whether each of the output's audio and subtitle streams
has the title the claim gave it, or none where the claim gave none.

#### Scenario: a commentary is titled
- **WHEN** a worker encodes a job whose claim titles output audio 2 `Q&A Commentary`
- **THEN** the output's second audio stream has that title, and the result says the names matched

Pinned by: `Tests/SiloTests/JobTests.swift` (`aSpanOfOneHeldSourceAndAWholeFetchedOneAreEncodedAsOneInput`,
`namesThatDidNotArriveAreReportedAndFailNothing`).
