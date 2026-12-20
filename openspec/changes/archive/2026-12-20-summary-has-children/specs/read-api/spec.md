<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: A summary says whether its container has children
A `ContainerSummary`, wherever one is served, SHALL carry `hasChildren`: whether the summary's library
holds any container beneath it, listed or not, so that a client drawing a tree knows which containers
open without reading each.

#### Scenario: a season and its episode
- **WHEN** a library holds a season with one episode container beneath it, and its containers are listed
  and the season read
- **THEN** the season's summary carries `"hasChildren":true`, and the episode's, among the season's
  children, `"hasChildren":false`

Pinned by: `Tests/SiloTests/ServerTests.swift` (`aSummarySaysWhetherItHasChildren`),
`Tests/SiloStoreTests/IndexTests.swift` (`aScanIndexesWhatThePlacerWrote`).
