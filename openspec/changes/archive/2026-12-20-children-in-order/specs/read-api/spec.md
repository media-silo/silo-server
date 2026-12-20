<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: A container's children are served in its own order
The `children` of a `Container` in the read answers SHALL be in the order the container's sequences, and
then its extras, first name them, which is the order their folders are numbered in. A child the
container does not name SHALL come after those it does, by display title.

#### Scenario: a season whose episodes are not in title order
- **WHEN** a season whose sequence holds "Reckoning" and then "Aldhani" is read
- **THEN** its children are "Reckoning" and then "Aldhani"

Pinned by: `Tests/SiloTests/ServerTests.swift` (`aSeasonListsItsEpisodesInItsOwnOrder`),
`Tests/SiloStoreTests/IndexTests.swift` (`childrenComeInTheOrderTheirParentNamesThem`).
