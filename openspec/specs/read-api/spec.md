<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# Read API

## Purpose

The read API is the HTTP surface a client browses: the libraries the silo
serves, their containers and presentations, provider lookup and title search,
a container as its sidecar, a presentation as bytes, the stored rulesets, the
resolver's dry run, and the one read that is also a trigger — a scan. Every
answer comes from the [index](../index/spec.md), or, for a ruleset, from the
store [rulesets](../rulesets/spec.md) describes, and each of those is its own
capability's to keep; this spec starts at the routes and stops at their door. Placement,
jobs and nodes are other capabilities' routes and are not described here.

Rationale: [Silo proposal — Discovery and playback](../../../Proposals/Silo.md) —
the read routes follow Hosting.md's, so a client of the shared store finds a
library familiar; principles 1 (the `.smd` is the truth) and 8 (not a playback
engine) govern.
Documentation: [README](../../../README.md).

## Requirements

### Requirement: The HTTP surface is the OpenAPI document
The routes SHALL be versioned under `/v1` and described by the OpenAPI document
at `Sources/SiloAPI/openapi.yaml` (OpenAPI 3.1.0, title `Silo`, server `/v1`),
from which the `SiloAPI` target's types are generated: the build is the check
that the document and the implementation agree, since each operation the
document names is served by a controller's handler and no handler answers an
operation the document does not name. Two routes that stream bytes SHALL be
served beside the document, since an operation buffers its body whole:
`GET /v1/media/{presentation}` and `GET /v1/containers/{id}/smd`; the
document's description SHALL say so. `GET /health` SHALL be answered 200, an
operational endpoint outside the document on purpose. A request nothing routes
SHALL be 404 with the body `{"detail":"not found"}` as `application/json`.

#### Scenario: the health endpoint answers, outside the document
- **WHEN** a client asks `GET /health`
- **THEN** the answer is 200

#### Scenario: a route nothing owns
- **WHEN** a client asks `GET /nowhere`
- **THEN** the answer is 404 with `{"detail":"not found"}` as `application/json`

Pinned by: `Tests/SiloTests/ServerTests.swift` (`theLibraryIsBrowsable`).
A test comparing the whole app against the document is pinned by nothing yet.

### Requirement: The API's types are the sidecar's elements as JSON
One model, per principle 2: the document's schemas SHALL be the sidecar's
elements as JSON, never a separate API vocabulary. A `Container` SHALL carry
the sidecar's `type`, `title`, `displayTitle`, `year`, `typeLabel`, `outline`,
`listed`, `defaultAlternative`, `alternatives`, `features` with their
`participants`, `sequences`, `extrasAnchor`, `extras`, `externalRefs`, its
`attributions` — each a `subject`, `provider`, `value` and `read` — and its child containers as
summaries; an `Item` SHALL carry its `optional`, `ref`,
`externalRefs` and `presentations`; a `Presentation` SHALL carry `id`,
`alternative`, `profile`, `displayName`, `file`, `source` — its binding and
segments — `transform` — its ruleset, version and layers — `tracks` and
`chapters`, with a track's `audio` and `subtitle` counting from one among the
streams of that kind. The mapping SHALL run one way only: the API is a
projection of the model, never a place the model is edited.

#### Scenario: a container reads as the sidecar's values
- **WHEN** a client asks `GET /v1/containers/0000000000000003`
- **THEN** the 200 answer carries `"typeLabel":"Story"`,
  `"parent":"0000000000000001"`, and in its presentations
  `"displayName":"mobile"`, `"file":"Part One.mkv"` and a track's `"audio":3`

#### Scenario: an attributed outline reads with its attribution
- **WHEN** a container's sidecar attributes its outline to provider `tmdb` with value `348`, and a
  client asks for the container
- **THEN** the 200 answer carries the outline, and in its `attributions` the subject `outline`,
  provider `tmdb` and value `348`

Pinned by: `Tests/SiloTests/ServerTests.swift` (`theLibraryIsBrowsable`,
`attributionsAreServedWithTheContainer`).

### Requirement: The libraries are listed, with what they hold
`GET /v1/libraries` SHALL answer 200 with one object per configured library —
its `id`, the count of `containers` under its roots, the count of
`presentations` across those containers, walked the whole tree down, and
whether it is `available`.

#### Scenario: the one library and its counts
- **WHEN** a client asks `GET /v1/libraries`
- **THEN** the 200 answer names `"id":"main"`, counts `"presentations":2`, and
  reads `"available":true`

Pinned by: `Tests/SiloTests/ServerTests.swift` (`theLibraryIsBrowsable`).

### Requirement: The listed roots are browsable; the unlisted are reachable by id
`GET /v1/containers` SHALL answer 200 with the listed roots — containers
nothing holds, and that are listed — each as a `ContainerSummary` (`id`,
`library`, `type`, `title`, `displayTitle`, `year`, `typeLabel`, `outline`,
`listed`, `parent`); a `library` query parameter SHALL narrow the answer to one
library. An unlisted container SHALL NOT appear here, but SHALL be reachable by
id and through the containers that reference it. `GET /v1/containers/{id}`
SHALL be 404 on an id nothing holds and on a malformed id — a container id is
sixteen lowercase hex characters, minted by the shared store.

#### Scenario: the roots omit the unlisted
- **WHEN** a client asks `GET /v1/containers`
- **THEN** the 200 answer contains `Doctor Who (1963)` and not
  `Behind the Sofa`

#### Scenario: an unlisted container answers by id
- **WHEN** a client asks `GET /v1/containers/0000000000000004`
- **THEN** the answer is 200

#### Scenario: ids that name nothing
- **WHEN** a client asks `GET /v1/containers/00000000000000ff` or
  `GET /v1/containers/not-an-id`
- **THEN** the answer is 404

Pinned by: `Tests/SiloTests/ServerTests.swift` (`theLibraryIsBrowsable`).

### Requirement: One container answers with its presentations
`GET /v1/containers/{id}` SHALL answer 200 with the container and, for every
item in its sequences and extras, the presentations the index holds for that
item — the same presentations the media route takes, by id, stable across
rescans. A container the index does not hold SHALL be 404. A container held by
more than one library SHALL be answered as the first of them in the order
`settings.json` lists the libraries holds it — its sidecar and that library's
presentations — and the answer SHALL name that `library`.

#### Scenario: the serial and its presentations
- **WHEN** a client asks `GET /v1/containers/0000000000000003`
- **THEN** the 200 answer's sequences list the serial's three parts, each part
  an item with its presentations

#### Scenario: a container in two libraries
- **WHEN** `settings.json` lists `films` before `films-4k`, each holds a sidecar
  for one container, and a client asks for the container
- **THEN** the 200 answer names `films` as its library and carries the
  presentations `films` holds and not those `films-4k` holds

Pinned by: `Tests/SiloTests/ServerTests.swift` (`theLibraryIsBrowsable`,
`aLibrarysContainersAreReadWithinIt`).

### Requirement: A profile is a filter, never a decision
Given `?profile=` on `GET /v1/containers/{id}`, the answer's items SHALL keep
only presentations of that profile. The silo SHALL NOT pick, substitute or
synthesise a presentation on a client's behalf: per principle 8 the silo is
not a playback engine, and a client that wants a profile reads the item's
presentations and picks. An item with no presentation of the profile SHALL
read as having none.

#### Scenario: the mobile filter
- **WHEN** a client asks `GET /v1/containers/0000000000000003?profile=mobile`
- **THEN** the 200 answer contains `Part One - mobile.mkv` and does not
  contain `"file":"Part One.mkv"` — filtered, never substituted

Pinned by: `Tests/SiloTests/ServerTests.swift` (`theLibraryIsBrowsable`).

### Requirement: A container is served as its sidecar
`GET /v1/containers/{id}/smd` SHALL answer 200 with the sidecar's bytes
exactly as the index recorded them, with `Content-Type`
`application/xml; charset=utf-8` and the document's `Content-Length`. A
container the index does not hold SHALL be 404.

