<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## MODIFIED Requirements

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
