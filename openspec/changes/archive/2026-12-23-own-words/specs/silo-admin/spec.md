<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## MODIFIED Requirements

### Requirement: A container's own fields are edited in a form, as a draft kept on this Mac
SiloAdmin SHALL edit a container's own fields in a form: its title, year, type, type label, outline,
whether it is listed, and its external references; and its alternatives, features, sequences, items
and extras, each added, edited, removed and reordered. An outline attributed to a provider SHALL be
shown with its attribution: editing the text SHALL keep the attribution, removing the outline SHALL
remove it. An outline written or changed in a draft while it is attributed to no provider SHALL be
attributed to the provider `operator`, with the value `operator` and the day it was written as its
`read`. The operator MAY say that an outline attributed to another provider, or to none, is their own
words, which SHALL attribute it to `operator`, and MAY say that one attributed to `operator` is not,
which SHALL remove its attribution alone; the console SHALL confirm either with them first. An outline
with no attribution that the operator has neither changed nor claimed, or has put back as it was, SHALL
be given none. Text that does not read as a container SHALL change no attribution until it reads again. An
alternative's outline SHALL be treated as the container's is, and SHALL keep its attribution when the
alternative is given another id. A new container's form in a walk SHALL do the same. A draft SHALL keep its attributions of the container's own fields, and its store SHALL
carry them. An edit SHALL be a draft, kept on this Mac for the silo by its `ServerID`, the library
and the container, with the digest of the sidecar it was based on, saved a moment after the operator
stops editing so that it outlives the section, its refresh and the app. A draft whose library's
sidecar has changed since SHALL be marked behind. As the operator types, and a moment after they
stop, the console SHALL ask the silo for a dry run of the draft and show its findings. Before a
draft is stored, the console SHALL show its document's difference from the sidecar it was based on,
and the findings. While a store is under way the console SHALL say so, and SHALL NOT send another.
A store SHALL name its base; a 409 SHALL keep the draft, show the sidecar that
landed and how it differs from the base, and offer to re-base the draft on it or discard it, and the
console SHALL NOT merge; a 422 SHALL keep the draft and show the findings that refused it. A draft
SHALL end only when it is stored or discarded, or its silo forgotten.

#### Scenario: an edit left overnight
- **WHEN** the operator corrects a container's year, quits the app before storing, and opens
  it again
- **THEN** the draft is there for the container, with the correction

#### Scenario: someone edited first
- **WHEN** the operator stores a draft and the container's sidecar was changed from another Mac
  after the draft was based on it
- **THEN** the draft is kept, the sidecar that landed and its difference from the base are
  shown, and the operator may re-base the draft or discard it

#### Scenario: an edit the silo refuses
- **WHEN** the operator removes an alternative two of the library's presentations are of
- **THEN** the dry run's findings name both presentations before anything is stored

#### Scenario: an attributed outline reworded
- **WHEN** the operator rewords an outline the library's sidecar attributes to TMDb, and stores the
  draft
- **THEN** the sidecar holds the reworded outline, still attributed to TMDb

#### Scenario: an attribution removed alone
- **WHEN** the operator says that an outline attributed to `operator` is not their own words, confirms
  it, and stores the draft
- **THEN** the sidecar holds the outline as it was, with no attribution

#### Scenario: an outline written by the operator
- **WHEN** the operator writes an outline for a film that has none, and stores the draft
- **THEN** the sidecar holds the outline, attributed to `operator` and read today

#### Scenario: an outline claimed by the operator
- **WHEN** the operator says that an outline attributed to TMDb is their own words, confirms it, and
  stores the draft
- **THEN** the sidecar holds the outline as it was, attributed to `operator`

Pinned by: `Tests/SiloAdminKitTests/OutlineAuthorshipTests.swift` (`anOutlineTheOperatorWritesIsTheirs`,
`anEditIsReadOnceItsTextReadsAgainstWhatLastDid`, `anOutlineIsClaimedAndGivenUp`,
`anAlternativeGivenAnotherIdKeepsItsOutlinesAttribution`, `anOutlineWrittenInAWalksNewContainerIsTheirs`),
`Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aLibrarysContainersAreBrowsedAndEditedFromTheConsole`,
`anAttributedOutlineIsKeptThroughAnEdit`), `Tests/SiloAdminTests/ConsoleModelTests.swift`
(`aStoredNameIsShownInTheTreeAtOnce`). The form, the saving a moment after the
operator stops, the dry run as they type and the review are pinned by nothing yet, as the rest of
the shell is.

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
  finished and no other begun. A container whose outline attributed to
  `operator`, or an alternative's, is all that differs, and one with such an outline of an alternative
  that smddb's record does not have, SHALL likewise stay the library's, with the reason said. The
  containers smddb lacks SHALL NOT be proposed by it.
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
library's sidecar attributes to a provider whose content is not CC0, other than `operator`, which smddb
never takes, SHALL be no difference: the library's container is compared as smddb may take it, with each such field as
smddb's record holds it. To learn which of a library's containers differ, the console SHALL compare
the library's digests, as the silo answers them, with the digest of each of the clone's containers as
SmdKit's `ContainerFile` writes it, less the fields the library's digest names as omitted, and SHALL
read in full only the containers whose digests differ, to say how they differ. Wherever the console
takes smddb's record of a container the library holds, as an edit draft or in *Update All…*, each such
field, and each attributed to `operator`, SHALL keep the library's value and its attribution, and every other of the container's own fields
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

