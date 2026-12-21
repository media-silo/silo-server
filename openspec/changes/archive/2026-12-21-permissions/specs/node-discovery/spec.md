<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: A node asks for what it may do, and approval grants what it asked
A registration MAY name the permissions the node asks for, as `permissions`: `encode`, to claim jobs
and report on them, and `ingest`, to do a producer's work behind the ingest gate. A registration that
names none SHALL ask for `encode`; one naming a permission the silo does not know SHALL be 422, as a
body the document does not describe is, and record nothing. The node record SHALL carry `requested`, what the node last asked for, and `granted`,
what the operator's approval gave it, each sorted and without repeats; a first registration SHALL be
granted nothing. Approval SHALL grant what the node has requested. A registration of a known node that
asks for less SHALL take what it no longer asks for out of `granted` at once; one that asks for more
SHALL leave `granted` as it was, so the node keeps what it was given until the operator approves it
again. Revoking SHALL leave `granted` as it was, since a revoked node passes no gate. A node record
stored before permissions SHALL read as having requested `encode`, and as granted `encode` when it is
approved or revoked.

#### Scenario: a producer asks to ingest
- **WHEN** a node registers asking for `ingest`, and the operator approves it
- **THEN** the record requested `ingest` and was granted nothing while pending, and is granted
  `ingest` once approved

#### Scenario: a node that names nothing
- **WHEN** a node registers naming no permissions, and the operator approves it
- **THEN** it has requested `encode` and is granted `encode`

#### Scenario: asking for more, then less
- **WHEN** a node granted `ingest` registers again asking for `encode` and `ingest`, and then again
  asking for `encode`
- **THEN** after the first it is still granted `ingest` alone, and after the second it is granted
  nothing until the operator approves it again

#### Scenario: an unknown permission
- **WHEN** a node registers asking for `everything`
- **THEN** the answer is 422, and the silo records no node

#### Scenario: a node stored before permissions
- **WHEN** the silo loads an approved node's record that names no permissions
- **THEN** the node has requested `encode` and is granted `encode`

Pinned by: `Tests/SiloTests/PermissionTests.swift` (`approvalGrantsWhatTheNodeAsked`, `askingForMoreWaitsAndAskingForLessIsAtOnce`), `Tests/SiloTests/ServerTests+Permissions.swift` (`anUnknownPermissionIsRefused`), `Tests/SiloStoreTests/NodeStoreTests.swift` (`aRecordFromBeforePermissionsAsksToEncode`).

### Requirement: The ingest gate admits the operator and a node granted ingest
The ingest gate SHALL admit a bearer token that is the operator's, and one whose SHA-256 matches the
stored token hash of an `approved` node granted `ingest`; anything else, including nothing, SHALL be
401. It SHALL guard the routes a producer speaks, and no others: registering a source, adding and
removing a source's copies, making a binding, applying a ruleset to a binding, and making, cancelling,
retrying and placing a job. Every other route that was behind the operator's token SHALL stay behind
it, so a node's token SHALL be refused by the operator's gate whatever it is granted. An accepted node
token SHALL touch the node's `lastSeenAt`, as at the node gate. The OpenAPI document SHALL say which
routes accept a node's token with its `node` bearer security scheme beside `operator`.

#### Scenario: what a producer's token opens
- **WHEN** an approved node granted `ingest` registers a source, binds it, applies a ruleset and
  makes a job, and then reads the silo's settings, stores a ruleset and sets the binding's own rules
- **THEN** each producer route answers as it would the operator, and the other three are 401

#### Scenario: a node not granted ingest
- **WHEN** an approved node granted only `encode` registers a source
- **THEN** the answer is 401, and no source is registered

#### Scenario: a revoked producer
- **WHEN** a node granted `ingest` is revoked and then makes a binding with its token
- **THEN** the answer is 401

Pinned by: `Tests/SiloTests/ServerTests+Permissions.swift` (`aNodeGrantedIngestDoesTheProducersWorkAndNoMore`, `aNodeGrantedOnlyEncodeIsNoProducer`, `aRevokedProducerIsRefused`).

## MODIFIED Requirements

