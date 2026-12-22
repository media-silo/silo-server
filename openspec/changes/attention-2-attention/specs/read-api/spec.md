<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: A library's attention is counted and paged
`GET /v1/libraries/{library}/attention` SHALL answer 200 with what the silo knows the library needs:
`counts`, the number of missing containers by reason, of the last walk's findings by `kind` and
severity, of out-of-date presentations and of presentations still to be checked, as the out-of-date
report counts them; and `entries`, the missing containers and the last walk's findings, a page at a
time. Each entry SHALL carry its kind — `missing` or the finding's `kind` — its container and path
when it has them, and `group`, the highest container above it that is itself an entry of the same
kind, or its own container when none is, so that a season missing with its episodes is one group.
Entries SHALL be ordered by group, and within a group from the top down. A `kind` query parameter
SHALL narrow the entries to one kind, `limit` SHALL bound a page, at most 500 and by default 100, and
the answer SHALL carry `next`, a cursor for the following page, while there is one. The counts SHALL
NOT depend on the page. A library the silo does not serve SHALL be 404, and an unavailable one SHALL
answer what it held when it was last available, with `available` false. The route SHALL require the
operator's bearer, as the last walk's does; a missing or wrong bearer SHALL be 401.

#### Scenario: a season missing with its episodes
- **WHEN** a season's folder is moved out of the library with its three episodes, and a walk runs
- **THEN** the counts read one container missing as `gone` and three as `unreached`, and the
  entries are one group, the season, holding the season and its three episodes in order

#### Scenario: paged
- **WHEN** a library's last walk made 250 findings of kind `layoutName`, and the operator asks for
  the attention with a `limit` of 100
- **THEN** the answer counts 250 `layoutName`, carries 100 entries and a `next` cursor, and the
  third page carries 50 and no `next`

Pinned by nothing yet.

### Requirement: A library's containers are digested
`GET /v1/libraries/{library}/digests` SHALL answer 200 with each container the library holds, missing
or not, as its `id` and `digest`: the lowercase hex SHA-256 of the container's own document as
SmdKit's `ContainerFile` writes it, without what only the library's sidecar says, such as its
presentations, its attributions, its declined refs and its children's paths, and without each field
the sidecar attributes to a provider whose content is not CC0, which smddb never takes; and `omitted`,
the subjects of the fields it left out, as the sidecar's attributions name them. Two containers with
the same fields, less the same omitted ones, SHALL have the same digest wherever they are written. The answer SHALL be ordered by id
and paged as the attention is, by `limit` and `next`. A library the silo does not serve SHALL be 404.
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

Pinned by nothing yet.