#### Scenario: the bytes as they are on disk
- **WHEN** a client asks `GET /v1/containers/0000000000000003/smd`
- **THEN** the 200 answer's body equals, byte for byte, the library's
  `Doctor Who (1963)/01 - Pyramids of Mars/container.smd`, and
  `GET /v1/containers/00000000000000ff/smd` is 404

Pinned by: `Tests/SiloTests/ServerTests.swift` (`theSidecarIsServedAsItIs`).

### Requirement: A provider's id and a title are discoverable
`GET /v1/lookup?provider=&value=` SHALL require both parameters and answer 200
with a `ContainerSummary` for every container carrying the reference, directly
or through an item. `GET /v1/search?q=` SHALL require `q` (at least one
character) and answer 200 with a `SearchHit` — `container`, `item`, `title` —
for each title matching, across containers and items.

#### Scenario: a tvdb id resolves
- **WHEN** a client asks `GET /v1/lookup?provider=tvdb&value=76107`
- **THEN** the 200 answer names container `0000000000000001`

#### Scenario: a title fragment matches
- **WHEN** a client asks `GET /v1/search?q=part`
- **THEN** the 200 answer contains `Part Two`

Pinned by: `Tests/SiloTests/ServerTests.swift` (`theLibraryIsBrowsable`).

### Requirement: A presentation is served as bytes, whole and by range
`GET /v1/media/{presentation}` SHALL take a presentation's id and answer the
file, streaming; an id nothing holds SHALL be 404. The head SHALL carry
`Accept-Ranges: bytes`, an `ETag` of `"<size>-<modification time>"`, the
`Content-Length` and a `Content-Type` from the file's extension — `.mkv` as
`video/x-matroska`, `.mp4` and `.m4v` as `video/mp4`, anything else
`application/octet-stream`. One satisfiable single range — `bytes=a-b`,
`bytes=a-` or `bytes=-n`, an end past the file clipped to the last byte —
SHALL be 206 with `Content-Range: bytes <start>-<end>/<size>`; several ranges,
or a unit that is not `bytes`, SHALL be answered as the whole file; a range
the file cannot satisfy SHALL be 416 with `Content-Range: bytes */<size>`.
HEAD SHALL be answered as the GET's head alone, and the file SHALL go to the
writer a chunk at a time rather than buffered whole. A presentation placed
during the server's run SHALL be served by its new id at once, without a scan
being asked for. A presentation whose file the route finds missing SHALL be
served from the file its container's sidecar records once the route has re-read
it, when that is another file that is there, by the same id; only when the
re-read leaves no file for the id SHALL the answer be 404.

#### Scenario: the whole file
- **WHEN** a client asks `GET /v1/media/{presentation}` for a 3000-byte
  presentation
- **THEN** the answer is 200 with `Accept-Ranges: bytes`,
  `Content-Type: video/x-matroska`, an `ETag`, and the body's bytes are the
  file's

#### Scenario: a part of the file
- **WHEN** the client sends `Range: bytes=100-199`
- **THEN** the answer is 206, `Content-Range: bytes 100-199/3000`, and the
  body is exactly those hundred bytes; `bytes=2900-` answers 206 from byte
  2900 to the end, and `bytes=-10` answers with
  `Content-Range: bytes 2990-2999/3000`

#### Scenario: a range the file cannot satisfy
- **WHEN** the client sends `Range: bytes=5000-`
- **THEN** the answer is 416 with `Content-Range: bytes */3000`, and
  `GET /v1/media/0000000000000000` is 404

#### Scenario: a file moved
- **WHEN** a presentation's file is moved within its container's folder and its
  sidecar edited to name it there, and a client asks for the presentation by the
  id it had before
- **THEN** the answer is 200 with the file from its new path

Pinned by: `Tests/SiloTests/ServerTests.swift`
(`aMovedFileIsServedByTheIdItHad`, `mediaIsServedWholeAndByRange`, `rangesAreParsedAsTheSpecificationSays`,
`zPlacementIsShownThenAppliedAndRefusedTheSecondTime`).

### Requirement: The stored rulesets are read at their latest version, or the one asked for
`GET /v1/rulesets` SHALL answer 200 with one `RulesetSummary` per ruleset: its `name`; its `version`,
the latest number; its `standard`, the standard's head; and its `versions`, every version ascending,
each with its `branch`, its `parent` and `presentations`, the number of placed presentations whose
committed recipe names it. `GET /v1/rulesets/{name}` SHALL answer 200 with a `RulesetDocument`: the
`name`, the `version`, its `branch`, the `document` as the XML that was stored, byte for byte, and the
`reading` — each rule in document order with the name a recipe calls it by
(its `id`, or `#n` for its position), its scope, its conditions as fact, test and value, and its
action, and the outputs; a `version` query parameter SHALL select a version other than the latest. The
reading SHALL name the ruleset by where it was stored, whatever the document's own attributes say. A
name the silo does not hold, or a version it does not hold, SHALL be 404.

#### Scenario: the list, the latest and a named version
- **WHEN** `household` has been stored twice and a client asks
  `GET /v1/rulesets`, `GET /v1/rulesets/household` and
  `GET /v1/rulesets/household?version=1`
- **THEN** the list reads `household@2` with versions 1 and 2 on the standard, the latest answers
  version 2, and version 1's `document` equals, byte for byte, the document first stored

#### Scenario: names and versions the silo does not hold
- **WHEN** a client asks `GET /v1/rulesets/household?version=9` or
  `GET /v1/rulesets/nothing`
- **THEN** the answer is 404

#### Scenario: a reading names its rules as a recipe does
- **WHEN** a ruleset's document holds a rule with `id="commentary"` and, fifth in the document, a
  condition-less `<audio><copy/></audio>`
- **THEN** the reading names the first `commentary` and the second `#5`, each with its scope, its
  conditions and its action

#### Scenario: what each version made
- **WHEN** a ruleset's version 1 made three placed presentations and its version 2 none
- **THEN** the list reports `presentations` 3 for version 1 and 0 for version 2

Pinned by: `Tests/SiloTests/ServerTests.swift`
(`rulesetsAreVersionedAndTheOperatorGateHolds`, `aRulesetIsReadWholeADraftCheckedAndAStoreBasedOnItsHead`),
`Tests/SiloTests/CheckTests.swift` (`eachVersionReportsThePresentationsItMade`).

### Requirement: Every ruleset store is a new version, and is the operator's
`PUT /v1/rulesets/{name}` with a JSON `RulesetDocument` SHALL store the `document` as the next version
of the name — on the standard, or on the `branch` the body names — and answer 201 with the version the
silo assigned; a `version` in the body SHALL be ignored on a store, since numbering is the silo's. A
document the ruleset reader refuses SHALL NOT be stored, and the answer SHALL be 400 with a `Problem`
whose `detail` says why. A document whose bytes are those of the head of the branch it is stored to
SHALL be answered 200 with that head's version, storing nothing, whatever its `basedOn`, so that a store
sent again is answered with the version the first made. Otherwise the body SHALL carry `basedOn`, the
head of the branch it is stored to that the document was made from, or zero for a name that must be
new, when the name has a version; a store without it to a name that has one SHALL be 400 and store
nothing, and a store to a new name MAY leave it out. The store SHALL go ahead only if `basedOn` is
still the head, decided under the lock the version number is taken under, and otherwise SHALL
store nothing and answer 409 with a `Problem` naming the head. The route is the operator's.

#### Scenario: two stores are numbered in order
- **WHEN** the operator puts the household ruleset at `/v1/rulesets/household`, and then another
  document based on version 1
- **THEN** the answers are 201 with `version` 1 and then 2

#### Scenario: a document that is not a ruleset is refused
- **WHEN** the operator puts a document testing `<when fact="nope" is="1"/>`
- **THEN** the answer is 400 with `not a fact a rule can test` in the problem
  detail, and nothing is stored

#### Scenario: two editors from one base
- **WHEN** two stores of different documents to the standard are each based on version 3, the
  standard's head
