<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## MODIFIED Requirements

### Requirement: The last walk of a library is read, never requested
The silo SHALL keep the report of each library's most recent walk and SHALL serve it at
`GET /v1/libraries/{library}/scan`, behind the operator gate, answering 200 with when the walk ran,
whether the library is available, and a `ScanReport` — the counts `read`, `unchanged`, `removed`,
`missing` and `found`, and the `findings`, each a `severity` of `error` or `warning`, a `kind`, an
optional `path` and `container`, and its `text`. A finding's `kind` SHALL be one of a fixed list the
API names: `unreadable`, `unreferenced`, `unexpectedChild`, `childEscapes`, `childNotThere`,
`filedTwice`, `layoutName`, `attributionExpired`, `artwork`, `invalid` for a sidecar whose contents
are wrong in themselves, and `notApplied` for a walk not applied. A kind is added to the list when
the walk gains a finding, and never reused. A finding about a container SHALL carry its id as
`container`. A library the silo does not serve SHALL
be 404. No route SHALL start a walk on request.

#### Scenario: the last walk and its findings
- **WHEN** the operator reads `/v1/libraries/main/scan` after a walk that found an orphaned sidecar
- **THEN** the 200 answer carries when the walk ran and the warning `a sidecar nothing references`,
  of kind `unreferenced`, with the orphaned container's id

#### Scenario: a library the silo does not serve
- **WHEN** the operator reads `/v1/libraries/other/scan`
- **THEN** the answer is 404

Pinned by: `Tests/SiloTests/LibrariesTests.swift` (`theLastWalkIsKeptWithItsFindings`),
`Tests/SiloTests/ServerTests.swift` (`aScanIsAnOperatorsToo`),
`Tests/SiloStoreTests/MissingTests.swift` (`findingsCarryTheirKindAndContainer`,
`aMissingContainerComesBack`).

### Requirement: A library's containers are read within the library
`GET /v1/libraries/{library}/containers` SHALL answer 200 with a
`ContainerSummary` for each container at the top of the library, listed or not.
`GET /v1/libraries/{library}/containers/{id}` SHALL answer 200 with a
`LibraryContainer`: the `library`; the `path` of its sidecar relative to the
library root, as a walk's findings on the sidecar name it; the `container` as
the library's own sidecar says it, with that library's presentations, in the form
`GET /v1/containers/{id}` answers; `declined`, the refs the sidecar declines, each a
`provider` and `value`, which `GET /v1/containers/{id}` does not carry; and, for a container that is
missing, `missing`, with its `reason`, `since` and the `path` it was last read from. `GET /v1/libraries/{library}/containers/{id}/smd`
SHALL answer the library's sidecar bytes as `GET /v1/containers/{id}/smd` answers
a sidecar, and for a missing container the bytes it was last read with. Each SHALL be 404 for a library the silo does not serve and for a
container the library does not hold, whether or not another library holds it.
These are read routes, and SHALL answer without a token.

#### Scenario: an unlisted container at the top of a library
- **WHEN** a library's top-level folders hold a listed series and an unlisted one, and a
  client asks for the library's containers
- **THEN** the 200 answer carries both, where `GET /v1/containers` carries the listed one
  alone

#### Scenario: each library's own view
- **WHEN** `films` and `films-4k` each hold a sidecar for one container, and a client asks
  each library for it
- **THEN** each answer names its own library and carries that library's presentations

#### Scenario: a container another library holds
- **WHEN** a client asks `films` for a container only `films-4k` holds
- **THEN** the answer is 404

#### Scenario: a library's declined refs
- **WHEN** a library's sidecar for a series declines a ref of provider `tmdb`, and a client asks
  the library for the series, and then asks `GET /v1/containers/{id}` for it
- **THEN** the library's answer carries the declined ref in `declined`, and the global answer
  carries none

#### Scenario: a missing container read within its library
- **WHEN** a season's sidecar has been deleted, a walk has run, and a client asks the library for
  the season
- **THEN** the 200 answer carries the season as it was last read, with `missing` of reason `gone`,
  the time the walk first missed it, and its sidecar's path

