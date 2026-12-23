<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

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
  compared, which opens smddb's record as an edit draft of the library's container in the Libraries
  section, the difference shown, as the container's own *Take smddb's Record* does; the operator then
  stores it, or proposes the library's to smddb instead. A field smddb never takes SHALL be no difference. With no clone named, the section SHALL say so, as the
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
A section one act can settle entries of SHALL offer *Update All…* beside its name while it lists such an
entry, disabled while the library is unavailable:

- **smddb**, while a container differs from smddb's record, SHALL take smddb's record for every one that
  differs. The console SHALL first name them, and say that changes not yet proposed are lost, and
  SHALL store nothing until the operator confirms. It SHALL then store
  them one after another, each based on the sidecar as the silo has it then and compared again first. A
  container the silo refuses, one missing, one whose sidecar changed meanwhile and one with a draft
  kept on this Mac SHALL stay the library's, with the reason said beside it, and the rest SHALL go on. A
  failure to reach the silo SHALL stop it, and the operator MAY stop it, the container under way
  finished and no other begun. The containers smddb lacks SHALL NOT be proposed by it.
- **Disk**, while the last walk's findings hold a `layoutName`, SHALL open laying the library out again,
  as that entry's own action does. It SHALL forget nothing.
- **Rules** SHALL offer none, since the section makes nothing again.

Each library's sections SHALL be open or closed as the operator last left them, kept on this Mac
between launches. Forgetting a container SHALL be confirmed by the operator, naming the containers it
forgets.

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

#### Scenario: every differing container taken
- **WHEN** four of a library's containers differ from smddb's record, the silo refuses the first, and the
  second has a draft kept on this Mac, and the operator confirms *Update All…* in the smddb section
- **THEN** the last two are taken, and the first two stay the library's, each with its reason

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`eachLibrarysOutOfDateIsReadWithWhatIsStillToCheck`,
`eachLibrarysPendingActionsAreReadAndComparedWithSmddbByDigest`,
`smddbsRecordIsTakenForEachContainerThatDiffersAndARefusalIsAnOutcome`),
`Tests/SiloAdminTests/ConsoleModelTests.swift` (`pendingActionsAreCountedPagedAndAMissingGroupForgottenWhole`,
`aPendingSectionLeftOpenIsOpenAtTheNextLaunch`,
`smddbsRecordsAreTakenOneAfterAnotherPastARefusalAndAKeptDraft`),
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
read in full only the containers whose digests differ, to say how they differ. Wherever the console
takes smddb's record of a container the library holds, as an edit draft or in *Update All…*, each such
field SHALL keep the library's value and its attribution, and every other of the container's own fields
SHALL be smddb's; an alternative the record does not have SHALL go, its outline with it.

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

#### Scenario: a record taken over an outline read from TMDb
- **WHEN** a library's film has another year than smddb's record and an outline its sidecar attributes
  to TMDb, and the operator takes smddb's record
- **THEN** the film has smddb's year, and its outline and that outline's attribution are as they were

#### Scenario: a large library compared
- **WHEN** a library holds two thousand containers, of which three differ from the clone
- **THEN** the console reads the library's digests and those three containers, and no other

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aLibrarysContainersStandAgainstSmddb`, `eachLibrarysPendingActionsAreReadAndComparedWithSmddbByDigest`,
`smddbsRecordIsTakenForEachContainerThatDiffersAndARefusalIsAnOutcome`,
`anAlternativesOutlineIsAttributedAsTheContainersIs`).
The setting and the reading again are pinned by nothing yet, as the rest of the shell is.

### Requirement: A container is imported from smddb into a library, beneath the nearest ancestor the library holds
SiloAdmin SHALL let the operator search the clone's containers by title and by provider id, pick a
container, and choose which of its descendants to bring, all of them chosen to begin with and those
the library already holds shown and not choosable. The console SHALL take as the parent the nearest
of the container's ancestors in smddb that the library holds, or none, and SHALL ask the silo to
make every container from just below the parent down to the ones chosen, first as a dry run whose
writes and findings it shows, and then, when the operator confirms, for real. When the parent's
sidecar does not name the next container down, the console SHALL offer to bring the parent's own
fields from smddb as an edit draft, stored as any edit is. A container the library already holds
SHALL NOT be imported: the console SHALL offer smddb's record as an edit draft of the library's
container, based on the sidecar the browser read.

#### Scenario: a season whose series the library holds
- **WHEN** the operator imports a season from smddb into a library that holds its series, whose
  sidecar names the season
- **THEN** the console creates the season and its chosen serials beneath the series, and the
  browser shows them with no presentations

#### Scenario: a series sidecar older than smddb's record
- **WHEN** the operator imports a season whose series the library holds, and the library's series
  sidecar does not name the season
- **THEN** the dry run's refusal is shown, and the console offers an edit draft of the series with
  smddb's own fields

#### Scenario: a container the library holds
- **WHEN** the operator picks in smddb a container the library already holds
- **THEN** the console offers an edit draft of the library's container whose document is smddb's,
  but for a field smddb never takes, which stays the library's, and imports nothing

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aContainerIsImportedFromSmddbBeneathTheNearestHeldAncestor`). The search and the choosing are
pinned by nothing yet, as the rest of the shell is.