- **THEN** the first is 201 with version 4, and the second is 409 naming version 4 and stores nothing

#### Scenario: a new name, and one that is not new
- **WHEN** a store is based on zero for a name the silo has no version of, and another based on zero
  for `household`
- **THEN** the first is 201 with version 1, and the second is 409

#### Scenario: a store sent again
- **WHEN** a store based on version 3, the standard's head, is answered 201 with version 4, and the same
  request is sent again
- **THEN** the second answer is 200 with version 4, and nothing is stored

#### Scenario: a store that does not say its base
- **WHEN** a document other than its head's is put for `household`, which has a version, with no
  `basedOn`
- **THEN** the answer is 400, and nothing is stored

Pinned by: `Tests/SiloTests/ServerTests.swift`
(`rulesetsAreVersionedAndTheOperatorGateHolds`, `aRulesetIsReadWholeADraftCheckedAndAStoreBasedOnItsHead`).

### Requirement: The resolver runs as a dry run
`POST /v1/rulesets/{name}/resolve` with a JSON `ResolveRequest` — one or more input specs, joined in
order as a binding's segments are, and what a binding would add to them: the optional `kind` and
`extra`, each absent when left out, the
`roles` of the audio streams a feature map names, and the track `mappings` for renumbering — SHALL
answer 200 with a `Recipe` for each of the ruleset's outputs, in the ruleset's order, resolved
against its latest version, or the version `?version=` names: each with its `ruleset` as
`name@version`, its output, one decision per stream naming the `rule` that made it, the `layout`,
and `warnings`. A ruleset or version the silo does not hold SHALL be 404; an input spec the silo
refuses, or specs that cannot be joined, SHALL be 400 with the reason; and a stream no rule decides
for any output SHALL be 422 with a `Problem` detail naming the stream and the output. The route is a
dry run: no source, binding, recipe, job, library, index or ruleset SHALL change because of it, and
nothing is encoded.

#### Scenario: the recipe before anything is encoded
- **WHEN** a client posts the input spec of an episode with a lossless main mix and a commentary to
  `/v1/rulesets/household/resolve`, `household` being at version 2 with one output
- **THEN** the 200 answer holds one recipe, whose decisions name the rules `lossless-main` and
  `commentary` for the two audio streams, and whose ruleset reads `household@2`

#### Scenario: an extra resolved without a binding
- **WHEN** the same input spec is posted with `extra` true against a ruleset whose first video rule
  holds when `extra` is true
- **THEN** the recipe's video decision names that rule, and posted without `extra` it does not

#### Scenario: a stream no rule decides
- **WHEN** the same input spec is posted against a ruleset whose only rule is a video catch-all
- **THEN** the answer is 422 with `no rule decides audio 1` in the problem detail

Pinned by: `Tests/SiloTests/ServerTests.swift`
(`rulesetsAreVersionedAndTheOperatorGateHolds`, `theDryRunTakesWhetherTheItemIsAnExtra`).

### Requirement: The operator's credential gates mutation; the server is told itself through its state directory
Every mutation route on this surface — the library routes and the ruleset
store — and the last-walk read SHALL
require the `Authorization` header to carry a bearer the operator credential
accepts, per [onboarding](../onboarding/spec.md); a missing or wrong bearer
SHALL be 401. No credential installed SHALL mean no operator route works, which
is the safe way round for a server otherwise open on a household network. The
read routes SHALL answer without any token. Of its environment the silo SHALL
read only `SILO_STATE_DIR`, before anything is served; everything else it is
told — where it listens and which libraries it serves — SHALL come from
`silo.json` and `settings.json` in its state directory, as
[configuration](../configuration/spec.md) sets out.

#### Scenario: the gate on the routes this spec owns
- **WHEN** a client puts `/v1/rulesets/household` with no `Authorization`
  header, or with `Bearer wrong`
- **THEN** the answer is 401 both times, while `Bearer secret` — the token the
  installed credential accepts — is 201, and the last-walk read follows the same rule

#### Scenario: the environment the server reads
- **WHEN** the suite's server is brought up over a state directory whose
  `settings.json` names the library `main` and whose credential accepts
  `secret`
- **THEN** its environment is `SILO_STATE_DIR` alone, and the read routes
  answer under the library `main`

Pinned by: `Tests/SiloTests/ServerTests.swift`
(`rulesetsAreVersionedAndTheOperatorGateHolds`, `aScanIsAnOperatorsToo`).

### Requirement: A ruleset's branches are listed, started, stored on and promoted
`GET /v1/rulesets/{name}/branches` SHALL answer 200 with each branch of the ruleset — its name,
its base, its head, the standard version it is up to date with, and whether it is closed — the
standard first. `POST /v1/rulesets/{name}/branches` with a branch name and a standard version SHALL
start a branch from that version and answer 201. A branch of that name started from that version SHALL
be answered 200 with the branch as it stands, so that a start sent again is answered as the first was;
a name taken in the ruleset by a branch from another version is 409, and a version not on the standard
is 400. `PUT /v1/rulesets/{name}` SHALL accept a `branch`, storing on that
branch, and an `upToDateWith`, the standard version the stored document takes in; a closed branch is
409. `POST /v1/rulesets/{name}/branches/{branch}/promote` SHALL promote the branch and answer 201
with the standard's new version, or 409 with a `Problem` naming the standard versions the branch has
not taken in; a branch its promotion has closed SHALL be answered 200 with the standard version that
promotion made. Every route here that changes something is the operator's. A ruleset or branch the
silo does not hold is 404.

#### Scenario: a branch is started, stored on and promoted
- **WHEN** the operator starts `trial` from `household@7`, puts a document on it, and promotes it
  while the standard's head is 7
- **THEN** the answers are 201, 201 with version 8, and 201 with version 9, and the branch list
  shows `trial` closed

#### Scenario: a promotion that would lose the standard's work
- **WHEN** the standard gained version 9 after `trial` was started from 7, and the operator
  promotes `trial`
- **THEN** the answer is 409 naming version 9, and the standard's head is still 9

#### Scenario: a branch started again
- **WHEN** the operator starts `trial` from `household@7`, sends the same request again, and then
  starts `trial` from `household@6`
- **THEN** the answers are 201, 200 with the same branch, and 409

#### Scenario: a promotion sent again
- **WHEN** `trial` is promoted as version 9, and the promotion is sent again
- **THEN** the second answer is 200 with version 9, and nothing is stored

Pinned by: `Tests/SiloTests/ServerTests.swift` (`aBranchIsStartedStoredOnAndPromoted`).

### Requirement: The out-of-date presentations of a library are read, and so is a promotion's impact
`GET /v1/libraries/{library}/out-of-date` SHALL answer 200 from the check records: each out-of-date
presentation with its container, item, file and profile, the committed recipe that made it, the stack
it was made by and the stack it was checked against, every stream that would change with what it got
and what it would get, and its binding's sources with their copies; the number of the library's placed
presentations still to be checked; and the number placed without a job. `GET
/v1/rulesets/{name}/branches/{branch}/impact` SHALL answer, in the same shape, the presentations that
promoting the branch would put out of date, resolved on request and recording nothing. Both SHALL be
open, as the queue is, and a copy SHALL be rendered without its secret. A library, ruleset or branch
the silo does not hold is 404.

#### Scenario: a promotion's impact is its outcome
- **WHEN** a branch's impact is read, the branch is then promoted with nothing else changing, and the
  background check finishes
- **THEN** the library's out-of-date presentations are those the impact listed, and none is still to
  be checked

#### Scenario: presentations with no recipe are counted
- **WHEN** a library holds one presentation placed by a job and two placed without one, and the rules
  have changed so that every one of them would be made differently
- **THEN** the report lists the one, and counts two placed without a job

Pinned by: `Tests/SiloTests/CheckTests.swift` (`aPromotionThatChangesADecisionLeavesThePresentationOutOfDate`, `aContainersRulesReachThePresentationsBelowItAndNoOthers`), `Tests/SiloTests/ServerTests.swift` (`theOutOfDateReportAndABranchsImpactAreReadOpenly`).