#### Scenario: a record taken over the operator's own words
- **WHEN** a library's film has another year than smddb's record and an outline its sidecar attributes
  to `operator`, and the operator takes smddb's record, which has an outline of its own
- **THEN** the film has smddb's year, keeps its outline and the attribution, and still differs from
  smddb's record by the outline

#### Scenario: a large library compared
- **WHEN** a library holds two thousand containers, of which three differ from the clone
- **THEN** the console reads the library's digests and those three containers, and no other

Pinned by: `Tests/SiloAdminKitTests/OutlineAuthorshipTests.swift` (`takingARecordKeepsTheOperatorsWords`),
`Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aLibrarysContainersStandAgainstSmddb`, `eachLibrarysPendingActionsAreReadAndComparedWithSmddbByDigest`,
`smddbsRecordIsTakenForEachContainerThatDiffersAndARefusalIsAnOutcome`,
`anAlternativesOutlineIsAttributedAsTheContainersIs`).
The setting and the reading again are pinned by nothing yet, as the rest of the shell is.

### Requirement: A library's container is proposed to smddb from its sidecar
SiloAdmin SHALL propose a library's container to smddb by contributing, through the clone, the
container's own fields as that library's sidecar says them, as a repository document. In each
container it contributes, a field the library's sidecar attributes to a provider whose content is not CC0, other than `operator`, SHALL take
instead the value the clone's record of the same id holds, or none when the clone has no record, and
the console SHALL list each field it left out with its provider. A field attributed to a provider whose
content is CC0, as Wikidata's is, or to `operator`, whose words are theirs to give, SHALL be contributed as it stands, and is not left out. Before it contributes, the console
SHALL show the document's difference, as it will be contributed, from the clone's record of the same
id, or say the clone has none, and SHALL offer with it, chosen, the containers it names that the
clone does not hold, as children beneath it or through a ref, from the library's sidecars; one the
library does not hold either SHALL be shown as the reason the contribution would be refused. After
it contributes, the console SHALL say which files it wrote in the clone. The library's sidecar SHALL
NOT change, and the document SHALL carry none of the library's presentations, children's paths or
rules.

#### Scenario: a container created in the console proposed
- **WHEN** the operator proposes a container that was created in the console and is not in the
  clone
- **THEN** the console shows that the clone has no record of it, writes its file into the clone's
  containers, and says which file it wrote

#### Scenario: a correction proposed
- **WHEN** the operator proposes a container whose year was corrected in the library
- **THEN** the difference shown is the year, and the clone's file carries the corrected year and
  none of the library's presentations

#### Scenario: an attributed outline proposed
- **WHEN** the operator proposes a container whose outline the library attributes to TMDb, and the
  clone has no record of it
- **THEN** the review lists the outline as left out, attributed to TMDb, and the file written into
  the clone carries no outline

#### Scenario: an attributed outline over smddb's own
- **WHEN** the operator proposes a container whose outline the library attributes to TMDb, and the
  clone's record of it has an outline of its own
- **THEN** the difference shown has no change to the outline, and the clone's file keeps its own
  outline

#### Scenario: an outline attributed to Wikidata proposed
- **WHEN** the operator proposes a container whose outline the library attributes to Wikidata, and
  one of whose alternatives' outlines it attributes to TMDb
- **THEN** the contribution carries the container's outline as it stands and no outline for the
  alternative, and lists only the alternative's outline as left out

#### Scenario: the operator's own words proposed
- **WHEN** the operator proposes a container whose outline the library attributes to `operator`
- **THEN** the contribution carries the outline as it stands, and does not list it as left out

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aLibrarysContainerIsProposedToSmddb`,
`anAttributedFieldIsLeftOutOfAContribution`, `aFieldAttributedToACC0ProviderIsContributed`). The review before contributing is pinned by nothing yet,
as the rest of the shell is.
