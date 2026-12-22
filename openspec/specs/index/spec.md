<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# The index

## Purpose

The index is what every read route answers from: one SQLite file in the silo's state directory,
derived from a library's sidecars, holding nothing they do not, and rebuilt from them when it is
thrown away. How the silo keeps its rulesets, the other thing in its state directory that routes
read, is [rulesets](../rulesets/spec.md).

Rationale: [Silo proposal — The index](../../../Proposals/Silo.md) — derived state, a cache
that can be thrown away; principle 1 (the `.smd` is the truth).
Documentation: [README](../../../README.md).

## Requirements

### Requirement: The index is derived state, kept as one SQLite file
The index SHALL be one SQLite file, `index.sqlite` in the state directory the silo was
configured with, opened with a five-second wait on a lock rather than a failure, so the
operator's command line and the silo may open the one file. Its schema SHALL be one table
per sidecar element the read path answers — container, item, presentation and external
reference — plus a table recording each sidecar's library, path, modification time and
size. The container row SHALL keep the sidecar's bytes, so one container's detail, or its
`.smd` projection, is one read and one parse rather than a join across tables. A container's
rows SHALL be keyed by its library and its id, since one container may be filed in several
libraries, each with a sidecar of its own: a library's walk SHALL write and remove only that
library's rows, and a container in two libraries SHALL be held twice, each as its own library's
sidecar says. The index SHALL be derived from the sidecars and from the records of the containers
that are missing, which are kept outside it, in the state directory. Deleting the file SHALL lose
nothing the sidecars and those records do not say: an index opened at the same path starts empty, and
a scan fills it again and holds each missing container as its record says. The file SHALL carry the
version of the index that made it, raised whenever the tables or what is derived into them change; a
file of another version SHALL be emptied when it is opened, so the boot's walk fills it again rather
than every write to it failing.

#### Scenario: the file can be thrown away
- **WHEN** a library is scanned into an index at a file, the file is deleted, and a fresh
  index is opened at the same path
- **THEN** the fresh index holds no containers and no presentations, and a scan of the
  library reads the sidecar again

#### Scenario: an index survives being reopened
- **WHEN** an index is opened at a file a previous index already scanned a library into
- **THEN** it answers from what the file holds — one container and one presentation for the
  fixture library

#### Scenario: one container in two libraries
- **WHEN** two libraries each hold a sidecar for one container, each with a presentation of
  its own, and the first library's sidecar is then deleted and both libraries are scanned
- **THEN** before the deletion the index holds the container once for each library, each with
  its own library's presentation, and after it holds the container for the second library as
  before, with that library's presentation, and for the first library as missing, `gone`

#### Scenario: a file an earlier version made
- **WHEN** an index is opened at a file an earlier version of the index made, whose items are not
  keyed by library
- **THEN** the index holds nothing, and a scan of the library reads the sidecar and stores its
  items

#### Scenario: a rebuilt index keeps what is missing
- **WHEN** a library's season is missing, the index's file is deleted, and the library is scanned
  into a fresh index
- **THEN** the fresh index holds the season as missing, with the reason and the time it was first
  missed that it had before

Pinned by: `Tests/SiloStoreTests/IndexTests.swift` (`theIndexIsAFileThatCanBeThrownAway`,
`aContainerInTwoLibrariesIsHeldForEach`, `anIndexAnotherVersionMadeIsRebuilt`),
`Tests/SiloStoreTests/MissingTests.swift` (`aRebuiltIndexKeepsWhatIsMissing`).