### Requirement: A rules document is checked as a store would check it, and nothing is stored
`POST /v1/rulesets/{name}/check` with a `RulesetDocument` SHALL check the name as a store checks it and
read the document as a store reads it, and SHALL answer 200 with the reading a `GET` of the stored
document would carry, or 400 with a `Problem` whose detail is the one a store of the same document
under the same name would give. It SHALL store nothing and change nothing, and SHALL be answered
without a token, as the resolver's dry run is.

#### Scenario: a mistyped fact
- **WHEN** a client checks a document testing `<when fact="subtitle.forcd" is="true"/>`
- **THEN** the answer is 400 with the detail a store would give, and no version is added

#### Scenario: a draft that reads
- **WHEN** a client checks a document the reader accepts
- **THEN** the answer is 200 with its reading, and no version is added

Pinned by: `Tests/SiloTests/ServerTests.swift`
(`aRulesetIsReadWholeADraftCheckedAndAStoreBasedOnItsHead`).

### Requirement: A draft's impact on placed presentations is read, and nothing is stored
`POST /v1/rulesets/{name}/impact` with a draft document and the version it is based on SHALL answer
200 with every placed presentation whose committed recipe names a version on the base's branch,
resolved again as the background check resolves it but with the draft in place of the ruleset, the
rest of its stack as it stands, and reported as the out-of-date report reports a presentation — its
container, item and file, the stack that made it, the streams that would change from what to what,
and its binding's sources with their copies, never their secrets — leaving out each the draft would
make as it was made. A document the reader refuses SHALL be 400 as a check answers it, and a ruleset or
base the silo does not hold 404. It SHALL record nothing and change nothing, and SHALL be answered
without a token.

#### Scenario: a draft's impact is what the check finds once it is in force
- **WHEN** a draft's impact is read, the draft is then stored as the head of its base's branch with
  nothing else changing, and the background check finishes
- **THEN** the presentations the check reports out of date are those the impact listed

Pinned by: `Tests/SiloTests/CheckTests.swift` (`aDraftsImpactIsWhatTheCheckFindsOnceItIsInForce`),
`Tests/SiloTests/ServerTests.swift` (`aRulesetIsReadWholeADraftCheckedAndAStoreBasedOnItsHead`).

### Requirement: Trials are listed, served by range, fetched again and deleted
`GET /v1/trials` SHALL answer 200 with every tried trial: its job, its recipe's ruleset, version and
the branch the version is on, its binding, its output's profile, and the encode's result, filtered by
`ruleset` and `branch` when they are given. `GET /v1/trials/{job}/file` SHALL serve the trial's output
as a presentation is served, whole and by range. `POST /v1/trials/{job}/fetch` SHALL fetch an encoded
trial's output again and answer the job, 409 for a trial that is not encoded and 502 when the node
holding the output does not give it. `DELETE /v1/trials/{job}` SHALL delete the output and the job's
record, leaving its recipe committed, and answer 204. Fetching and deleting SHALL be the operator's.
For the file and the deletion a job that is not a tried trial SHALL be 404, and for the fetch a job
that is not a trial; a deletion of a trial the silo deleted, as its record of what it deleted holds,
SHALL be answered 204.

#### Scenario: a trial served and deleted
- **WHEN** a client asks for a tried trial's file with a range, and the operator then deletes the
  trial
- **THEN** the range is served as 206, and the trial is no longer listed

#### Scenario: a trial deleted again
- **WHEN** the operator deletes a tried trial, and sends the same delete again
- **THEN** both answers are 204

Pinned by: `Tests/SiloTests/ServerTests.swift` (`yTrialsAreListedServedAndDeletedOverTheAPI`). A trial deleted again is pinned by the same and by `Tests/SiloTests/JobTests.swift` (`aTrialIsKeptApartFromTheLibraryAndNeverPlaced`).

### Requirement: An unavailable library is kept, and says so
A library SHALL be unavailable while its folder does not exist, or while its last walk found no
container at its top level where the index holds containers for it. While a library is unavailable
the silo SHALL keep its index rows, SHALL list it with `"available":false`, and SHALL answer its media
route with 503. The silo SHALL log each change of a library's availability once. The boot SHALL NOT
stop for an unavailable library.

#### Scenario: a drive that is not there
- **WHEN** the silo boots with a library's folder missing
- **THEN** it serves every other library, lists that one unavailable, keeps its containers
  browsable, and answers 503 for its presentations

Pinned by: `Tests/SiloTests/LibrariesTests.swift` (`aDriveLateToMountIsUnavailableAndTheRestAreServed`,
`aFolderThatGoesIsUnavailableAndItsIndexKept`), `Tests/SiloTests/ServerTests.swift`
(`aLibraryWhoseFolderGoesIsKeptAndSaysSo`), `Tests/SiloStoreTests/IndexTests.swift`
(`anEmptyMountPointForgetsNothing`). That each change is logged once is pinned by nothing yet.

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

### Requirement: A container's own fields are edited in one library, on the sidecar the editor read
`PUT /v1/libraries/{library}/containers/{id}` with a JSON `ContainerEdit` — `document`, the
container as its repository XML; `basedOn`, the digest of the sidecar it was made from;
`dryRun`; `attributions`, optional, each a `subject`, `provider`, `value` and `read`, the `yyyy-mm-dd` day it was read; and `declined`,
optional, each a `provider` and `value` — SHALL set the container's own fields in that library's sidecar to the document's,
and SHALL change none of the library's facts but the paths of the folders it moves, the attributions of the
container's own fields and its declined refs: its presentations, its rules and its artwork's attributions stay as they
stand. With `attributions` absent, the sidecar's attributions of the container's own fields SHALL
stand as they are; present, they SHALL replace them, and one whose subject is an artwork kind, or whose `read`
is not a calendar date, SHALL be 400. With `declined` absent, the sidecar's declined refs SHALL stand as they are; present,
they SHALL replace them. A sidecar's digest is the SHA-256 of its bytes as the index read
them, in lowercase hexadecimal, and the `LibraryContainer` a library's container route answers
SHALL carry it as `digest`. The answer SHALL be a `ContainerEditResult`: `applied`, the
sidecar's bytes as written or as they would be, their `digest`, the `findings`, and `moves`, each a
folder's path relative to the library `from` and `to`, made or as they would be made.

- A document that cannot be read, or that names another container, SHALL be 400, and a library
  the silo does not serve or a container it does not hold SHALL be 404.
- An edit whose document's own fields, attributions and declined refs are those the sidecar already
  holds SHALL be answered 200 with `applied` true, the sidecar as it stands and no `moves`, whatever
  its `basedOn`, and SHALL write and move nothing, so that an edit sent again is answered as the first
  was.
- Otherwise, a `basedOn` that is not the digest of the sidecar the library holds SHALL be 409, decided
  under the lock the write is made under, with a `Problem` naming the digest it holds; nothing
  SHALL be written.
- An edit whose resulting sidecar has an error-severity finding SHALL be 422, carrying the
  result with its findings, and nothing SHALL be written. Besides the validator's checks, an
  item the document no longer declares SHALL be an error when the library holds presentations
  of it (`item <id> has presentations in this library`) or a sidecar for the container it names
  (`item <id> is a container this library holds`). An attribution, carried or left standing, of a
  field the document does not have is the validator's error
  (`<subject> is attributed to <provider> but the container has none`), so an outline is not
  removed while its attribution stands.
- An edit with `dryRun` true SHALL be answered 200 with `applied` false and write nothing, and when it
  would apply SHALL NOT wait for a walk of the library.
