<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## MODIFIED Requirements

### Requirement: The console shows each library's containers, and a container as its library's sidecar says it
For a silo classified with access, SiloAdmin SHALL show each library's containers as a tree
beneath the library, in the section that shows the libraries, from the containers at the top of
the library down through the children each sidecar names, listed and unlisted alike, read from
the library's own container routes. A container SHALL be
shown as the library's sidecar says it: its own fields, its alternatives and features, its
sequences and extras with each item's presentations in that library — by display name, profile,
alternative and file — and the items that have none, its children, its artwork, and the
findings the library's last walk reported on its sidecar. A missing container SHALL be shown where
it was last read, labelled *Missing*, with its reason and since when, from the `missing` the silo
answers; it SHALL offer to be forgotten, and SHALL NOT be edited. The console SHALL add no reading of
its own. The section SHALL read each library's containers again at the console's cadence while
it is open, as it reads the libraries and their walks.

#### Scenario: a season with gaps
- **WHEN** the operator opens a season of which the library holds presentations of four
  episodes out of six
- **THEN** the season shows six episodes, four with their presentations and two with none

#### Scenario: a container the walk found wrong
- **WHEN** the library's last walk reported an error on a container's sidecar
- **THEN** the container shows the error in the walk's words

#### Scenario: a missing season
- **WHEN** a library's season is missing as `gone`
- **THEN** the season is shown beneath its series labelled *Missing*, with since when, and its form
  cannot be edited

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aLibrarysContainersAreBrowsedAndEditedFromTheConsole`, `aMissingContainerReadsAsMissingAndIsForgotten`),
`Tests/SiloAdminTests/ConsoleModelTests.swift` (`theLibrariesSectionKeepsItselfCurrent`),
`Tests/SiloTests/ServerTests.swift` (`theConsolesTypesReadTheSilosAnswers`). The browser itself and
its tree are pinned by nothing yet, as the rest of the shell is, and so is the *Missing* label.
