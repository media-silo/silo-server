<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## MODIFIED Requirements

### Requirement: The ingest gate admits the operator and a node granted ingest
The ingest gate SHALL admit a bearer token that is the operator's, and one whose SHA-256 matches the
stored token hash of an `approved` node granted `ingest`; anything else, including nothing, SHALL be
401. It SHALL guard the routes a producer speaks, and no others: registering a source, adding and
removing a source's copies, making a binding, applying a ruleset to a binding, making, cancelling,
retrying and placing a job, and declaring a feature on a container. Every other route that was behind the operator's token SHALL stay behind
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

Pinned by: `Tests/SiloTests/ServerTests+Permissions.swift` (`aNodeGrantedIngestDoesTheProducersWorkAndNoMore`, `aNodeGrantedOnlyEncodeIsNoProducer`, `aRevokedProducerIsRefused`, `aProducerDeclaresAFeatureAndChangesNothingElse`).