- Otherwise the silo SHALL write the sidecar; SHALL rename the container's folder when the name
  the layout gives it is no longer the folder's, recording the new path in its parent's sidecar;
  SHALL rename the folder of each child the container holds whose position among its children the
  edit changed, recording each new path in the container's sidecar; SHALL re-read each sidecar it
  wrote, and each container it moved with the containers beneath it, into the index, under the same
  lock as the moves, so that no request finds a moved container at its old path, and SHALL walk the
  library for it only when a folder could not be renamed or its new path not recorded; and SHALL answer
  200 with `applied` true, so that the next read of the container shows the edit. A rename
  that fails SHALL leave that folder where it is and SHALL be a warning-severity finding,
  `folder "<from>" could not be renamed "<to>": <reason>`; the rest of the edit stands.
- A presentation's id SHALL be the same after a move as before it.

The route SHALL require the operator's bearer, as every route that writes does; a missing or
wrong bearer SHALL be 401.

#### Scenario: a title corrected
- **WHEN** the operator puts a container's document with its year changed from 1997 to 1979,
  based on the digest the library's container route answered
- **THEN** the answer is 200 with `applied` true, the library's container reads the year 1979,
  its folder is renamed from `Alien (1997)` to `Alien (1979)` and listed in `moves`, and its
  presentations, keeping their ids, its children's paths and its rules are as they were

#### Scenario: an edit made from a sidecar that has changed
- **WHEN** an edit is based on a digest, and the sidecar has since been changed by another edit
- **THEN** the answer is 409 naming the digest the library holds, and the sidecar is unchanged

#### Scenario: an edit sent again
- **WHEN** an edit changing a container's year is put and applied, and then put again with the same
  document and the same `basedOn`
- **THEN** the second answer is 200 with `applied` true and no `moves`, and the sidecar is as the
  first edit wrote it

#### Scenario: an alternative a presentation names
- **WHEN** an edit removes the `theatrical` alternative, and the library holds two presentations
  of that alternative
- **THEN** the answer is 422 with an error for each presentation naming the alternative, and the
  sidecar is unchanged

#### Scenario: an item that has presentations
- **WHEN** an edit removes item `part1`, of which the library holds a presentation
- **THEN** the answer is 422 with the finding `item part1 has presentations in this library`,
  and the sidecar is unchanged

#### Scenario: a dry run
- **WHEN** an edit that would apply is put with `dryRun` true
- **THEN** the answer is 200 with `applied` false and the sidecar as it would be written, and the
  sidecar on disk is unchanged

#### Scenario: an edit without the operator's bearer
- **WHEN** an edit is put with no `Authorization` header
- **THEN** the answer is 401

#### Scenario: a child inserted before another
- **WHEN** a series holding a serial in `01 - Pyramids of Mars` is edited to name another child
  before it
- **THEN** the serial's folder is renamed `02 - Pyramids of Mars`, the series' sidecar records
  `02 - Pyramids of Mars/container.smd`, and the presentations beneath keep their ids

#### Scenario: an outline taken with its attribution
- **WHEN** the operator puts a document with a new outline, carrying an attribution of `outline` to
  provider `tmdb`
- **THEN** the answer is 200 with `applied` true, and the library's container reads the outline with
  that attribution

#### Scenario: an edit that carries no attributions
- **WHEN** a container's outline is attributed to a provider, and an edit changing only its year
  carries no `attributions`
- **THEN** the outline's attribution stands

#### Scenario: an attributed outline removed alone
- **WHEN** an edit removes a container's outline and carries no `attributions`, and the sidecar
  attributes the outline to `tmdb`
- **THEN** the answer is 422 with the finding
  `outline is attributed to tmdb but the container has none`, and the sidecar is unchanged

#### Scenario: a ref declined
- **WHEN** the operator puts a container's document unchanged, carrying `declined` with provider
  `tmdb` and one value
- **THEN** the answer is 200 with `applied` true, the library's container reads that declined ref,
  and its own fields are as they were

#### Scenario: an attribution read on no day there is
- **WHEN** the operator puts a document carrying an attribution whose `read` is `2026-02-30`
- **THEN** the answer is 400, and the sidecar is unchanged

Pinned by: `Tests/SiloTests/ServerTests.swift` (`aContainersOwnFieldsAreEditedOntoTheSidecarRead`,
`anEditMovesTheFoldersItRenames`, `anEditCarriesTheAttributionsOfItsFields`,
`anEditCarriesTheRefsItDeclines`), `Tests/SiloTests/LibrariesTests.swift`
(`aDryRunDoesNotWaitForTheLibrary`, `anEditThatRenamesAFolderReadsOnlyWhatMoved`,
`aContainerMovedIntoTheFolderAnotherLeftIsHeldThere`).

### Requirement: A container's artwork is read, put and removed by kind
The `LibraryContainer` a library's container route answers SHALL carry `artwork`, the kinds the
container's folder holds, read from the folder when asked rather than from the index.
`GET /v1/libraries/{library}/containers/{id}/artwork/{kind}` SHALL answer 200 with the kind's
image and its content type, or 404 when the folder holds none; it is a read route, and SHALL
answer without a token. `PUT` on the same path SHALL take the image's bytes and SHALL accept a
JPEG or a PNG, told by the bytes' signature rather than the declared type: anything else SHALL be
415, and an image over 25 MB SHALL be 413. It SHALL write the file as `<kind>.jpg` or
`<kind>.png` by writing beside it and renaming, SHALL remove the kind's file in the other format
if there is one, and SHALL answer 200 with the kind and its format. A `PUT` MAY carry the query parameters `provider`, `value` and `read`, the
`yyyy-mm-dd` day the image was read from the provider, all or none, some alone or a `read` that is not
a calendar date being 400: with them, the silo SHALL record in the container's sidecar the
attribution of `artwork/<kind>` to that provider and value, read that day, and without them SHALL remove any
attribution the kind had. When a put records an attribution, the sidecar SHALL be written before
the image, and when it removes one, the image before the sidecar, so that an interrupted put
credits the provider for too much rather than leaving its image uncredited. A sidecar a put or a
delete writes SHALL be re-read into the index, and its digest changes as after an edit. `DELETE`
on the same path SHALL remove the kind's file, and the kind's attribution if it has one, and
answer 204, as it SHALL when the folder holds none, so that a removal sent again is answered as the
first was. A kind that is not one of
the artwork kinds, a library the silo does not serve, and a container it does not hold SHALL be
404. `PUT` and `DELETE` SHALL require the operator's bearer; a missing or wrong bearer SHALL be
401.

#### Scenario: a poster put and served
- **WHEN** the operator puts a JPEG as a container's `poster`
- **THEN** the answer is 200, the container's `artwork` includes `poster`, and getting the
  poster answers the same bytes as `image/jpeg`

#### Scenario: a PNG replaces a JPEG
- **WHEN** the operator puts a PNG as the `poster` of a container whose folder holds
  `poster.jpg`
- **THEN** the folder holds `poster.png` and no `poster.jpg`

#### Scenario: a file that is not an image
- **WHEN** the operator puts a text file as a `poster`
- **THEN** the answer is 415, and the folder is unchanged

#### Scenario: a poster removed
- **WHEN** the operator deletes a container's `poster`
- **THEN** the answer is 204, the folder holds no poster, and getting the poster is 404

#### Scenario: a poster removed twice
- **WHEN** the operator deletes a container's `poster`, and then deletes it again
- **THEN** both answers are 204, and the folder holds no poster

#### Scenario: a poster put with its attribution
- **WHEN** the operator puts a JPEG as a container's `poster` with `provider` `tmdb`, `value` `348`
  and `read` `2026-11-05`
- **THEN** the answer is 200, and the container carries an attribution of `artwork/poster` to
  `tmdb` with value `348`, read on 2026-11-05

#### Scenario: an attributed poster replaced with the operator's own
- **WHEN** a container's `poster` is attributed to a provider, and the operator puts a PNG as its
  `poster` with no provider
- **THEN** the poster is the PNG, and the container carries no attribution of it

#### Scenario: a provider with no value
- **WHEN** the operator puts a poster with a `provider` and no `value`
- **THEN** the answer is 400, and the folder and the sidecar are unchanged

#### Scenario: a poster put with no day it was read
- **WHEN** the operator puts a poster with a `provider` and a `value` and no `read`, or a `read` of
  `2026-02-30`
