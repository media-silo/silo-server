<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: A claim carries a title for each of the output's tracks
A claim's answer SHALL carry, for each audio and subtitle stream of the recipe's layout, by kind and
output index, its title or that it has none. The title SHALL be the first there is of: the binding's name
for the source stream; the title of the feature the binding maps to it, as the container in the library
gives it when the job is claimed, or as the binding's copy does when the library's cannot be read; and,
when the recipe copies the stream, the source's title. A name for a stream the recipe drops SHALL be left
out.

#### Scenario: a commentary after a dropped track
- **WHEN** a binding names audio 4 `Q&A Commentary` and the recipe drops audio 2
- **THEN** the claim titles output audio 3 `Q&A Commentary`

#### Scenario: a feature's own title
- **WHEN** audio 3 is mapped to a feature titled `Director's Commentary` and the binding does not name it
- **THEN** the claim titles that track `Director's Commentary`

#### Scenario: a title that may no longer be true
- **WHEN** a track its source titles `Surround 5.1` is encoded to two channels and nothing else names it
- **THEN** the claim says the track has no title

Pinned by: `Tests/SiloKitTests/BindingTests.swift` (`aTrackIsTitledByTheFirstThatNamesIt`), `Tests/SiloTests/JobTests.swift`
(`aClaimTitlesTheOutputsTracks`), `Tests/SiloClientTests/SiloClientTests.swift` (`aJobIsMadeFromARecipeAndAClaimCarriesItsSegments`).