Pinned by: `Tests/SiloTests/ServerTests.swift` (`aLibrarysContainersAreReadWithinIt`,
`aLibrarysDeclinedRefsAreReadWithinIt`), `Tests/SiloTests/ServerTests+Missing.swift`
(`aContainerTheWalkNoLongerReachesIsKeptMarkedAndForgottenByTheOperator`).

## ADDED Requirements

### Requirement: A missing container is kept, and read as it was last read
The silo SHALL keep a record of each container a walk judges missing, per
[index](../index/spec.md), in the state directory and outside the index: its library, id, reason,
the time a walk first missed it, the path and bytes of its sidecar as last read, and its parent. A
record SHALL be written once the walk that judged it missing is applied, and dropped when a walk
reaches the container again or the operator forgets it. A missing container SHALL be read as its
record says within its library, at `GET /v1/libraries/{library}/containers` and its routes, among its
parent's children and as a root when it was one, and by id at `GET /v1/containers/{id}`. The listings
other clients browse — `GET /v1/containers`, the `children` of a container at `GET
/v1/containers/{id}`, `GET /v1/lookup` and `GET /v1/search` — SHALL leave it out, unless the request
carries `missing=include`. Every `ContainerSummary` and container answer for a missing container SHALL
carry `missing`, with its `reason`, `since` and `path`; a container that is not missing SHALL carry no
`missing`, and a summary's `hasChildren` SHALL count a missing child only where missing children are
listed. The media route SHALL answer 503 for a presentation of a missing container, as it
answers for an unavailable library's, and SHALL NOT refresh it.

#### Scenario: a season's folder moved out of the library
- **WHEN** a season's folder is moved out of its library and a walk runs
- **THEN** the library still answers the season among the series' children, with `missing` of
  reason `gone`, and the season's episodes with `missing` of reason `unreached`, and an episode's
  presentation's media answers 503

#### Scenario: a player browsing
- **WHEN** a season is missing, and a client reads its series at `GET /v1/containers/{id}`, then
  again with `missing=include`, then reads the season by id
- **THEN** the first answer's children leave the season out, the second's carry it with `missing`,
  and the season answers 200 with `missing`

#### Scenario: a silo restarted
- **WHEN** a container is missing and the silo is stopped and started again
- **THEN** the container is read as missing, since the time it was first missed

Pinned by: `Tests/SiloTests/ServerTests+Missing.swift`
(`aContainerTheWalkNoLongerReachesIsKeptMarkedAndForgottenByTheOperator`),
`Tests/SiloStoreTests/MissingTests.swift` (`browsingLeavesAMissingContainerOut`,
`aRebuiltIndexKeepsWhatIsMissing`).

### Requirement: A missing container is forgotten by the operator
`DELETE /v1/libraries/{library}/missing/{id}` SHALL forget a missing container of the library: its
record, its rows in the index, and the record and rows of every container missing beneath it because
it is. A container beneath it that is not missing SHALL be kept. The route SHALL answer 204 when it
forgets, and a repeat of one it has forgotten SHALL be answered as made. It SHALL be 404 for a
library the silo does not serve or a container the library does not hold, and 409 for a container
the library holds that is not missing, saying it is not missing. It SHALL take the library's lane,
so it does not run alongside a walk of the library. It SHALL require the operator's bearer; a
missing or wrong bearer SHALL be 401.

#### Scenario: a season and its episodes forgotten
- **WHEN** a season is missing as `gone` with its three episodes missing as `unreached`, and the
  operator forgets the season
- **THEN** the answer is 204, the series answers no such season among its children, and none of the
  four is held by the library

#### Scenario: a container that is not missing
- **WHEN** the operator asks to forget a container the library holds and reached at its last walk
- **THEN** the answer is 409, and the container is kept

Pinned by: `Tests/SiloTests/ServerTests+Missing.swift`
(`aContainerTheWalkNoLongerReachesIsKeptMarkedAndForgottenByTheOperator`),
`Tests/SiloStoreTests/MissingTests.swift` (`aMissingContainerIsForgottenWithWhatIsMissingBeneathIt`).