- **THEN** the answer is 400, and the sidecar is unchanged

Pinned by: `Tests/SiloTests/ServerTests.swift` (`aContainersArtworkIsPutServedAndRemoved`,
`aContainersArtworkIsPutWithItsAttribution`).

### Requirement: Containers are made in a library without a file
`POST /v1/libraries/{library}/containers` with a JSON `ContainerCreate` — `documents`, one or more
containers as repository XML; `parent`, the id of a container the library holds, or absent;
`dryRun`; and `attributions`, optional, each naming the `container` in the request it belongs to,
with its `subject`, `provider`, `value` and `read`, the `yyyy-mm-dd` day it was read — SHALL make each container in that library as a placement would make it, and SHALL place
no file. The documents SHALL form one tree: exactly one of them, the top, is named as a child by
none of the others, and every other is named as a child by a document in the request. With a
`parent`, the top SHALL be filed beneath the parent's folder; without one, at the top of the
library. Each container's sidecar SHALL hold the document's own fields, the request's attributions of
them, and no presentations, and
each parent's sidecar SHALL record its child's path. The answer SHALL be a `ContainerCreateResult`:
`applied`, the `writes`, each a sidecar's path relative to the library and whether it is new, and
the `findings`.

- A document that cannot be read, documents that do not form one tree, and an attribution naming a
  container the request does not carry or an artwork kind, or whose `read` is not a calendar date,
  SHALL be 400, and a
  library the silo does not serve or a `parent` it does not hold SHALL be 404.
- A request every one of whose containers the library already holds, filed where the request files
  it, with the document's own fields and the request's attributions of them, SHALL be answered 200
  with `applied` true and no writes, and SHALL write nothing, so that containers made again are
  answered as they were the first time.
- Otherwise, a request with an error-severity finding SHALL be 422, carrying the result with its findings, and
  nothing SHALL be written. Besides the validator's checks on each sidecar, it SHALL be an error
  when the library already holds a container in the request
  (`container <id> is already at "<path>"`), when the parent's own fields do not name the top as a
  child (`<parent> does not name <top> as a child`), and when a folder the request would use holds a
  sidecar for another container (`the folder for <title> already holds <id>`).
- A request with `dryRun` true SHALL be answered 200 with `applied` false and write nothing.
- Otherwise the silo SHALL make the folders, write the new sidecars from the top down and then the
  parent's, re-read each sidecar it wrote into the index, and answer 200 with `applied` true, so
  that the next read of the library shows the containers. It SHALL NOT walk the library.

The route SHALL require the operator's bearer, as every route that writes does; a missing or wrong
bearer SHALL be 401.

#### Scenario: a series made at the top of an empty library
- **WHEN** the operator creates a series, one of its seasons and one serial of that season in a
  library with nothing in it, with no parent
- **THEN** the answer is 200 with `applied` true and three new sidecars, and the library's
  containers answer the series, with the season and the serial beneath it and no presentations

#### Scenario: a season made beneath a series the library holds
- **WHEN** the operator creates a season beneath a series the library holds, whose own fields name
  the season as a child
- **THEN** the season's sidecar is new, the series' sidecar is updated with the season's path alone,
  and the series' presentations and own fields are as they were

#### Scenario: a container the library already holds
- **WHEN** a request carries a serial the library already holds, beneath a season it does not
- **THEN** the answer is 422 with the finding that the serial is already at its folder, and nothing
  is written

#### Scenario: containers made again
- **WHEN** the operator creates a season and one serial beneath a series the library holds, and then
  sends the same request again
- **THEN** the second answer is 200 with `applied` true and no writes, and the library holds the season
  and the serial once

#### Scenario: a parent that does not name the top
- **WHEN** a season is created beneath a series the library holds, and the series' sidecar does not
  name the season as a child
- **THEN** the answer is 422 with the finding that the series does not name the season, and nothing
  is written

#### Scenario: a dry run
- **WHEN** a request that would apply is posted with `dryRun` true
- **THEN** the answer is 200 with `applied` false and the writes it would make, and the library is
  unchanged

#### Scenario: a placement into a container made this way
- **WHEN** a serial has been created with no presentations, and a presentation of one of its parts
  is then placed with a lineage carrying a different outline for the serial
- **THEN** the serial's sidecar keeps the outline it was created with, and holds the presentation

#### Scenario: a create without the operator's bearer
- **WHEN** a create is posted with no `Authorization` header
- **THEN** the answer is 401

#### Scenario: a film made with an attributed outline
- **WHEN** the operator creates a film with an outline, and the request attributes the film's
  outline to provider `tmdb`
- **THEN** the film's new sidecar holds the outline and its attribution, and the library's container
  reads both

#### Scenario: a film made with an attribution read on no day there is
- **WHEN** the operator creates a film whose request attributes its outline with a `read` of
  `2026-02-30`
- **THEN** the answer is 400, and nothing is made

Pinned by: `Tests/SiloTests/ServerTests.swift` (`containersAreMadeInALibraryWithoutAFile`,
`aCreateCarriesItsAttributions`).

### Requirement: A library is laid out again on request
`POST /v1/libraries/{library}/layout` with a JSON body of `dryRun` SHALL rename every container
folder in the library whose name is not the one the layout gives its container, from the top of
the library down, recording each new path in the sidecar of the container that holds it, and SHALL
re-read the library into the index under the same lock as the moves, so that a request asked for
while folders move waits for the turn and finds each moved container where it went. It SHALL answer a `LayoutResult`: `applied`, the `moves`, each a
folder's path relative to the library `from` and `to`, and the `findings`. A rename that fails SHALL
leave that folder where it is, SHALL be a warning-severity finding,
`folder "<from>" could not be renamed "<to>": <reason>`, and SHALL NOT stop the rest. A dry run SHALL
answer the moves it would make and move nothing. A library the silo does not serve SHALL be 404, and
an unavailable one SHALL be 503. A presentation's id SHALL be the same after the layout as before
it. The route SHALL require the operator's bearer; a missing or wrong bearer SHALL be 401.

#### Scenario: a library whose folders were renamed by hand
- **WHEN** a library holds a series whose season is in `Season 13` and whose serial is in
  `Season 13/Pyramids of Mars`, and the operator lays the library out
- **THEN** the moves are `Doctor Who (1963)/Season 13` to `Doctor Who (1963)/01 - Season 13` and
  then the serial's folder within it, the sidecars record the new paths, the walk warns of
  nothing, and each presentation has the id it had

#### Scenario: a dry run
- **WHEN** the operator asks for the layout of a library with `dryRun` true
- **THEN** the answer lists the moves and the library is unchanged

Pinned by: `Tests/SiloTests/ServerTests.swift` (`aLibraryIsLaidOutAgain`),
`Tests/SiloLibraryTests/RelayoutTests.swift` (`aLibraryRenamedByHandIsLaidOutFromTheTopDown`),
`Tests/SiloTests/LibrariesTests.swift` (`aRefreshAskedForWhileFoldersMoveFindsWhereTheyWent`).

### Requirement: A container's first date and credits are served
A `Container` in the read answers SHALL carry the sidecar's `premiered`, as `yyyy-mm-dd`, and its
`cast` and `crew`, each a list of participants with a `name`, `roles` and `externalRefs` in the
order credited, `roles` an array of the characters played or the jobs done, in the order credited,
and empty when the credit gives none. A participant on a feature SHALL carry its `externalRefs` too. A `ContainerSummary`,
wherever one is served, SHALL carry the container's `premiered`, so that a season's answer lists each
of its episodes' titles and dates. An edit and a create SHALL take them in the container's document, as
they take its other fields.

#### Scenario: an episode's date and credits
- **WHEN** an episode container that premiered on 2022-09-21, with a cast member playing a character
  and a director carrying a `wikidata` reference, is read
- **THEN** the 200 answer carries `"premiered":"2022-09-21"`, the cast member with the character as
  their one role, and the director in `crew` with `"roles":["Director"]` and that reference

