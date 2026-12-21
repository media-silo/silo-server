<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## MODIFIED Requirements

### Requirement: Each job route sits behind the gate its audience holds
The two read routes SHALL ask no token. The routes a producer speaks — make, cancel, retry and place —
SHALL be behind the ingest gate, which the operator's token passes, and so does the token of an
approved node granted `ingest`; a silo with no operator credential and no such node SHALL refuse them
all. The four a node speaks — claim, progress, complete and fail — SHALL be behind the node gate,
which the operator's token also passes, so the embedded node and the operator's own tooling need
nothing more. Both gates, and the node token they accept, are the
[node-discovery](../node-discovery/spec.md) capability's.

#### Scenario: the operator's token passes the node gate
- **WHEN** a client claims with `Authorization: Bearer <operator token>`
- **THEN** the claim is answered 200, as the embedded node's would be

#### Scenario: a producer's node places
- **WHEN** an approved node granted `ingest` and not `encode` makes a job from a resolved recipe,
  cancels it, retries it, asks to place it before it is encoded, and claims
- **THEN** the job is made, cancelled and offered again, the place is answered 409 as the operator's
  would be, and the claim is answered 401

Pinned by: `Tests/SiloTests/ServerTests.swift` (`yJobsAreMadeFromRecipesClaimedAndPlacedOverTheAPI`), `Tests/SiloTests/ServerTests+Permissions.swift` (`aNodeGrantedIngestDoesTheProducersWorkAndNoMore`).

### Requirement: A job is made from a resolved recipe whose sources can be had
`POST /v1/jobs` with a recipe's id, behind the ingest gate, SHALL commit the recipe, make the job
`pending` with the recipe's encoders sorted as its requirements, and answer 201 with it; with
`trial`, the job SHALL be a trial job, which only the operator's token SHALL make: a node's token asking
for one SHALL be 403, and make nothing. It SHALL be
404 for a recipe the silo does not have; and 409 naming the source when a source of the recipe's
binding has no copy, since no node could fetch it. One recipe SHALL be run by one job: a request for a
committed recipe whose job the silo holds, trial or not as the request asks, SHALL be answered 200 with
that job as it stands, so that a request sent again is answered with the job the first made; one asking
for the other kind SHALL be 409 naming the job; and a committed recipe whose job the silo no longer
holds SHALL be 409 saying so. Two requests for one recipe sent at once SHALL make one job, and both
SHALL be answered with it. A job SHALL NOT be made any other way.

#### Scenario: a job from a resolved recipe
- **WHEN** the operator makes a job from a resolved recipe whose source has a copy
- **THEN** the answer is 201 with a `pending` job, and the recipe is committed

#### Scenario: a second job from one recipe
- **WHEN** the operator makes a job from a recipe a job has already been made from, and the job has
  since been claimed
- **THEN** the answer is 200 with the job made first, `claimed`, and no job is made

#### Scenario: a source no node holds
- **WHEN** the operator makes a job from a resolved recipe whose binding's only source has no copy
- **THEN** the answer is 409 naming the source, and the recipe stays resolved

#### Scenario: a trial from a branch's recipe
- **WHEN** the operator makes a trial job from a resolved recipe made by a version on a branch
- **THEN** the answer is 201 with a `pending` trial job, and the recipe is committed

#### Scenario: a trial asked for as a job
- **WHEN** the operator makes a trial job from a recipe, and then asks for a job that is not a trial
  from the same recipe
- **THEN** the second answer is 409 naming the trial job, and no job is made

#### Scenario: a recipe whose job is gone
- **WHEN** a trial job made from a recipe has been deleted, and the operator makes a trial job from the
  recipe
- **THEN** the answer is 409 saying the recipe's job is gone, and no job is made

#### Scenario: a trial asked for by a node
- **WHEN** an approved node granted `ingest` asks for a trial job from a resolved recipe
- **THEN** the answer is 403, no job is made, and the recipe stays resolved

Pinned by: `Tests/SiloTests/JobTests.swift` (`aJobIsMadeOnlyFromAResolvedRecipeWhoseSourcesCanBeHad`), `Tests/SiloTests/ServerTests.swift` (`yJobsAreMadeFromRecipesClaimedAndPlacedOverTheAPI`). `Tests/SiloTests/JobTests.swift` (`aTrialIsKeptApartFromTheLibraryAndNeverPlaced`), `Tests/SiloTests/ServerTests.swift` (`yTrialsAreListedServedAndDeletedOverTheAPI`), for a trial. `Tests/SiloTests/RepeatTests.swift` (`aJobMadeAgainIsTheJobAsItStands`, `oneJobAskedForTwiceAtOnceIsMadeOnce`), for a request for a committed recipe's job. `Tests/SiloTests/ServerTests+Permissions.swift` (`aNodeGrantedIngestDoesTheProducersWorkAndNoMore`), for a node.
