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

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`eachLibrarysOutOfDateIsReadWithWhatIsStillToCheck`,
`eachLibrarysPendingActionsAreReadAndComparedWithSmddbByDigest`),
`Tests/SiloAdminTests/ConsoleModelTests.swift` (`pendingActionsAreCountedPagedAndAMissingGroupForgottenWhole`,
`aPendingSectionLeftOpenIsOpenAtTheNextLaunch`),
`Tests/SiloTests/CheckTests.swift` (`aDraftsImpactIsWhatTheCheckFindsOnceItIsInForce`). The pane
itself, and the actions that hand over to the Libraries section, are pinned by nothing yet, as the
rest of the shell is.