#### Scenario: a season lists its episodes' dates
- **WHEN** a season holding two episode containers, each with a title and a first date, is read
- **THEN** each child's summary carries the episode's title and its `premiered`

Pinned by: `Tests/SiloTests/ServerTests.swift` (`aContainersFirstDateAndCreditsAreServed`,
`aSeasonListsItsEpisodesDates`).

### Requirement: An image is held by its digest for a store to put
`PUT /v1/blobs/{digest}`, where the digest is the SHA-256 of the image's bytes in lowercase
hexadecimal, SHALL take the image's bytes and SHALL accept a JPEG or a PNG, told by the bytes'
signature, as the artwork route does: anything else SHALL be 415, and an image over 25 MB SHALL be
413. Bytes whose SHA-256 is not the digest named SHALL be 400, and nothing SHALL be held. Otherwise the
silo SHALL hold the bytes under `blobs/` in its state directory, by writing beside them and renaming,
and SHALL answer 204, as it SHALL when it already holds them, writing nothing. `GET` on the same path
SHALL answer 200 with the blob's `digest` and `size` in bytes when the silo holds it, and 404 when it
does not. A put of a blob the silo holds
SHALL begin its day again. A blob that no store under way names SHALL be removed once a day has passed
since it was last put. Both routes SHALL require the
operator's bearer; a missing or wrong bearer SHALL be 401.

#### Scenario: an image held by its digest
- **WHEN** the operator puts a JPEG at the blob route named by its SHA-256
- **THEN** the answer is 204, and asking after the same digest answers 200

#### Scenario: bytes that are not the digest named
- **WHEN** the operator puts a JPEG at the blob route named by another image's SHA-256
- **THEN** the answer is 400, and asking after either digest answers 404

#### Scenario: an image put twice
- **WHEN** the operator puts the same JPEG at its blob route twice
- **THEN** both answers are 204, and the silo holds the image once

#### Scenario: a blob nothing names
- **WHEN** a blob was put more than a day ago, and no store under way names it
- **THEN** the silo no longer holds it, and asking after its digest answers 404

Pinned by: `Tests/SiloTests/ServerTests.swift` (`anImageIsHeldByItsDigestForAStoreToPut`),
`Tests/SiloStoreTests/BlobStoreTests.swift` (`aBlobIsKeptADayUnlessAStoreNamesIt`).

### Requirement: A library's store is taken at once, under the key it names, and made in the background
`POST /v1/libraries/{library}/stores` with a JSON `StoreRequest` — `key`, a name chosen by whoever
sends it, of letters, digits, `-`, `_` and `.`, up to 128 of them; and `steps`, each exactly one of the
four, in the order they are to be made, `create`, carrying `documents`,
`parent` and `attributions` as a `ContainerCreate` does; `edit`, carrying `container`, `document`,
`basedOn`, `attributions` and `declined` as a `ContainerEdit` does; `putArtwork`, carrying
`container`, `kind`, `image`, the digest of a blob, and `provider`, `value` and `read`, all or none, as
the artwork route takes them; and `removeArtwork`, carrying `container` and `kind` — SHALL check the
store before making any of it, SHALL record it, and SHALL answer at once with its `StoreRecord`.

- The check SHALL refuse the store when a document cannot be read or names another container, when
  an edit's `basedOn` is not the digest of the sidecar the library holds and its document is not what
  the sidecar already holds, when an `image` names a blob the silo does not hold, or when a step names a
  container the library does not hold and no earlier step makes. An edit of a container an earlier
  step makes SHALL NOT be checked against a base; with an empty `basedOn` it SHALL be made on the
  sidecar the earlier steps left, which its sender could not have read. A store the check refuses SHALL be
  recorded as `refused` with none of its steps made, naming the first step refused and the reason, and
  SHALL be answered 202 as a store taken is.
- A store the check passes SHALL be answered 202 and SHALL be made in the background, its steps in
  order, each as its own route makes it and with that route's findings, in one turn of the library's
  lane, so that no other write to the library and no walk of it comes between them. A step that moves
  folders SHALL have the library walked before the next step is made, so that each later step finds
  what moved where it now is. A step its route would refuse SHALL end the store there, recorded as
  `refused` at that step with the route's words and findings; the steps before it stand.
- A request naming a key the library has a store for SHALL be answered that store's record with 200
  when its steps are the store's, and 409 when they are not; nothing SHALL be made again.
- A library the silo does not serve SHALL be 404. A key that cannot be one, and a step that is not
  exactly one of the four, SHALL be 400, and no store SHALL be recorded.

The route SHALL require the operator's bearer; a missing or wrong bearer SHALL be 401.

#### Scenario: a store of an edit, a creation beneath it and its artwork
- **WHEN** the operator sends a store of three steps: an edit naming a new season as a child of a series
  the library holds, the season's creation beneath the series, and a put of a poster on the season from
  a blob the silo holds
- **THEN** the answer is 202, and once the store is made the series names the season, the library holds
  the season, and the season's folder holds the poster

#### Scenario: a store sent twice
- **WHEN** the operator sends a store, and then sends the same key with the same steps
- **THEN** the second answer is 200 with the first store's record, and each step is made once

#### Scenario: a key sent again with other steps
- **WHEN** the operator sends a store, and then sends the same key with a step more
- **THEN** the second answer is 409, and the second request's steps are not made

#### Scenario: an edit on a sidecar that has changed
- **WHEN** a store's second step edits a container whose sidecar has changed since the edit's base
- **THEN** the store is recorded as refused at its second step, and none of its steps is made

#### Scenario: an image the silo does not hold
- **WHEN** a store's step puts artwork from a digest the silo holds no blob for
- **THEN** the store is recorded as refused at that step, and none of its steps is made

#### Scenario: an edit of a container the store makes
- **WHEN** a store's first step makes a series, and its second edits the series with an empty base,
  declining a special
- **THEN** the store is made, and the series' sidecar declines the special

#### Scenario: a step the silo refuses as it is made
- **WHEN** a store's second step creates a container the library already holds, beneath a container
  its first step made
- **THEN** the store is recorded as refused at its second step with the route's finding, its first
  step is made, and its third is not

#### Scenario: a step of two kinds
- **WHEN** the operator sends a store one of whose steps both puts a poster and removes it
- **THEN** the answer is 400, and no store is recorded under its key

Pinned by: `Tests/SiloTests/StoreServiceTests.swift` (`aStoreIsMadeInOrderAndSentTwiceIsMadeOnce`,
`aStoreTheCheckRefusesMakesNothing`, `aStepTheSiloRefusesEndsTheStoreThere`,
`anEditOfAContainerTheStoreMadeIsOnWhatItMade`, `aStepIsOneKindInItsJSON`),
`Tests/SiloTests/ServerTests.swift` (`aStoreIsTakenAtOnceAndSaidAtARouteOfItsOwn`).

### Requirement: A store is said at a route of its own, and resumed when the silo starts
`GET /v1/libraries/{library}/stores/{key}` SHALL answer the store's `StoreRecord`: its `key`; its
`state`, `underWay`, `made` or `refused`; `made`, how many of its steps are made; `step`, the index of
the step under way or refused, while there is one, and none for a store refused before any step was
tried; and, when it is refused, the `reason` in the route's words and the `findings` when the route
gave them. A step SHALL be said by its index in the
request, and the record SHALL carry nothing of the request's prose. A key the library has no store for
SHALL be 404. The route SHALL require the operator's bearer.

Each store SHALL be kept as one JSON file under `stores/` in the silo's state directory, written whole
and atomically after each step is made, and kept for thirty days after it was last written, after
which its key is free. A store under way when the silo stops SHALL be resumed when it starts, at the
step it was making; each step's route answers a step made already as made, so a step made before the
silo stopped is made once.

#### Scenario: a store said as it is made
- **WHEN** a store of three steps has made its first and is making its second
- **THEN** its record says it is under way, with one step made and step 1 under way

#### Scenario: a store resumed
- **WHEN** the silo stops after a store has made its first step of three and before the record says
  so, and is started again
