<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# Jobs

## Purpose

A job is the run of one committed recipe. It is made from a resolved recipe, which it commits, and it
records only the run: the recipe by id, its state, its attempts, where the output is, and the
placement that put it in the library. What the job reads is a [source](../sources/spec.md), what it
becomes is a [binding](../bindings/spec.md), and how is the [recipe](../recipes/spec.md); a claim
hands the node the recipe and each of the binding's segments, and placement builds the presentation
from the binding. This spec covers the record and the states it moves through, the routes the
operator's side and the nodes speak, the lease that notices a vanished node, placement, and the
operator's `silo-ctl jobs`. Serving and fetching the
files themselves is [file-serving](../file-serving/spec.md); the loop a node runs is
[worker](../worker/spec.md). Node records, approval and node tokens belong to the
[node-discovery](../node-discovery/spec.md) capability; this spec fixes only which gate each job
route sits behind, and that the operator's token passes both.

Rationale: [Silo proposal — Jobs, nodes and moving files](../../../Proposals/Silo.md) — the states table, and files moving once;
[Ingestion — Jobs](../../../Proposals/Ingestion.md) — a job is made from a recipe and is only the run.
Documentation: [README](../../../README.md).

## Requirements

### Requirement: Jobs persist as one JSON file each under the state directory
The store SHALL keep one JSON file per job at `<state directory>/jobs/<id>.json`, written whole
and atomically on every change with ISO-8601 dates, load every such file once at start, and
thereafter hold the queue in memory — tens of records, not thousands. Every transition SHALL be a
read-modify-write of one job under one lock, and a claim's pick-and-lease SHALL be a single locked
step, so two transitions cannot cross. A change SHALL reach the queue in memory only once its file
is written, and a removal only once its file is gone, so a write that fails leaves the job as it
was, and the queue served is always the one a restart would read. A file already gone SHALL count
as removed. The silo's other stores of records — sources, nodes, bindings, recipes and checks —
SHALL keep their records the same way.

#### Scenario: the queue survives a restart
- **WHEN** the silo stops and starts again over the same state directory
- **THEN** the queue it serves is the queue it had, states and attempts included

#### Scenario: a change that cannot be written
- **WHEN** a job's change, a claim, or a new job cannot be written to its file
- **THEN** the change is refused with the error, and the job is as it was, to every reader and to a
  restart

#### Scenario: a removal that cannot delete the file
- **WHEN** a trial's file cannot be deleted
- **THEN** the removal is refused, and the job is still there

Pinned by: `Tests/SiloStoreTests/FailedWriteTests.swift` (`aJobWhoseWriteFailsIsAsItWas`,
`aRemovalWhoseFileCannotBeDeletedKeepsTheRecord`, `aRemovalWhoseFileIsAlreadyGoneRemovesTheRecord`,
`aRecordWhoseWriteFailsIsNotHeld`, `aSourceWhoseWriteFailsIsAsItWas`).

### Requirement: The queue is read openly, oldest first, filtered by state
`GET /v1/jobs` SHALL answer every job, oldest first, with no token asked, and SHALL honour an
optional `?state=` query naming one job state. `GET /v1/jobs/{id}` SHALL answer the one job, or
404 for an id the silo does not know. Reading is one of the moments lapsed leases are reclaimed:
the answer reflects a node that has gone silent.

#### Scenario: the queue as a watcher sees it
- **WHEN** one job has been made and nothing else
- **THEN** `GET /v1/jobs?state=pending` lists its id, `GET /v1/jobs?state=placed` is `[]`, and
  `GET /v1/jobs/nothing` is 404

Pinned by: `Tests/SiloTests/ServerTests.swift` (`yJobsAreMadeFromRecipesClaimedAndPlacedOverTheAPI`).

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