### Requirement: Registration is recorded pending and given nothing
The silo SHALL serve `POST /v1/nodes` open — a node has nothing yet — taking a `NodeRegistration`
(`id`, `secret`, `name`, `platform`, `capabilities`, and optionally `ffmpegVersion`, `cores` and
`permissions`) and answering 201 with the recorded node. A first registration SHALL be recorded
`pending`, with `registeredAt` and `lastSeenAt` set, and given nothing: no token exists for it, and it
is granted no permission. A later registration of the same id SHALL have to know the secret — a
mismatch is 403 — and SHALL then bring the record's name, platform, capabilities, `ffmpegVersion`,
`cores` and requested permissions up to date and touch `lastSeenAt`. The node record SHALL carry `id`,
`name`, `platform`, `state` (one of `pending`, `approved`, `revoked`), `capabilities` (the encoders
the node's `ffmpeg` reports, by name), `ffmpegVersion`, `cores`, `requested`, `granted`,
`registeredAt`, `approvedAt` and `lastSeenAt`.

#### Scenario: a node announces itself
- **WHEN** `POST /v1/nodes` receives `{"id": "node-1", "secret": "s3cret", "name": "box", "platform": "Linux", "capabilities": ["flac", "aac"], "ffmpegVersion": "ffmpeg 7", "cores": 4}`
- **THEN** the reply is 201, the recorded node's state is `pending`, and its polls carry no token until it is approved

#### Scenario: the same id registers again
- **WHEN** `node-1` registers again with a secret that is not its own, and then with its own
- **THEN** the first reply is 403 and the second brings the record's name and capabilities up to date

Pinned by: `Tests/SiloTests/ServerTests.swift` (`xNodesRegisterAreApprovedAndTakeWorkWithTheirToken`), `Tests/SiloTests/NodeTests.swift` (`aNodeIsApprovedAndTakesItsTokenOnce`).

### Requirement: The node's token gates the working routes, and seeing it is the heartbeat
The node's four job routes — `POST /v1/jobs/claim`, `POST /v1/jobs/{id}/progress`, `POST
/v1/jobs/{id}/complete` and `POST /v1/jobs/{id}/fail` — SHALL sit behind the node gate: a bearer
token that is the operator's passes, and so does one whose SHA-256 matches the stored token hash
of an `approved` node granted `encode`; anything else, including nothing, is 401. A node's token
SHALL NOT pass the operator's gate, and the OpenAPI document SHALL say both with its `node` and
`operator` bearer security schemes. Each accepted node token SHALL touch that node's `lastSeenAt` —
seeing the token is the node's heartbeat. The node named in a request body SHALL be trusted to be the
token's own; on a household network that is enough.

#### Scenario: the two gates
- **WHEN** `node-1` posts to `/v1/jobs/claim` with no token, with `Bearer nope`, and with its issued token
- **THEN** the replies are 401, 401 and 200, and the node token against an operator route — `POST /v1/jobs/nothing/cancel` — is 401

#### Scenario: the heartbeat
- **WHEN** an approved node's token is presented to the silo
- **THEN** the node it belongs to is authenticated and its `lastSeenAt` is set to now

#### Scenario: a node not granted encode
- **WHEN** an approved node granted only `ingest` claims with its token
- **THEN** the reply is 401

Pinned by: `Tests/SiloTests/ServerTests.swift` (`xNodesRegisterAreApprovedAndTakeWorkWithTheirToken`), `Tests/SiloTests/NodeTests.swift` (`aNodeIsApprovedAndTakesItsTokenOnce`), `Tests/SiloTests/ServerTests+Permissions.swift` (`aNodeGrantedIngestDoesTheProducersWorkAndNoMore`).

### Requirement: The operator steers nodes from silo-ctl
`silo-ctl nodes` SHALL offer `list`, `approve <id>`, `revoke <id>` and `discover`, speaking to
the silo at `--silo` or `SILO_URL` with the token from `--token` or `SILO_TOKEN`. `list` SHALL
print every node the silo knows, pending ones included, one line each — the id, the state, the
name, the platform, the core count, the encoder count, what it is granted, what it asks for beyond
that, and when it was last seen — or `no nodes`. `approve` and `revoke` SHALL print the decided
node's line. `discover` SHALL print the silos Bonjour can see for `--seconds` (three by default),
one line each — the name, the URL and the TXT records — or `no silos found`, and SHALL refuse on a
machine with no Bonjour tool.

#### Scenario: approving from the command line
- **WHEN** `silo-ctl nodes approve <id>` runs against a silo that knows the node
- **THEN** the node's record is approved and its line is printed, and its next poll carries its token

#### Scenario: discovering from the command line
- **WHEN** `silo-ctl nodes discover` runs on a network with one advertising silo
- **THEN** it prints the silo's name, its `http://<host>:<port>` URL and its TXT records

Pinned by: nothing yet.