- **THEN** the store is made from its first step, each of its steps is made once, and its record says
  it is made with three steps made

#### Scenario: a store whose library the silo no longer serves
- **WHEN** a store is under way when the silo stops, and the silo starts again without its library
- **THEN** the store is recorded as refused at no step, with a reason naming the library

#### Scenario: a key the library has no store for
- **WHEN** the operator asks after a key no store in the library was sent with
- **THEN** the answer is 404

Pinned by: `Tests/SiloTests/ServerTests.swift` (`aStoreIsTakenAtOnceAndSaidAtARouteOfItsOwn`),
`Tests/SiloTests/StoreServiceTests.swift` (`aStoreUnderWayWhenTheSiloStoppedIsResumed`,
`aStoreOfALibraryNoLongerServedIsRefusedWhenResumed`, `aRecordIsKeptThirtyDays`).

### Requirement: A summary says whether its container has children
A `ContainerSummary`, wherever one is served, SHALL carry `hasChildren`: whether the summary's library
holds any container beneath it, listed or not, so that a client drawing a tree knows which containers
open without reading each.

#### Scenario: a season and its episode
- **WHEN** a library holds a season with one episode container beneath it, and its containers are listed
  and the season read
- **THEN** the season's summary carries `"hasChildren":true`, and the episode's, among the season's
  children, `"hasChildren":false`

Pinned by: `Tests/SiloTests/ServerTests.swift` (`aSummarySaysWhetherItHasChildren`),
`Tests/SiloStoreTests/IndexTests.swift` (`aScanIndexesWhatThePlacerWrote`).

### Requirement: A container's children are served in its own order
The `children` of a `Container` in the read answers SHALL be in the order the container's sequences, and
then its extras, first name them, which is the order their folders are numbered in. A child the
container does not name SHALL come after those it does, by display title.

#### Scenario: a season whose episodes are not in title order
- **WHEN** a season whose sequence holds "Reckoning" and then "Aldhani" is read
- **THEN** its children are "Reckoning" and then "Aldhani"

Pinned by: `Tests/SiloTests/ServerTests.swift` (`aSeasonListsItsEpisodesInItsOwnOrder`),
`Tests/SiloStoreTests/IndexTests.swift` (`childrenComeInTheOrderTheirParentNamesThem`).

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

### Requirement: A library's attention is counted and paged
`GET /v1/libraries/{library}/attention` SHALL answer 200 with what the silo knows the library needs:
`counts`, the number of missing containers by reason, of the last walk's findings by `kind` and
severity, of out-of-date presentations and of presentations still to be checked, as the out-of-date
report counts them; and `entries`, the missing containers and the last applied walk's findings, a
page at a time. Each entry SHALL carry its kind — `missing` or the finding's `kind`, a finding made
without one being `invalid` — its container and path when it has them, and `group`, the highest
container above it that is itself an entry of the same kind, though a container between them is not,
or its own container when none is, so that a season missing with its episodes is one group; an entry
about no container SHALL carry no group. Entries SHALL be ordered by kind, missing first and then the
findings' kinds in the order the walk's list declares them, then by group, and within a group from
the top down. A `kind` query parameter SHALL narrow the entries to one kind, `limit` SHALL bound a
page, at most 500 and by default 100, and the answer SHALL carry `next`, a cursor for the following
page, while there is one; a cursor names the last entry of its page, so the next page reads on from
it whatever changed between them, and a cursor the silo did not give SHALL be 400. The counts SHALL
NOT depend on the page or on `kind`. The answer SHALL carry `walkedAt`, when the walk its findings are
from ran. A library the silo does not serve SHALL be 404, and an unavailable one SHALL answer what it
held when it was last available, with `available` false, as the library listing finds it. The route
SHALL require the operator's bearer, as the last walk's does; a missing or wrong bearer SHALL be 401.

#### Scenario: a season missing with its episodes
- **WHEN** a season's folder is moved out of the library with its three episodes, and a walk runs
- **THEN** the counts read one container missing as `gone` and three as `unreached`, and the
  entries are one group, the season, holding the season and its three episodes in order

#### Scenario: paged
- **WHEN** a library's last walk made 250 findings of kind `layoutName`, and the operator asks for
  the attention with a `limit` of 100
- **THEN** the answer counts 250 `layoutName`, carries 100 entries and a `next` cursor, and the
  third page carries 50 and no `next`

#### Scenario: an unavailable library
- **WHEN** a library whose walk missed a film becomes unavailable
- **THEN** its attention answers `available` false, and still counts the film missing, with the
  findings of its last applied walk rather than the walk's refusal

Pinned by: `Tests/SiloTests/AttentionTests.swift` (`aSeasonMissingWithItsEpisodesIsOneGroup`,
`findingsGroupByKindUnderTheHighestContainerWithOne`, `entriesArePagedByACursor`),
`Tests/SiloTests/ServerTests+Attention.swift` (`aLibrarysAttentionIsCountedAndItsContainersAreDigested`).
The season scenario is pinned over the entries the route answers from, not over a walk.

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
`anOutlineReadFromTMDbIsOmitted`, `anOutlineOfTheOperatorsOwnIsNotOmitted`, `aCorrectionChangesTheDigestAndAPlacementDoesNot`),
`Tests/SiloTests/ServerTests+Attention.swift` (`aLibrarysAttentionIsCountedAndItsContainersAreDigested`).

### Requirement: Artwork is served from the silo's own copy of it
The artwork route SHALL serve, in place of the library's file, a copy of it the silo keeps under
`<state>/artwork`, so that a library on drives that have spun down answers without waiting for
them. A copy SHALL be named for what the library's file is, its size, its modification time and
its file number, and SHALL be served only for the file it was made from as that file is when the
request arrives, so that no copy answers for a file changed since, whatever changed it. When there
is no such copy, the route SHALL make one from the library's file and serve it, and SHALL serve the
library's file itself when no copy can be made. A copy SHALL carry the file's modification time, so
its entity tag is the file's. A background pass, at start and every five minutes, SHALL copy every
kind of every indexed container's artwork that has no copy of the file as it is, and SHALL remove
the copies of files changed or gone, of containers the index no longer holds, and of libraries the
silo no longer serves; a library that is unavailable SHALL be passed over with its copies kept.

#### Scenario: a file replaced since its copy was made
- **WHEN** a container's poster has been served, and its `poster.jpg` is then replaced by a
  `poster.png`
- **THEN** getting the poster answers the PNG, from a new copy

#### Scenario: artwork copied before it is asked for
- **WHEN** the silo runs, and a container's folder holds a poster and a thumb
- **THEN** both have copies before any request asks for them

#### Scenario: a file gone
- **WHEN** a container's thumb is removed from its folder
- **THEN** the pass removes its copy, and getting the thumb is 404

#### Scenario: a library unavailable
- **WHEN** a library's folder is missing at a pass
- **THEN** its copies are kept

Pinned by: `Tests/SiloTests/ArtworkMirrorTests.swift` (`aRequestIsServedACopyOfTheFileAsItIsNow`,
`thePassCopiesAheadAndRemovesWhatIsGone`, `aCopyThatCannotBeMadeServesTheLibrarysFile`,
`aCopyIsOfTheFileAsItWasWhenItsStampWasRead`, `aPassRemovesACopyAbandonedPartWay`).

### Requirement: The dry run takes the original language
A `ResolveRequest` MAY carry `originalLanguage`, read and refused as a binding's is, from which the dry run
SHALL derive each audio stream's `original` as applying the ruleset to a binding does.

#### Scenario: a dub resolved without a binding
- **WHEN** a spec with audio tagged `ja` and `en` is posted with `originalLanguage` `ja`, against a ruleset with
  a rule on `audio.original` `false`
- **THEN** the rule decides the second stream and not the first, and posted without the language it decides
  neither

Pinned by: `Tests/SiloTests/ServerTests.swift` (`theOriginalLanguageTellsADubFromAnOriginal`).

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
