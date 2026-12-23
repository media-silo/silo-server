<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## MODIFIED Requirements

### Requirement: A library's containers are digested
`GET /v1/libraries/{library}/digests` SHALL answer 200 with each container the library holds, missing
or not, as its `id`, its `displayTitle`, the container above it as `parent` when there is one,
and its `digest`: the lowercase hex SHA-256 of the container's own document as
SmdKit's `ContainerFile` writes it, without what only the library's sidecar says, such as its
presentations, its attributions, its declined refs and its children's paths, and without each field
the sidecar attributes to a provider whose content is not CC0, other than `operator`, which smddb never takes; and `omitted`,
the subjects of the fields it left out, as the sidecar's attributions name them. Two containers with
the same fields, less the same omitted ones, SHALL have the same digest wherever they are written, the
silo and the console computing it by the one formula in SiloKit. The answer SHALL be ordered by id
and paged as the attention is, by `limit` and `next`; a container whose last reading no longer parses
SHALL be left out. A library the silo does not serve SHALL be 404, and a cursor it did not give 400.
This is a read route, and SHALL answer without a token.

#### Scenario: a container as smddb holds it
- **WHEN** a library holds a container whose fields are those of smddb's record, and a client digests
  smddb's record with SmdKit's `ContainerFile`
- **THEN** the library's digest of the container is that digest

#### Scenario: an outline read from TMDb
- **WHEN** a library's film carries an outline its sidecar attributes to TMDb, and smddb's record of
  the film holds another outline and is otherwise the same
- **THEN** the library's digest of the film names `outline` as omitted, and is the digest of smddb's
  record with its outline left out

#### Scenario: a container corrected in the library
- **WHEN** the operator corrects a container's year in the library
- **THEN** the library's digest of the container changes, and its presentations placed since do not
  change it

Pinned by: `Tests/SiloTests/AttentionTests.swift` (`aContainerAsSmddbHoldsItDigestsAsTheRecord`,
`anOutlineReadFromTMDbIsOmitted`, `aCorrectionChangesTheDigestAndAPlacementDoesNot`),
`Tests/SiloTests/ServerTests+Attention.swift` (`aLibrarysAttentionIsCountedAndItsContainersAreDigested`). What it says of `operator` is pinned by nothing yet.