### Requirement: Boot and scans re-parse only the sidecars that changed
A scan SHALL walk a library from its top-level folders — skipping hidden files and any
folder without a `container.smd` — descending into the children each sidecar declares. A
sidecar whose recorded modification time and size are unchanged SHALL NOT be read again;
its children are taken from the index instead, and a parent that moved is corrected. One
sidecar's read SHALL replace everything the index holds for its container — row, items,
presentations, external references and sidecar record — in one write. When the sidecar named another
container when it was last read, its id changed where it stands, that write SHALL also forget the
container the index held for its folder under the old id. A container the index holds for the library
SHALL be judged by its id, once the walk is applied. It is reached when the walk reaches a sidecar
naming it, at its last path or another, and the index then holds it where it was reached. It is
forgotten when the sidecar at its last path names another container. Otherwise it is missing:
`unreached` when the container above it is missing too, or when its sidecar is still there and no
container the walk reached names it as a child; and `gone` when neither is so, its own sidecar being
what is not there. A container that is not reached through its parent's sidecar, though the index
holds it beneath that parent, SHALL NOT be reached through it. A missing container SHALL NOT be removed; its last reading SHALL be
recorded as the requirement on missing containers in [read-api](../read-api/spec.md) says, and a
container that was missing and is reached again SHALL be missing no longer. A sidecar on disk that
nothing references SHALL be reported as a warning; an unreadable sidecar, a child whose id is not
what its parent expects, and a child path that escapes its container's folder or does not
exist SHALL be reported as errors and not indexed. The scan SHALL report what it did as
counts of `read`, `unchanged`, `removed`, `missing` and `found` together with the findings: `removed`
counts the containers forgotten, `missing` those first judged missing by this walk, and `found` those
missing before it and reached by it. The server SHALL
walk every available library at boot, before the first request is answered; when a library is
added; when an unavailable library's folder returns; and every
five minutes regardless. Walks of one library SHALL NOT overlap: a walk asked for while one runs
SHALL join it and share its report, and different libraries SHALL walk independently. A walk that
finds no container at a library's top level while the index holds containers for it SHALL NOT be
applied, and the library SHALL be unavailable instead, per [read-api](../read-api/spec.md); a walk
not applied SHALL judge nothing missing. The
same incremental walk SHALL run on demand as `Indexer.scan`, and `Indexer.refresh` SHALL re-read
one container's sidecar alone, for a container already reachable; the media route SHALL call it
for a presentation whose file it finds missing, before answering. A refresh of a sidecar that is no
longer there SHALL read nothing and forget nothing, leaving the container for the walk to judge.

#### Scenario: a first scan reads everything
- **WHEN** a library of four placed containers is scanned
- **THEN** the report reads 4 and leaves 0 unchanged, and the index holds the containers in
  order, the unlisted series out of the listed roots, the serial's parent and folder as
  `0000000000000002` and `Doctor Who (1963)/01 - Season 13/01 - Pyramids of Mars`, and each
  presentation's id as the hash of its library, container, item, alternative and
  profile

#### Scenario: a second scan reads nothing
- **WHEN** the same library is scanned again unchanged
- **THEN** the report reads 0 and leaves 3 unchanged

#### Scenario: a placement's sidecar is the only one read
- **WHEN** one placement changes one of three sidecars and a scan runs
- **THEN** the report reads 1 and leaves 2 unchanged

#### Scenario: one container is refreshed
- **WHEN** `Indexer.refresh` is called on `Doctor Who (1963)/01 - Season 13/01 - Pyramids of Mars`
  after a placement wrote its sidecar
- **THEN** the report reads 1 and the index holds the container's three presentations

#### Scenario: a sidecar that disappears
- **WHEN** the `01 - Season 13` sidecar is deleted and a scan runs
- **THEN** the report's `missing` is 2 and its `removed` is 0, its findings are the error
  `child 0000000000000002 is at "01 - Season 13/container.smd", which does not exist` on the
  series and the warning `a sidecar nothing references` on the now-orphaned serial, and the
  index keeps both containers, the season missing as `gone` and the serial as `unreached`

#### Scenario: a missing container comes back
- **WHEN** the `01 - Season 13` sidecar is deleted, a scan runs, the sidecar is put back, and a scan
  runs again
- **THEN** the second report's `found` is 2, and neither the season nor the serial is missing

#### Scenario: a folder moved within the library
- **WHEN** the series' folder is renamed by hand, and a scan runs
- **THEN** the series, its season and the serial are held at their new paths, nothing is missing,
  and nothing is removed

#### Scenario: a container given a new id where it stands
- **WHEN** a serial's sidecar is given a new id in place, its season's sidecar names the new id, and
  a scan runs
- **THEN** the report reads 2 with no findings, the index holds the serial under the new id alone,
  as the season's one child with its presentation, and holds nothing under the old id

#### Scenario: a row a read before #259 left
- **WHEN** the index holds a container whose last path holds a sidecar naming another container, and
  whose own sidecar record is gone, and a scan runs
- **THEN** the report's `removed` is 1, the index holds nothing under the old id, and nothing is
  missing

#### Scenario: a change behind the server's back
- **WHEN** a sidecar is changed on disk by something other than the server
- **THEN** the next five-minute walk reads it, with nobody asking

#### Scenario: an empty mount point forgets nothing
- **WHEN** a library's folder exists but is empty, and the index holds containers for it
- **THEN** the walk is not applied, the containers remain in the index, none is missing, and the
  library is unavailable