### Requirement: A claim leases the first pending job the node's ffmpeg can do
`POST /v1/jobs/claim` with the claiming node's id and its capabilities SHALL answer 200 with the
first `pending` job whose requirements are a subset of those capabilities — preferring a job of
whose every source the claimant holds a copy, then the oldest — or 200 with no job (`{}`) when
there is nothing it can do. A granted claim SHALL set the job `claimed`, append an attempt for the
node, clear any progress, and lease the job to the node for two minutes from the claim. The answer
SHALL carry the job's recipe and, for each of its binding's segments in order, one copy of the
segment's source — the claimant's own when it holds one — as a file reference whole, secret
included, and the segment's span in seconds: the claiming node is handed the secret it will fetch
by. Lapsed leases SHALL be reclaimed before an offer is made, so a job a vanished node held is
offered again. A claim by a node that holds a `claimed` job it has not yet reported on SHALL be
answered that job, its lease renewed for two minutes from the claim and no attempt added, rather
than leasing it a second: the answer to its first claim never reached it.

#### Scenario: capabilities decide
- **WHEN** a job needs `["aac", "flac"]` and a node claiming with `["flac"]` asks, then one with
  `["flac", "aac"]`
- **THEN** the first answer has no job (`{}` over HTTP), the second holds the job `claimed` with
  the lease naming it and one attempt recorded, and a third claim by another node finds nothing

#### Scenario: a segment's span is handed over
- **WHEN** a node claims a job whose binding spans chapter 2 of a source whose chapters start at 0,
  1497.6 and 2995.2 seconds
- **THEN** the answer carries one segment: a copy of that source, secret included, from 1497.6 to
  2995.2 seconds

#### Scenario: a claim whose answer was lost is made again
- **WHEN** a node claims, its answer is lost, and it claims again before reporting on the job
- **THEN** the second answer holds the same job with its lease renewed and one attempt recorded,
  and the next pending job is left for another node

