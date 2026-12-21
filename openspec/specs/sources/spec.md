<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# Sources

## Purpose

A source is a file as it physically is, registered once with the input spec its producer
described it by, however many entries are later made from it. The silo mints its id, finds it again
by a natural key when a producer gives one, and keeps track of which nodes hold copies of its file,
which may be none. This spec covers the sources routes, `Sources/SiloStore/SourceStore.swift`, and
the record in `Sources/SiloKit`.

Rationale: [Ingestion proposal — Sources](../../../Proposals/Ingestion.md) — each thing is said once;
the silo mints the id.
Documentation: [README](../../../README.md).

## Requirements

### Requirement: A source is registered with its input spec, and the silo mints its id
`POST /v1/sources` with an input spec, a natural key, and an optional copy SHALL register
a source and answer 201 with it: an `id` the silo mints, a lowercased UUID; the input spec as given;
the natural key; and its copies. A request without a natural key SHALL be 400, and register nothing.
An input spec the silo refuses, as
[input-specs](../input-specs/spec.md) describes, SHALL be 400 with the reason, and register
nothing. The route SHALL be behind the [ingest gate](../node-discovery/spec.md). The silo SHALL keep each source as one JSON
file under its state directory, so the sources it has survive a restart.

#### Scenario: a source registered
- **WHEN** the operator registers a source with a valid input spec, a natural key and a copy on node
  `ripper`
- **THEN** the answer is 201 with a minted id, the spec, the key, and one copy on `ripper`

#### Scenario: a source the spec refuses
- **WHEN** the operator registers a source whose input spec repeats a stream index
- **THEN** the answer is 400 naming the index, and no source is registered

#### Scenario: a source without a natural key
- **WHEN** the operator registers a source with a valid input spec and no natural key
- **THEN** the answer is 400, and no source is registered

Pinned by: `Tests/SiloStoreTests/SourceStoreTests.swift` (`aSourceIsRegisteredWithAMintedID`, `sourcesSurviveARestart`), `Tests/SiloTests/ServerTests.swift` (`sourcesAreRegisteredOnceAndTheirCopiesKept`).

### Requirement: A natural key finds the source already registered
A natural key SHALL be a `scheme` and a `value`, both text, unique among the silo's sources. A producer
that knows no identity of its own for a file MAY give its content hash, as scheme `sha256` and the
file's SHA-256 in lowercase hexadecimal.
Registering a source whose natural key matches one the silo has SHALL answer 200 with the existing
source, taking the copy given as a copy is added, so that a registration sent again is answered with
the source the first made; registering one whose natural
key matches but whose input spec differs SHALL be 409, changing nothing.

#### Scenario: the same disc title twice
- **WHEN** a source is registered with natural key scheme `discTitle` and value `3F1AC2E9/00004`, and
  registered again with the same key and spec and a copy on another node
- **THEN** the second answer is 200 with the first source's id, which now has both copies

#### Scenario: the same key, a different description
- **WHEN** a source is registered again with a matching natural key and an input spec with one more
  audio stream
- **THEN** the answer is 409, and the source is as it was

#### Scenario: a registration sent again
- **WHEN** a source is registered with a content hash as its natural key, and the same request is sent
  again
- **THEN** the first answer is 201 and the second 200 with the same source, and the silo holds one
  source

Pinned by: `Tests/SiloStoreTests/SourceStoreTests.swift` (`aNaturalKeyFindsTheSourceAlreadyRegistered`, `theSameKeyDescribedOtherwiseIsRefused`, `twoKeysAreTwoSources`), `Tests/SiloTests/ServerTests.swift` (`sourcesAreRegisteredOnceAndTheirCopiesKept`).

### Requirement: A source's copies say where its file is, and a source may have none
A copy SHALL be a node and the file reference that node serves the source's file by: its holder,
URL, local path, size and secret, as [jobs](../jobs/spec.md) describes a file reference.
A node SHALL hold at most one copy of a source, so a copy added on a node that already holds one
replaces it. `POST /v1/sources/{id}/copies` SHALL add a copy and `DELETE
/v1/sources/{id}/copies/{node}` SHALL remove the copy that node holds, both behind the ingest gate,
and an unknown source SHALL be 404. A source whose last copy is removed SHALL be kept. A node's token
SHALL act only on the copies the node itself holds: registering a source with a copy, adding a copy,
or removing one whose holder is another node SHALL be 403, and change nothing. The operator's token
SHALL act on any copy.

#### Scenario: the last copy goes
- **WHEN** a source's only copy is removed
- **THEN** the source is still registered, with no copies

#### Scenario: a node's copies are its own
- **WHEN** an approved node granted `ingest` adds a copy it holds to a source, adds one held by
  another node, and removes the other node's copy
- **THEN** the first answer is 200 and the source has the node's copy; the second and third are 403,
  and the other node's copy stays

Pinned by: `Tests/SiloStoreTests/SourceStoreTests.swift` (`aNodeHoldsAFileOnceAndTheLastCopyCanGo`), `Tests/SiloTests/ServerTests.swift` (`sourcesAreRegisteredOnceAndTheirCopiesKept`), `Tests/SiloTests/ServerTests+Permissions.swift` (`aNodeActsOnlyOnTheCopiesItHolds`).

### Requirement: Sources are read openly
`GET /v1/sources` SHALL answer every source and `GET /v1/sources/{id}` one, or 404 for an id the
silo does not know, with no token asked. A copy's secret SHALL NOT be in either answer: it is handed
only to a node that claims a job needing the file.

#### Scenario: a source read without its secrets
- **WHEN** a client reads a source with a copy, without a token
- **THEN** the answer carries the copy's holder and URL and no secret

Pinned by: `Tests/SiloTests/ServerTests.swift` (`sourcesAreRegisteredOnceAndTheirCopiesKept`).