#### Scenario: walks join
- **WHEN** a library's folder returns and its walk is asked for while the tick's walk of the same
  library is running
- **THEN** the library is walked once, and both share its report

Pinned by: `Tests/SiloStoreTests/IndexTests.swift` (`aScanIndexesWhatThePlacerWrote`,
`aSecondScanReadsOnlyWhatChanged`, `aContainerGivenANewIdInPlaceIsHeldOnceUnderIt`,
`anEmptyMountPointForgetsNothing`),
`Tests/SiloTests/LibrariesTests.swift` (`aChangeBehindTheServersBackIsReadAtTheNextTick`,
`walksAskedForTogetherWalkOnce`, `aDriveLateToMountIsUnavailableAndTheRestAreServed`),
`Tests/SiloTests/ServerTests.swift` (`aMissingFileRefreshesItsContainer`),
`Tests/SiloStoreTests/MissingTests.swift` (`aMissingContainerComesBack`,
`aFolderMovedWithinTheLibraryIsFollowed`, `aRowAReadBeforeTheFixLeftIsForgotten`,
`aWalkNotAppliedJudgesNothing`). The tick's five minutes, and different libraries walking
independently, are pinned by nothing yet.

### Requirement: A placement the server applies brings the index up to date itself
After the server applies a placement it SHALL bring the index up to date itself, before it
answers, by re-reading each sidecar the placement wrote in the order it wrote them — root first,
so that a container the placement created is indexed under the parent that now names it — so the
placed presentation is indexed and served without a scan being requested. It SHALL NOT walk the
library: what changed without the server is the walk's to find, on the walk's own triggers. A
re-read SHALL NOT run alongside a walk of the same library: it SHALL wait for a running walk to
finish, and a walk asked for while a re-read runs SHALL wait for it.

#### Scenario: a placed presentation is served without a requested scan
- **WHEN** `POST /v1/libraries/main/place` applies a placement for item `part2`
- **THEN** `GET /v1/media/{presentation}` for the answer's presentation id answers 206, and
  `GET /v1/containers/0000000000000003` shows the placed `Part Two.mkv` at once

#### Scenario: a first placement indexes the containers it made
- **WHEN** the first placement into an empty library creates the folders and sidecars of a
  series, one of its seasons and a serial in the season
- **THEN** before the placement answers, the index holds all three, the season under the series
  and the serial under the season

#### Scenario: a placement walks nothing
- **WHEN** another container's sidecar is changed on disk by something other than the server,
  and a placement is then applied
- **THEN** the placed presentation is served at once, and the other sidecar's change is not in
  the index until the library's next walk

Pinned by: `Tests/SiloTests/ServerTests.swift` (`zPlacementIsShownThenAppliedAndRefusedTheSecondTime`),
`Tests/SiloTests/LibrariesTests.swift` (`aFirstPlacementIndexesEveryContainerItMadeUnderItsParent`,
`aPlacementWalksNothing`, `walksAskedForTogetherWalkOnce`).

### Requirement: A presentation's id is the hash of what it is
A presentation's id SHALL be the 64-bit FNV-1a hash, written as sixteen lowercase hexadecimal
characters, of its library's id, its container's id, its item's id, its alternative and its profile,
joined by `|`, an absent alternative or profile written as the empty string. Nothing else SHALL
contribute to it: not the presentation's file, display name, tracks, chapters, source or transform.
A walk SHALL NOT index two presentations of one container with one id, nor two that name one file: the
second SHALL be reported as an error on the container's sidecar —
`item <id> has two presentations for the same alternative and profile`, or
`item <id>: "<file>" is named by another presentation` — and SHALL NOT be indexed, and the walk SHALL
go on.

#### Scenario: a folder renamed by hand
- **WHEN** a film's folder is renamed by hand, nothing else is changed, and the library is walked
- **THEN** each of the film's presentations has the id it had before the rename

#### Scenario: one shape twice in a sidecar
- **WHEN** a sidecar edited by hand holds two presentations of item `feature` with no alternative and no profile, naming different files
- **THEN** the walk indexes the first, reports `item feature has two presentations for the same alternative and profile` on the sidecar, and indexes the rest of the library

#### Scenario: one file named twice
- **WHEN** a sidecar edited by hand holds two presentations of item `feature`, one with profile `mobile`, both naming `Alien.mkv`
- **THEN** the walk indexes the first, reports that `Alien.mkv` is named by another presentation, and indexes the rest of the library

Pinned by: `Tests/SiloStoreTests/IndexTests.swift` (`aPresentationIsNamedForWhatItIs`).