Pinned by: `Tests/SiloTests/JobTests.swift` (`aJobGoesFromResolvedToPlaced`, `aClaimPrefersWhatTheNodeHoldsAndHandsOverEachSpan`, `aClaimRepeatedByTheNodeHoldingAJobIsAnsweredThatJob`), `Tests/SiloTests/ServerTests.swift` (`yJobsAreMadeFromRecipesClaimedAndPlacedOverTheAPI`, which measures that the answer carries the recipe and the segment's copy, secret included).

### Requirement: A progress report is the heartbeat — the lease renews, the state answers
`POST /v1/jobs/{id}/progress` with the fraction, seconds, rate and speed the encoder reports
SHALL, on a `claimed` or `encoding` job, store the progress, make the job `encoding`, and extend
the lease to two minutes from the report. It SHALL answer the job's state. On a job in any other
state it SHALL change nothing and answer the state as it is — which is how a cancel reaches a
node. An unknown id SHALL be 404.

#### Scenario: the first report
- **WHEN** a node reports half done on a job it has just claimed
- **THEN** the job is `encoding`, the stored fraction is 0.5, and over HTTP the answer's body is
  `{"state":"encoding"}`

Pinned by: `Tests/SiloTests/JobTests.swift` (`aJobGoesFromResolvedToPlaced`), `Tests/SiloTests/ServerTests.swift` (`yJobsAreMadeFromRecipesClaimedAndPlacedOverTheAPI`).

### Requirement: A lapsed lease loses the attempt, and the third loss fails the job
Whenever the queue is read or a claim is made, every `claimed` or `encoding` job whose lease has
expired SHALL have its open attempt ended as `lost`, its lease and progress cleared, and SHALL go
back to `pending` to be offered again — unless this was its third loss, when it SHALL become
`failed` with the failure `lost by 3 nodes`.

#### Scenario: a node vanishes, three times
- **WHEN** a claimed job's lease is put in the past and the queue is next read
- **THEN** the attempt's outcome is `lost` and the job is `pending`, and after the third such
  loss the job is `failed` with `lost by 3 nodes`

Pinned by: `Tests/SiloTests/JobTests.swift` (`aMismatchedLayoutFailsAndALapsedLeaseIsReclaimed`).

### Requirement: Completion encodes the job only when the reported layout matches the recipe
`POST /v1/jobs/{id}/complete` with the output's file reference — on the node that made it — and
the result SHALL be taken from a `claimed` or `encoding` job. A job that already holds that output and
that result, `encoded` or `failed` as the result made it, SHALL be answered 200 as it stands, changing
nothing, and a trial SHALL be queued for fetching once, so that a completion sent again is answered as
the first was; anything else is 409. The job
SHALL record the output and the result (its size and its probed stream list), clear the lease and
set progress to done. The open attempt SHALL end `encoded` when the reported layout matched the
recipe and `failed` when it did not. A match SHALL make the job `encoded`; a mismatch SHALL make
it `failed` with the failure `the output's layout is not the recipe's`.

#### Scenario: a matching layout
- **WHEN** a node completes its encoding job with an output and `layoutMatched` true
- **THEN** the job is `encoded` and the attempt's outcome is `encoded`

#### Scenario: a mismatched layout
- **WHEN** a node completes with `layoutMatched` false
- **THEN** the job is `failed` with `the output's layout is not the recipe's`, and placing it is
  refused

#### Scenario: a completion sent again
- **WHEN** a node completes its job with an output and `layoutMatched` true, and sends the same
  completion again
- **THEN** both answers are 200 with the job `encoded`, and it has one attempt

#### Scenario: a completion of another output
- **WHEN** an encoded job is completed again with another output
- **THEN** the answer is 409, and the job holds the first output

Pinned by: `Tests/SiloTests/JobTests.swift` (`aJobGoesFromResolvedToPlaced`, `aMismatchedLayoutFailsAndALapsedLeaseIsReclaimed`), `Tests/SiloTests/ServerTests.swift` (`yJobsAreMadeFromRecipesClaimedAndPlacedOverTheAPI`), `Tests/SiloTests/RepeatTests.swift` (`eachChangeSentAgainIsAnsweredWithTheJob`).

### Requirement: A node gives an active job up with a reason
`POST /v1/jobs/{id}/fail` with a reason SHALL be taken from an active job — `claimed`,
`encoding` or `cancelling`. A job `failed` with that reason, or `cancelled`, SHALL be answered 200 as it
stands, changing nothing, so that a failure sent again is answered as the first was; anything else is
409. The lease SHALL be cleared and the open attempt
ended, `failed` ordinarily and `cancelled` when a cancel was pending. An ordinary failure SHALL
make the job `failed` with the reason recorded; a failure that lands a pending cancel SHALL make
it `cancelled`.

#### Scenario: giving up
- **WHEN** a node fails the job it holds with the error it hit
- **THEN** the job is `failed` with that reason, the lease gone, the attempt's outcome `failed`

#### Scenario: a failure sent again
- **WHEN** a node fails the job it holds, and sends the same failure again
- **THEN** both answers are 200 with the job `failed` with that reason, and it has one attempt

Pinned by: `Tests/SiloTests/RepeatTests.swift` (`eachChangeSentAgainIsAnsweredWithTheJob`), `Tests/SiloTests/JobTests.swift` (`aJobGoesFromResolvedToPlaced`, for the cancel-landing half).

### Requirement: Cancelling reaches a running job at its next progress report
`POST /v1/jobs/{id}/cancel` SHALL land a `pending`, `encoded` or `failed` job as `cancelled` at
once, lease cleared. On a `claimed` or `encoding` job it SHALL make the job `cancelling` and leave
the rest to the node: the job's state rides back in the answer to the node's next progress report,
and the node's fail report then lands the job `cancelled` with the attempt's outcome `cancelled`. A
job already `cancelling` or `cancelled` SHALL be answered 200 as it stands, changing nothing, so that a
cancel sent again is answered as the first was; one `placing`, `placed` or `tried` SHALL be 409.

#### Scenario: the node learns at its next report
- **WHEN** a job is cancelled while a node encodes it
- **THEN** the job is `cancelling`, the node's next progress report is answered `cancelling`, and
  the node's fail report makes it `cancelled` with the attempt's outcome `cancelled`

#### Scenario: a cancel sent again
- **WHEN** a pending job is cancelled, and the cancel is sent again
- **THEN** both answers are 200 with the job `cancelled`

Pinned by: `Tests/SiloTests/JobTests.swift` (`aJobGoesFromResolvedToPlaced`), `Tests/SiloTests/ServerTests.swift` (`yJobsAreMadeFromRecipesClaimedAndPlacedOverTheAPI`, for cancel on a placed job being 409), `Tests/SiloTests/RepeatTests.swift` (`eachChangeSentAgainIsAnsweredWithTheJob`).

### Requirement: A failed or cancelled job is offered again on retry
`POST /v1/jobs/{id}/retry` SHALL take a `failed` or `cancelled` job. A `pending` job SHALL be answered
200 as it stands, changing nothing, so that a retry sent again is answered as the first was; anything
else is 409 naming the job's state, since a job a node has claimed since cannot be told from one that
was never retried.
The job SHALL go back to `pending`, running the same committed recipe, with its attempts emptied and
its failure, lease, progress, output and result cleared.

#### Scenario: retrying after a cancel
- **WHEN** a cancelled job is retried
- **THEN** it is `pending` with no attempts, and claiming works again; a retry while a node is
  encoding is 409

#### Scenario: a retry sent again
- **WHEN** a failed job is retried, and the retry is sent again before a node claims it
- **THEN** both answers are 200 with the job `pending`

Pinned by: `Tests/SiloTests/JobTests.swift` (`aJobGoesFromResolvedToPlaced`), `Tests/SiloTests/ServerTests.swift` (`yJobsAreMadeFromRecipesClaimedAndPlacedOverTheAPI`), `Tests/SiloTests/RepeatTests.swift` (`eachChangeSentAgainIsAnsweredWithTheJob`).

### Requirement: A job's state is checked and changed in one step
Every change of a job's state — a cancel, a retry, a progress report, a completion, a failure and
the start of a placement — SHALL check the state it changes and write the change in one step
under the job store's lock, so that two copies of one request sent at once, as a client retrying a
request whose first copy still runs sends them, cannot both pass the check. The copy that finds
the state the other made SHALL be answered as made, as a request sent again is; one that finds
another state SHALL be refused as the wrong state; and a progress report SHALL leave a job that is no
longer being encoded as it found it.

#### Scenario: a completion and a failure sent at once
- **WHEN** a claimed job is completed and failed at the same moment
- **THEN** exactly one of the two is made, and the other is refused as the wrong state

#### Scenario: a report sent as the job is cancelled
- **WHEN** a claimed job is cancelled while a progress report for it arrives
- **THEN** the job is `cancelling` afterwards, for the node's next report to learn of

#### Scenario: one completion sent twice at once
- **WHEN** a claimed job's completion is sent twice at the same moment
- **THEN** the job is completed once, with one attempt, and both are answered 200 with it

Pinned by: `Tests/SiloTests/JobTests.swift` (`twoChangesOfOneJobSentAtOnceAreNeverBothMade`,
`aReportSentAsAJobIsCancelledNeverUndoesTheCancel`), `Tests/SiloTests/RepeatTests.swift` (`oneCompletionSentTwiceAtOnceIsMadeOnceAndAnsweredTwice`).

### Requirement: Placement fetches the output from its holder and files it
`POST /v1/jobs/{id}/place` SHALL take an `encoded` job with its output present. A `placed` job SHALL be
answered 200 as it stands, its placement summary included, so that a place sent again is answered as
the first was; anything else is 409, a `placing` job among them, since how its placement ends is not
yet known; and a binding naming a library the silo no longer has is 404. The job SHALL become `placing`
while the silo works. The output SHALL be staged at `<library>/.silo/incoming/<job id>.<ext>`: moved
across when the output is a file URL — the embedded node's output is on this filesystem already —
and fetched over HTTP with the file's secret in `x-silo-secret` when it is remote, a non-200 answer
becoming 502 (`the node answered <status> for the output`). The presentation SHALL be built from the
binding of the job's recipe — its item, alternative and chapter names, its feature map renumbered by
the recipe's layout — in the profile of the recipe's output, with its provenance: a `<source>` naming
the binding and holding one `<segment>` per segment in order, each its source's natural key when it
has one and its chapter span when it has one, and a `<transform>` holding the recipe's stack, its
ruleset and version and a `<layer>` for each layer above it with its version and digest; the placement
computed and, when it would not apply, refused whole with its reasons as 409; otherwise applied, and
each sidecar it wrote re-read into the index, as [index](../index/spec.md) sets out, so the index
learns of the new presentation without the library being walked. The job SHALL then be `placed`
with a summary of the destination relative to the library root, the presentation's id, and the
writes made. Any failure along the way SHALL return the job to `encoded` with the failure recorded.

#### Scenario: an encoded job is placed
- **WHEN** the operator places an encoded job whose binding is part three of the serial *Pyramids of
  Mars*, in the series *Doctor Who (1963)* in library `main`, made by the unqualified output
- **THEN** the job is `placed` at `Doctor Who (1963)/01 - Pyramids of Mars/Part Three.mkv`, the index
  answers its presentation id (and the media route serves it by range), the serial's sidecar names
  the binding and the recipe's ruleset version on the presentation, and a second place is answered 200
  with the job, `placed`, writing nothing

Pinned by: `Tests/SiloTests/JobTests.swift` (`aJobGoesFromResolvedToPlaced`), `Tests/SiloTests/ServerTests.swift` (`yJobsAreMadeFromRecipesClaimedAndPlacedOverTheAPI`), `Tests/SiloTests/JobTests.swift` (`theEmbeddedNodeEncodesAndTheSiloPlaces`, for the `- mobile` naming and the file moved out of the work folder). `Tests/SiloTests/StackTests.swift` (`aPlacedPresentationRecordsItsBindingAndTheRulesThatMadeIt`, for the presentation's provenance).

### Requirement: The operator drives the queue with `silo-ctl jobs`
`silo-ctl jobs` SHALL offer `list` (oldest first, with `--state` to filter), `show` (one job,
whole, as JSON), `cancel`, `retry` and `place`, each naming the job by id. The silo SHALL be
reached by `--silo` or `SILO_URL` and the operator's token given by `--token` or `SILO_TOKEN`,
through the Foundation-only client. Each changing command SHALL print the job as one line: its
id, its state padded to ten, the percent done when encoding, `-> item (profile)` naming its
recipe's binding's item and its output's profile, `at destination` when placed, and `! failure`
when failed; `place` SHALL then print each of the placement's writes. A job keeps its recipe by
id, so the command SHALL fetch each recipe and each binding it names, a binding once.

#### Scenario: watching the queue
- **WHEN** the operator runs `SILO_URL=http://localhost:8742 SILO_TOKEN=secret silo-ctl jobs list`
- **THEN** the queue is printed oldest first, one line a job, or `no jobs`

Pinned by: nothing yet.

### Requirement: The job record carries one committed recipe's run
A job SHALL have an `id` (a lowercased UUID by default), a `state` of exactly one of `pending`,
`claimed`, `encoding`, `encoded`, `placing`, `placed`, `tried`, `failed`, `cancelling` and `cancelled`,
whether it is a `trial` — a record that does not say is not one —
`createdAt` and `updatedAt` timestamps (`updatedAt` refreshed on every change), the `recipe` it runs
by id, the `requirements` (the encoders the recipe needs), the `attempts`, the current `lease`, the
latest `progress`, the `output` file reference, the `result`, the `placement` summary, and the
`failure` reason. A file reference SHALL carry its `holder` (the node the file is on), its `url`, the
holder's own `path` for opening locally, its `sizeBytes`, and the `secret` that guards it. An attempt
SHALL record its node, when it started and ended, and an outcome of `lost`, `failed`, `cancelled` or
`encoded`. A lease SHALL name a node and when it expires. A job is *active* in exactly the states
`claimed`, `encoding` and `cancelling`. A job's *sources* are the sources of its recipe's binding's
segments, and where a requirement speaks of a job's source it means each of them.

#### Scenario: a job freshly made
- **WHEN** a job is made from a resolved recipe
- **THEN** the job is `pending` with a lowercased UUID id, the recipe's id and its encoders, and no
  attempts, lease, progress, output, result, placement or failure

Pinned by: `Tests/SiloTests/JobTests.swift` (`aJobGoesFromResolvedToPlaced`), `Tests/SiloClientTests/SiloClientTests.swift` (`aJobIsMadeFromARecipeAndAClaimCarriesItsSegments`, for the record over the wire). `Tests/SiloTests/JobTests.swift` (`aTrialIsKeptApartFromTheLibraryAndNeverPlaced`, for a trial's record).

### Requirement: A job is made from a resolved recipe whose sources can be had
`POST /v1/jobs` with a recipe's id, behind the ingest gate, SHALL commit the recipe, make the job
`pending` with the recipe's encoders, and `two-pass` when its video takes two passes, sorted as its
requirements, and answer 201 with it; with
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

#### Scenario: a job of two passes
- **WHEN** a job is made from a recipe encoding its video with `libx265` in two passes and its audio as FLAC
- **THEN** its requirements are `flac`, `libx265` and `two-pass`, and a node that offers only the encoders is
  not given it

Pinned by: `Tests/SiloTests/JobTests.swift` (`aJobIsMadeOnlyFromAResolvedRecipeWhoseSourcesCanBeHad`), `Tests/SiloTests/ServerTests.swift` (`yJobsAreMadeFromRecipesClaimedAndPlacedOverTheAPI`). `Tests/SiloTests/JobTests.swift` (`aTrialIsKeptApartFromTheLibraryAndNeverPlaced`), `Tests/SiloTests/ServerTests.swift` (`yTrialsAreListedServedAndDeletedOverTheAPI`), for a trial. `Tests/SiloTests/RepeatTests.swift` (`aJobMadeAgainIsTheJobAsItStands`, `oneJobAskedForTwiceAtOnceIsMadeOnce`), for a request for a committed recipe's job. `Tests/SiloTests/ServerTests+Permissions.swift` (`aNodeGrantedIngestDoesTheProducersWorkAndNoMore`), for a node.
`Tests/SiloTests/JobTests.swift` (`twoPassesAreOneJobOfANodeThatOffersThem`), for a job of two passes.

### Requirement: Placement writes a binding's rules before the presentation names them
Placing a job's output SHALL, when the job's binding has rules kept in the silo's state, write every
one of their versions into the library's `rules/bindings/<binding id>` folder first, then the
presentation, then the item's `<rules>` naming the version in force, through the sidecar's own call
for setting a binding's rules; and SHALL then keep them in the library alone. A placement that is
refused SHALL write none of them.

#### Scenario: a binding's first placement
- **WHEN** a job is placed whose binding has two versions of its rules in the silo's state, version 2
  in force
- **THEN** the library holds both version files, the item names version 2 of the binding's rules, the
  presentation's `<transform>` names version 2, and the silo's state no longer holds them

Pinned by: `Tests/SiloTests/BindingRulesTests.swift` (`rulesStoredBeforePlacementMoveIntoTheLibraryWithTheFirstFile`). A refused placement writing none of them is pinned by nothing yet.

### Requirement: A trial is kept apart from the library, and never placed
When a trial job is encoded, the silo SHALL fetch its output, as placement fetches one, into
`trials/<job id>.<ext>` in its state directory, and the job SHALL become `tried`. A fetch that fails
SHALL leave the job `encoded` with the failure recorded, and the silo SHALL fetch it again when the
operator asks. The node that reported the job complete SHALL NOT wait on the fetch, which a
background service makes: on start it SHALL first fetch every trial job that is `encoded`, and
then each as it is reported complete. Stopping the silo during a fetch SHALL leave the job
`encoded` with no failure recorded, for the next start to fetch. Placing a trial
job SHALL be refused with 409, saying a trial is never placed, and the background check SHALL never
check a trial.

#### Scenario: a trial encoded
- **WHEN** a trial job is claimed, encoded and reported complete
- **THEN** its output is in the trial area, the job is `tried`, and placing it is 409

#### Scenario: a node gone before the fetch
- **WHEN** a trial job is reported complete by a node that no longer answers at its address
- **THEN** the job stays `encoded` with the failed fetch recorded, and once the output can be had,
  asking again makes it `tried`

#### Scenario: a trial left encoded when the silo stopped
- **WHEN** the silo starts with a trial job `encoded` and its output not fetched
- **THEN** the output is fetched without anyone asking, and the job is `tried`

#### Scenario: a fetch cut short by the silo stopping
- **WHEN** the silo stops while a trial's output is being fetched, and starts again
- **THEN** the job is `encoded` with no failure recorded, and the next start fetches it

Pinned by: `Tests/SiloTests/JobTests.swift` (`aTrialIsKeptApartFromTheLibraryAndNeverPlaced`,
`aTrialWhoseFetchFailsStaysEncodedToBeFetchedAgain`, `aTrialEncodedButNotFetchedIsFetchedWhenTheSiloStarts`,
`aTrialFetchCutShortByAStopIsFetchedAtTheNextStart`).

### Requirement: A claim carries the output's chapters
A claim's answer SHALL carry the joined media's chapters, each with its start, its end when known and
its title when it has one, the binding's name standing in place of the source's title, when the binding
names a chapter or is not made from one whole source. Otherwise it SHALL carry none, and the node copies
the source's.

#### Scenario: a named chapter
- **WHEN** a node claims a job whose binding is one whole source of three chapters and names the first
  `Opening`
- **THEN** the answer carries three chapters, the first titled `Opening` and the others as the source
  titles them

#### Scenario: nothing to say
- **WHEN** a node claims a job whose binding is one whole source and names no chapter
- **THEN** the answer carries no chapters

Pinned by: `Tests/SiloTests/JobTests.swift` (`aClaimPrefersWhatTheNodeHoldsAndHandsOverEachSpan`, `aClaimOfOneWholeSourceCarriesChaptersOnlyWhenTheyAreNamed`), `Tests/SiloClientTests/SiloClientTests.swift` (`aJobIsMadeFromARecipeAndAClaimCarriesItsSegments`).

### Requirement: A claim carries a title for each of the output's tracks
A claim's answer SHALL carry, for each audio and subtitle stream of the recipe's layout, by kind and
output index, its title or that it has none. The title SHALL be the first there is of: the binding's name
for the source stream; the title of the feature the binding maps to it, as the container in the library
gives it when the job is claimed, or as the binding's copy does when the library's cannot be read; and,
when the recipe copies the stream, the source's title. A name for a stream the recipe drops SHALL be left
out.

#### Scenario: a commentary after a dropped track
- **WHEN** a binding names audio 4 `Q&A Commentary` and the recipe drops audio 2
- **THEN** the claim titles output audio 3 `Q&A Commentary`

#### Scenario: a feature's own title
- **WHEN** audio 3 is mapped to a feature titled `Director's Commentary` and the binding does not name it
- **THEN** the claim titles that track `Director's Commentary`

#### Scenario: a title that may no longer be true
- **WHEN** a track its source titles `Surround 5.1` is encoded to two channels and nothing else names it
- **THEN** the claim says the track has no title

Pinned by: `Tests/SiloKitTests/BindingTests.swift` (`aTrackIsTitledByTheFirstThatNamesIt`), `Tests/SiloTests/JobTests.swift`
(`aClaimTitlesTheOutputsTracks`), `Tests/SiloClientTests/SiloClientTests.swift` (`aJobIsMadeFromARecipeAndAClaimCarriesItsSegments`).
