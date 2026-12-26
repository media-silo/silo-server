<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: A claim carries the output's chapters
A claim's answer SHALL carry the joined media's chapters, each with its start, its end when known and
its title when it has one, the binding's name standing in place of the source's title, when the binding
names a chapter or is not made from one whole source. Otherwise it SHALL carry none, and the node copies
the source's.

#### Scenario: a named chapter
- **WHEN** a node claims a job whose binding is one whole source of three chapters and names the first
  `Opening`
- **THEN** the answer carries three chapters, the first titled `Opening` and the others as the source
  titles them

#### Scenario: nothing to say
- **WHEN** a node claims a job whose binding is one whole source and names no chapter
- **THEN** the answer carries no chapters

Pinned by: `Tests/SiloTests/JobTests.swift` (`aClaimPrefersWhatTheNodeHoldsAndHandsOverEachSpan`, `aClaimOfOneWholeSourceCarriesChaptersOnlyWhenTheyAreNamed`), `Tests/SiloClientTests/SiloClientTests.swift` (`aJobIsMadeFromARecipeAndAClaimCarriesItsSegments`).
