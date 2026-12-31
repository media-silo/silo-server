<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: A producer declares a feature on a container
`POST /v1/libraries/{library}/containers/{id}/features`, behind the
[ingest gate](../node-discovery/spec.md), SHALL take a `type`, `commentary` or `isolatedMusic`, and
optionally a `title`, whose surrounding whitespace SHALL be dropped and which blank SHALL be none. It
SHALL add a feature of that type and title after those the container has, in that library's sidecar, and
answer 201 with its `id`, `type` and `title`. The id SHALL be the first of `commentary1`, `commentary2`
and on, or of `music1` and on, that no feature of the container has. When the container has a feature of
the same type and title, the answer SHALL be 200 with that feature, and nothing SHALL be written. The
sidecar's other own fields and its library facts SHALL stay as they stand, but for the paths of folders
any edit would put right. The sidecar SHALL be read and written in one turn of the library, and the
feature SHALL be in the index before the answer. Another type SHALL be 422, a library the silo does not
serve or a container it does not hold 404, and a sidecar the edit would leave with an error 422 with its
findings; none of them SHALL write anything.

#### Scenario: a commentary found on a disc
- **WHEN** a node granted `ingest` declares a commentary titled `Cast & Crew` on a container
- **THEN** the answer is 201 with an id no other feature has, the container read next has the feature,
  and its other fields and presentations are as they were

#### Scenario: a declaration sent again
- **WHEN** the same type and title are sent again, and then the same type with the title `Writers`
- **THEN** the first is 200 with the feature already there, and the second is a feature of its own

#### Scenario: who may not declare one
- **WHEN** a node granted only `encode`, or a request with no token, declares a feature
- **THEN** the answer is 401, and the sidecar is unchanged

Pinned by: `Tests/SiloTests/ServerTests+Permissions.swift` (`aProducerDeclaresAFeatureAndChangesNothingElse`), `Tests/SiloTests/LibrariesTests.swift` (`aFeatureIsDeclaredBesideWhatTheLibraryHolds`).
