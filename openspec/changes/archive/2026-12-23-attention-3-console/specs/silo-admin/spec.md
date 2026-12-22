<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## RENAMED Requirements

- FROM: `### Requirement: The console shows a library's out-of-date presentations`
- TO: `### Requirement: The console's Pending Actions section lists what each library needs, with what settles it`

## MODIFIED Requirements

### Requirement: The console's Pending Actions section lists what each library needs, with what settles it
SiloAdmin's Pending Actions section, which takes the place of Out of Date, SHALL list, for each
library of a silo classified with access, what the library needs in three sections, each entry with the action that settles it, and SHALL count every
section's entries beside the library and the section's own name.

- **Rules:** the library's out-of-date presentations as the silo's report gives them — each with its
  container and item, the stack that made it and the stack it was checked against, the streams that
  would change from what to what, and whether every source of its binding has a copy — grouped by
  the container at the top of the library they are under, and how many of the library's presentations
  are still to be checked. Each group SHALL open its container. The section SHALL make nothing again.
- **smddb:** the containers the library holds whose ids the console's clone of smddb does not hold,
  grouped under the highest of them above each and offered to be proposed, as proposing that one
  proposes those beneath it; and those whose digests differ from smddb's record, each offered to be
  compared in the library, where it is then taken from smddb or proposed. A field smddb never takes SHALL be no difference. With no clone named, the section SHALL say so, as the
  smddb actions do.
- **Disk:** the library's attention as the silo answers it — its missing containers, each offered to
  be forgotten or opened in the tree, and its last walk's findings by kind, each with its kind's
  action: laying the library out again for `layoutName`, reading the content again for
  `attributionExpired`, and opening the container to be fixed by hand for any other kind. A group
  SHALL be one entry, its action taken for the whole group, as forgetting a missing season forgets
  the episodes missing beneath it.

The section SHALL read, when it opens and at the console's cadence while it is open, each library's
out-of-date report, its digests and its attention's counts with the first page of its entries, and
SHALL read the rest of the entries a page at a time as the operator scrolls to them; a group read
across two pages SHALL be one entry. The section's own name SHALL count what every library needs.
Forgetting a container SHALL be confirmed by the operator, naming the containers it forgets.

#### Scenario: a check under way
- **WHEN** the silo's background check has twelve presentations still to check in a library
- **THEN** the library's rules section shows the out-of-date presentations found so far, and says
  twelve are still to be checked

#### Scenario: a season missing with its episodes
- **WHEN** a library's season is missing as `gone` with its three episodes missing beneath it
- **THEN** the library's disk section shows one entry, the season, holding its three episodes, and
  forgetting it asks the operator to confirm forgetting all four

#### Scenario: a container smddb lacks
- **WHEN** a library holds a container made in the console with a provisional id, which the clone
  does not hold
- **THEN** the library's smddb section lists it, offered to be proposed

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`eachLibrarysOutOfDateIsReadWithWhatIsStillToCheck`,
`eachLibrarysPendingActionsAreReadAndComparedWithSmddbByDigest`),
`Tests/SiloAdminTests/ConsoleModelTests.swift` (`pendingActionsAreCountedPagedAndAMissingGroupForgottenWhole`),
`Tests/SiloTests/CheckTests.swift` (`aDraftsImpactIsWhatTheCheckFindsOnceItIsInForce`). The pane
itself, and the actions that hand over to the Libraries section, are pinned by nothing yet, as the
rest of the shell is.

### Requirement: The console reads smddb from a clone on this Mac, and never commits to it
SiloAdmin's settings SHALL name a folder on this Mac as a clone of smddb's data repository, and
the console SHALL read it through SmdKit's `LocalRepository`, reading it again when the app becomes
active and when the operator asks. The console SHALL NOT clone, pull, commit or push. With no
folder named, or one whose containers cannot be read, the console's smddb actions SHALL be
unavailable and SHALL say why. For each container a library holds, the browser SHALL say whether
the clone holds the same id and, when it does, whether the library's own fields match smddb's
record or differ from it, comparing the two documents without asking the silo. A field the
library's sidecar attributes to a provider whose content is not CC0, which smddb never takes, SHALL
be no difference: the library's container is compared as smddb may take it, with each such field as
smddb's record holds it. To learn which of a library's containers differ, the console SHALL compare
the library's digests, as the silo answers them, with the digest of each of the clone's containers as
SmdKit's `ContainerFile` writes it, less the fields the library's digest names as omitted, and SHALL
read in full only the containers whose digests differ, to say how they differ.

#### Scenario: a container corrected in the library
- **WHEN** the operator has corrected a container's year in a library, and the clone holds the
  container with the old year
- **THEN** the browser says the library's container differs from smddb's record

#### Scenario: no clone named
- **WHEN** the console's settings name no clone
- **THEN** the smddb actions are unavailable, and say that no clone is named

#### Scenario: an outline read from TMDb
- **WHEN** a library's film carries an outline its sidecar attributes to TMDb, and smddb's record of
  the film holds another outline and is otherwise the same
- **THEN** the browser says the film matches smddb's record, and the smddb section does not list it

#### Scenario: a large library compared
- **WHEN** a library holds two thousand containers, of which three differ from the clone
- **THEN** the console reads the library's digests and those three containers, and no other

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aLibrarysContainersStandAgainstSmddb`, `eachLibrarysPendingActionsAreReadAndComparedWithSmddbByDigest`).
The setting and the reading again are pinned by nothing yet, as the rest of the shell is.
