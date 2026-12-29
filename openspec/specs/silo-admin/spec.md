<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# SiloAdmin

## Purpose

The operator's console on a Mac. SiloAdmin browses Bonjour and typed addresses, merges what it
finds into a persisted registry keyed by `ServerID`, and shows every silo it knows as exactly
one of four classes — bootstrap, with access, without access, unreachable — deciding access by
asking the silo, never by remembering. For a bootstrap silo it mints the 128-bit passkey, shows
it to the operator exactly once, and installs it with the Keychain write ahead of the confirm,
so the silo can never become configured while the app holds no copy. For a silo it holds no
passkey for, it claims with what the operator types, verifying by probe before it keeps
anything. For a silo that has gone quiet, it offers to forget — never on its own, only when
the operator says so: the passkey off this Mac, the registry empty of it, the row gone. A
passkey is never logged, never written to a file by the app, and never rendered in full again,
and the residue of an interrupted attempt is asked of the silo before anything is decided: a
still-standing stage is finished only by the operator's consent, a dead one quietly replaced.

Rationale: [Silo proposal — Onboarding](../../../Proposals/Onboarding.md) — the console
remembers silos; access is always asked of the silo.

## Requirements

### Requirement: SiloAdmin keeps a registry of the silos it has seen
The `SiloAdmin` app SHALL keep a persisted registry of silos, keyed by `ServerID`, recording for
each the name it last used, the URL it last answered at, when it was last seen, and whether a
passkey is stored for it. Browsing Bonjour SHALL merge into the registry — creating entries for
silos never seen, refreshing `last-seen` and the last-known address for ones it has — and an
address typed by the operator SHALL be resolved through `GET /v1/server` and merged the same way.
The registry SHALL survive an app restart. A silo that is neither in the registry nor reachable
SHALL not appear at all. A silo that stops answering SHALL never be removed by a refresh: it
renders unreachable, credentials and entry intact, and removal is the operator's act alone.

#### Scenario: browsing refreshes, never forgets
- **WHEN** the app launches and browses a network where a previously seen silo is absent and a
  bootstrap silo is present
- **THEN** the absent silo still renders, with its last-seen time, and the bootstrap silo is added
  to the registry

Pinned by: `Tests/SiloAdminKitTests/SiloRegistryTests.swift` (`aRestartKeepsTheRegistry`), `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`browsingRefreshesNeverForgets`, `aTypedAddressResolvesAndMerges`).

### Requirement: Every silo the app shows is exactly one class
SiloAdmin SHALL classify each silo it shows as one of: **bootstrap** — the live advertisement or
`GET /v1/server` says so, and the offered act is to set it up; **with access** — reachable, and
this Mac's passkey passed the probe, and no act is offered; **without access** — reachable, but
no passkey this Mac holds passes the probe, and the offered act is to claim it: never met and
none held are the same situation, but **held-then-refused** is not — a refusal earned while this
Mac held the passkey SHALL be told apart from a silo never entered, wherever the console speaks
of the silo; or **unreachable** — registered, and two consecutive sweeps have found no contact,
and the offered act is to forget it. The probe SHALL be `GET /v1/operator` with the stored
passkey as bearer — 200 is access and everything else is not — and SHALL only be attempted
against a reachable silo this Mac holds a passkey for. A single missed sweep SHALL change
nothing the operator can see — the silo keeps the last classification the console verified, and
only its last-seen time stands still — and the next contact SHALL render that sweep's verdict
at once, whatever it is: hysteresis damps the fall to unreachable, and nothing else.
Last-known-ness is row data, not a fifth class: each probe verdict SHALL be kept in the
registry, so an unreachable silo renders its last-seen time and last-known access rather than
being probed or dropped.

#### Scenario: the probe decides
- **WHEN** the app holds a passkey for a silo and probes it, then probes with a passkey the silo
  refuses
- **THEN** the silo classifies as with-access on the first probe and without-access on the
  second, and the refusal is kept as its last-known access

#### Scenario: one miss disturbs nothing
- **WHEN** a sweep finds no contact with a silo that answered the one before
- **THEN** the silo keeps the classification the console last verified, and only its last-seen
  time stands still

#### Scenario: unreachable is last-known, not unknown
- **WHEN** a silo the app had access to stops answering, and two consecutive sweeps find no
  contact
- **THEN** it renders as unreachable with its last-seen time, and last-known access shows the
  access it had

#### Scenario: contact heals at once
- **WHEN** a silo that missed one sweep answers the next
- **THEN** that sweep's true classification renders, the row never having shown unreachable

#### Scenario: held-then-refused is named
- **WHEN** a sweep's probe refuses a passkey this Mac holds
- **THEN** the silo classifies without access, and wherever the console speaks of it the refusal
  is named, not rendered as plain no-access

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`everyShownSiloIsExactlyOneClass`, `theProbeDecides`, `unreachableIsLastKnownNotUnknown`, `oneMissDisturbsNothing`, `contactHealsAtOnce`, `launchedIntoSilenceReadsTheRegistrysVerdicts`).

### Requirement: The console keeps itself current
SiloAdmin SHALL refresh on its own — when its window appears, on a steady interval, and
whenever the app returns to the fore — and SHALL offer no manual refresh control: freshness is
the app's job, not the operator's. One sweep SHALL NOT overlap another: a refresh asked for
while one is in flight SHALL join it rather than starting anew, so the silos are asked once no
matter how many voices asked. The interval governs how fast truth arrives; classification
alone decides what truth is shown.

#### Scenario: two calls, one sweep
- **WHEN** a refresh is asked for while one is still in flight
- **THEN** the second call joins the first's sweep, and the silos are asked once

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`twoCallsOneSweep`).

### Requirement: A silo the operator cannot use is announced, and why
When the selected silo is unreachable, its detail SHALL render dimmed and non-interactive under
a banner saying the silo is currently unreachable, and SHALL restore itself — dim and banner
both — when the silo answers again; the sidebar and each row's acts SHALL stay live throughout,
forgetting an unreachable silo being precisely the act that moment calls for. When the probe
refuses a passkey this Mac holds, the console SHALL name the refusal — the stored passkey is no
longer accepted — rather than rendering plain no-access, on the row and, for the selected silo,
in a banner of its own, with the claim act still on offer.

#### Scenario: the selected silo goes quiet
- **WHEN** the silo the operator is looking at flips to unreachable
- **THEN** its detail dims behind a "currently unreachable" banner, and the row's acts — forget
  included — stay live

#### Scenario: a held passkey stops fitting
- **WHEN** the probe refuses the stored passkey of the selected silo
- **THEN** the console says the stored passkey is no longer accepted, with claim still on offer

Pinned by: nothing yet (the banners are shell rendering, and the shell has no test target).

### Requirement: Forgetting purges the silo and its passkey
For an unreachable silo, SiloAdmin SHALL offer to forget it. Forgetting SHALL delete any passkey
this Mac holds for the silo's `ServerID`, SHALL remove the silo's entry from the registry, and
SHALL drop its row from the rendered list, and SHALL delete every draft this Mac keeps for it. If the silo answers again afterwards, it SHALL
arrive as never met — a fresh registry entry, no stored passkey, no last-known access.

#### Scenario: forget purges the registry and the passkey
- **WHEN** the operator forgets an unreachable silo
- **THEN** the Keychain holds no passkey for it, the registry holds no entry for it, and its row
  leaves the rendered list

#### Scenario: a rediscovery restarts history
- **WHEN** a forgotten silo answers a browse again
- **THEN** it merges into the registry as a fresh contact with no passkey and no last-known
  access, and classifies without-access

#### Scenario: forgetting takes the drafts
- **WHEN** the operator forgets an unreachable silo for which this Mac keeps two drafts
- **THEN** both drafts are deleted, and a rediscovery of the silo lists none

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`forgetPurgesTheRegistryAndThePasskey`, `aRediscoveryRestartsHistory`).

### Requirement: The setup flow mints the passkey, shows it once, and installs it
For a bootstrap silo, SiloAdmin SHALL generate a random 128-bit passkey, render it for a human
to transcribe, and display it exactly once with an offer to copy it. On the operator's
confirmation it SHALL play the setup pair in order — `POST /v1/setup` with the passkey and an
optional name, the passkey into its Keychain keyed by the silo's `ServerID`, then
`POST /v1/setup/confirm` with the passkey as bearer — and the Keychain write SHALL precede the
confirm, so the silo cannot become configured while the app holds no copy. On a confirmed setup
it SHALL record the silo in its registry and classify it with-access. If the Keychain
already holds a passkey for a bootstrap silo's ServerID — the residue of an attempt whose
confirm never landed — the flow SHALL ask the silo what the residue amounts to before
deciding anything: a `pending` answer means the earlier stage still stands, and the sheet
SHALL offer to finish it, showing when the window shuts and asking the operator's consent —
finalising the passkey the earlier attempt showed, which is not shown again — and SHALL NOT
confirm on its own; the sheet consented to in this shape SHALL send the confirm alone,
re-staging nothing. A refused residue is dead, and the sheet SHALL mint and show a fresh
passkey, the new attempt's write-ahead overwriting the residue. The passkey SHALL NOT be
logged, written to files by the app, or displayed in full ever again. A `410` reply SHALL end
the flow, discard the passkey minted for that attempt, and leave the silo classified by its
probe result — any passkey the Keychain already holds for the ServerID stays, and the probe
resolves the truth honestly. A `409` reply SHALL tell the operator that a setup is staged
elsewhere and when its window runs out, and SHALL store nothing.

#### Scenario: setup from the chair
- **WHEN** the operator confirms the setup sheet for a bootstrap silo
- **THEN** the stage succeeds, the passkey is in the Keychain under the silo's ServerID before
  the confirm is sent, the confirm answers 201, and the silo shows as with-access

#### Scenario: a live stage is finished by consent
- **WHEN** the Keychain holds the residue of an attempt whose stage still stands, and the
  operator opens the setup sheet
- **THEN** the sheet offers to finish the staged setup, showing when its window shuts and
  that confirming finalises the passkey the earlier attempt showed — which is not shown
  again — and the operator's consent sends the confirm alone, staging nothing anew

#### Scenario: a dead residue is replaced
- **WHEN** the Keychain holds a residue the silo refuses — its stage expired or was never
  this console's — and the operator opens the setup sheet
- **THEN** the sheet mints and shows a fresh passkey, and the new attempt's Keychain
  write-ahead overwrites the residue

#### Scenario: someone else got there first
- **WHEN** the stage call is refused with 410
- **THEN** the passkey minted for that attempt is discarded, any passkey the Keychain already
  holds for the ServerID stays, and the silo is classified by what its probe says

#### Scenario: setup staged elsewhere
- **WHEN** the stage call is refused with 409
- **THEN** nothing is stored, and the operator is shown that a setup is already staged and when
  its window runs out

Pinned by: `Tests/SiloAdminKitTests/PasskeyTests.swift` (`theMintIs128BitsOfLettersAndDigits`, `theGroupingFollowsTheAlphabet`), `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`setupFromTheChair`, `aLiveStageIsFinishedByConsent`, `aDeadResidueIsReplaced`, `someoneElseGotThereFirst`, `setupStagedElsewhere`).

### Requirement: Claiming is entering the passkey, and the probe is the verdict
For a silo classified without-access, SiloAdmin SHALL offer to claim it with a passkey the
operator supplies. The supplied passkey SHALL be verified by the probe before it is
stored; a passing probe SHALL store the passkey in the Keychain, merge the silo into the
registry, and classify it with-access, and a refused probe SHALL store nothing.

#### Scenario: wrong passkey, nothing kept
- **WHEN** the operator claims a silo with a passkey the silo refuses
- **THEN** the Keychain and the registry hold no passkey for that ServerID and the silo stays
  without-access

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`wrongPasskeyNothingKept`, `aClaimVerifiesBeforeItStores`).

### Requirement: The console shows a silo's settings, and changes what routes may change
For a silo classified with access, SiloAdmin SHALL show the settings `GET /v1/settings` reports. The
name, the embedded node and advertising SHALL be editable through `PATCH /v1/settings`; and the
`silo.json` settings and the state directory SHALL be shown read-only, as facts of the silo's
machine. The libraries SHALL be shown apart from the settings, in a section of their own beside the
settings, the rulesets and the out-of-date presentations, as the libraries requirement below sets
out. A refusal from the silo SHALL be shown in words, naming the reason the silo gave.

#### Scenario: the machine's facts are read-only
- **WHEN** the operator opens a silo's settings
- **THEN** its host, port and state directory are shown and cannot be edited, and its name,
  embedded node and advertising can

#### Scenario: an edit applies without a restart
- **WHEN** the operator turns the embedded node on from the console
- **THEN** the patch is sent, and the settings shown are the ones the silo answered with

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`settingsAreAskedWithTheHeldPasskey`,
`aSettingsChangeSendsOnlyWhatChangedAndARenameIsRendered`), which pins the engine; the pane itself
is pinned by nothing yet.

### Requirement: The console shows a silo's rulesets, their branches and versions, and the silo's reading of each
For a silo classified with access, SiloAdmin SHALL show each ruleset the silo holds, and for a ruleset
its branches — each with its base, its head, the standard version it is up to date with, and whether it
has been promoted — and its versions on each, with the number of placed presentations each made. For a
version it SHALL show the document as the silo stored it, comments and all, and beside it the silo's
reading: the rules grouped by scope in document order within each, each by the
name a recipe calls it by with its conditions and action, and the outputs. A scope whose last rule has
conditions SHALL be marked as having no catch-all. A version's reading SHALL be the silo's. The section SHALL keep itself current as the rest of the
console does.

#### Scenario: a ruleset opened
- **WHEN** the operator opens a ruleset whose standard's head is version 3
- **THEN** version 3's document is shown as stored, beside the silo's reading of it, and the branches
  and their versions can be chosen

#### Scenario: a scope that can stop an application
- **WHEN** a version's audio rules all have conditions
- **THEN** the audio scope is marked as having no catch-all

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aRulesetOpensAtItsStandardsHeadBesideTheSilosReading`), `Tests/SiloAdminTests/ConsoleModelTests.swift`
(`theRulesetsSectionKeepsItselfCurrent`), `Tests/SiloTests/ServerTests.swift`
(`theConsolesTypesReadTheSilosAnswers`).

### Requirement: The console's Pending Actions section lists what each library needs, with what settles it
SiloAdmin's Pending Actions section, which takes the place of Out of Date, SHALL list, for each
library of a silo classified with access, what the library needs in three sections, each entry with the action that settles it, and SHALL count every
section's entries beside the library and the section's own name.

- **Rules:** the library's out-of-date presentations as the silo's report gives them — each with its
  container and item, the stack that made it and the stack it was checked against, the streams that
  would change from what to what, and whether every source of its binding has a copy — grouped by
  the container at the top of the library they are under, and how many of the library's presentations
  are still to be checked. Each group SHALL open its container. The section SHALL make nothing again.
- **smddb:** the containers the library holds whose ids the console's clone of smddb does not hold,
  grouped under the highest of them above each and offered to be proposed, as proposing that one
  proposes those beneath it; and those whose digests differ from smddb's record, each offered to be
  compared, which opens smddb's record as an edit draft of the library's container in the Libraries
  section, the difference shown, as the container's own *Take smddb's Record* does; the operator then
  stores it, or proposes the library's to smddb instead. A field smddb never takes SHALL be no difference. With no clone named, the section SHALL say so, as the
  smddb actions do.
- **Disk:** the library's attention as the silo answers it — its missing containers, each offered to
  be forgotten or opened in the tree, and its last walk's findings by kind, each with its kind's
  action: laying the library out again for `layoutName`, reading the content again for
  `attributionExpired`, and opening the container to be fixed by hand for any other kind. A group
  SHALL be one entry, its action taken for the whole group, as forgetting a missing season forgets
  the episodes missing beneath it.

The section SHALL read, when it opens and at the console's cadence while it is open, each library's
out-of-date report, its digests and its attention's counts with the first page of its entries, and
SHALL read the rest of the entries a page at a time as the operator scrolls to them; a group read
across two pages SHALL be one entry. The section's own name SHALL count what every library needs.
A section one act can settle entries of SHALL offer *Update All…* beside its name while it lists such an
entry, disabled while the library is unavailable:

- **smddb**, while a container differs from smddb's record, SHALL take smddb's record for every one that
  differs. The console SHALL first name them, and say that changes not yet proposed are lost, and
  SHALL store nothing until the operator confirms. It SHALL then store
  them one after another, each based on the sidecar as the silo has it then and compared again first. A
  container the silo refuses, one missing, one whose sidecar changed meanwhile and one with a draft
  kept on this Mac SHALL stay the library's, with the reason said beside it, and the rest SHALL go on. A
  failure to reach the silo SHALL stop it, and the operator MAY stop it, the container under way
  finished and no other begun. A container whose outline attributed to
  `operator`, or an alternative's, is all that differs, and one with such an outline of an alternative
  that smddb's record does not have, SHALL likewise stay the library's, with the reason said. The
  containers smddb lacks SHALL NOT be proposed by it.
- **Disk**, while the last walk's findings hold a `layoutName`, SHALL open laying the library out again,
  as that entry's own action does. It SHALL forget nothing.
- **Rules** SHALL offer none, since the section makes nothing again.

Each library's sections SHALL be open or closed as the operator last left them, kept on this Mac
between launches. Forgetting a container SHALL be confirmed by the operator, naming the containers it
forgets.

#### Scenario: a check under way
- **WHEN** the silo's background check has twelve presentations still to check in a library
- **THEN** the library's rules section shows the out-of-date presentations found so far, and says
  twelve are still to be checked

#### Scenario: a season missing with its episodes
- **WHEN** a library's season is missing as `gone` with its three episodes missing beneath it
- **THEN** the library's disk section shows one entry, the season, holding its three episodes, and
  forgetting it asks the operator to confirm forgetting all four

#### Scenario: a container smddb lacks
- **WHEN** a library holds a container made in the console with a provisional id, which the clone
  does not hold
- **THEN** the library's smddb section lists it, offered to be proposed

#### Scenario: every differing container taken
- **WHEN** four of a library's containers differ from smddb's record, the silo refuses the first, and the
  second has a draft kept on this Mac, and the operator confirms *Update All…* in the smddb section
- **THEN** the last two are taken, and the first two stay the library's, each with its reason

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`eachLibrarysOutOfDateIsReadWithWhatIsStillToCheck`,
`eachLibrarysPendingActionsAreReadAndComparedWithSmddbByDigest`,
`smddbsRecordIsTakenForEachContainerThatDiffersAndARefusalIsAnOutcome`),
`Tests/SiloAdminTests/ConsoleModelTests.swift` (`pendingActionsAreCountedPagedAndAMissingGroupForgottenWhole`,
`aPendingSectionLeftOpenIsOpenAtTheNextLaunch`,
`smddbsRecordsAreTakenOneAfterAnotherPastARefusalAndAKeptDraft`),
`Tests/SiloTests/CheckTests.swift` (`aDraftsImpactIsWhatTheCheckFindsOnceItIsInForce`). The pane
itself, and the actions that hand over to the Libraries section, are pinned by nothing yet, as the
rest of the shell is.

### Requirement: A draft is edited as text and checked by the silo as it is typed
SiloAdmin SHALL edit a ruleset as its document's text, starting a draft from a version on screen — its
base — from a copy of any version, or from the starter: a condition-less copy
rule for each scope and the default output. A copy's `name` attribute SHALL be changed to the new
name as an edit shown in the text. As the operator types, and a moment after they stop, the console
SHALL check the draft with the silo and show the silo's reading in place of the base's, or the silo's
refusal in its words. A draft SHALL be the console's: kept on this Mac, for the silo by its
`ServerID`, as its text, its base and the standard version it declares it takes in, and saved there a
moment after the operator stops editing, so that it outlives its section, the section's refresh and the
app. Any number of drafts MAY be kept. SiloAdmin SHALL list each under the branch of its base, or under
its name for a ruleset the silo holds no version of, and SHALL mark a draft whose base is no longer its
branch's head as behind. A draft SHALL end only when it is stored or discarded, or its silo forgotten.
The silo SHALL hold no draft.

#### Scenario: a mistyped fact is refused before the store
- **WHEN** the operator types `<when fact="subtitle.forcd" is="true"/>` into a draft
- **THEN** the reading gives way to the silo's refusal, and nothing has been stored

#### Scenario: a draft left overnight
- **WHEN** the operator edits a draft based on the standard's version 3, quits the app, and opens it
  again
- **THEN** the draft is listed under the standard, with the edit

#### Scenario: a draft that is behind
- **WHEN** a draft is based on version 3 of the standard, and version 4 is stored on the standard from
  another Mac
- **THEN** the draft is listed as behind, before the operator tries to store it

Pinned by: `Tests/SiloAdminKitTests/DraftTests.swift` (`aChangeIsBasedOnTheVersionItWasMadeFrom`,
`aCopyIsRenamedAsAnEditInTheText`, `theStarterDecidesEveryStreamWithTheDefaults`),
`Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`aMistypedFactIsRefusedBeforeTheStore`),
`Tests/SiloAdminTests/ConsoleModelTests.swift` (`aDraftIsCheckedAsItIsTypedAndOutlivesItsSection`,
`aDraftIsKeptOnThisMacListedUnderItsBranchAndMarkedBehind`), `Tests/SiloAdminKitTests/DraftTests.swift`
(`draftsOutliveTheStoreThatKeptThem`, `aDraftIsBehindOnceItsBranchHasMoved`).

### Requirement: Nothing is stored before the draft's difference and impact are shown
Before a draft can be stored, SiloAdmin SHALL show its text's difference from its base and its impact
as the silo reports it — every placed presentation the draft would make differently, and how — and
SHALL make none of them again.

#### Scenario: a bitrate lowered
- **WHEN** a draft lowers the commentary bitrate of a ruleset whose version made 41 placed
  presentations, 12 of them with a commentary
- **THEN** before the store the console shows the one line that changed and the 12, each with its
  commentary's encode before and after

Pinned by: `Tests/SiloAdminTests/ConsoleModelTests.swift`
(`aReviewShowsTheChangeAndImpactAndALandedVersionKeepsTheDraft`), `Tests/SiloAdminKitTests/DraftTests.swift`
(`aChangeIsBasedOnTheVersionItWasMadeFrom`).

### Requirement: A store names its base, and a refusal keeps the draft
SiloAdmin SHALL store a draft to its base's branch, to another branch, or to a new branch started from
its base when the base is on the standard, and SHALL send `basedOn`, the head of the branch it is
stored to. A 201 SHALL show the new version and end the draft. A 409 SHALL keep the draft and show the
version that landed and how it differs from the base, and SHALL offer to re-base the draft on it or
discard it; the console SHALL NOT merge. Going back to an earlier version SHALL be a store of its
document as a draft based on the head.

#### Scenario: someone stored first
- **WHEN** the operator stores a draft based on version 3 and version 4 has landed from another Mac
- **THEN** the draft is kept, version 4 and its difference from 3 are shown, and the operator may
  re-base the draft on 4 or discard it

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aStoreNamesItsBaseAndAVersionThatLandedFirstKeepsTheDraft`, `aDraftIsStoredOnANewBranchStartedFromItsBase`),
`Tests/SiloAdminKitTests/DraftTests.swift` (`goingBackIsAnEarlierDocumentBasedOnTheHead`),
`Tests/SiloAdminTests/ConsoleModelTests.swift` (`aReviewShowsTheChangeAndImpactAndALandedVersionKeepsTheDraft`).

### Requirement: A branch is promoted from the console with its impact beside it
SiloAdmin SHALL offer to promote an open branch, showing beside it what promoting would put out of date
as the silo's branch impact gives it. A refusal SHALL be shown with the standard versions the branch
has not taken in and how they differ from its base, and the console SHALL let the operator store a
draft on the branch declaring, with `upToDateWith`, the standard's head it takes in.

#### Scenario: a promotion over the standard's work
- **WHEN** the operator promotes a branch the standard has gained version 9 since
- **THEN** the refusal names version 9 and shows how it differs from the branch's base, and promotion
  is offered again once a draft taking it in is stored on the branch

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aRefusedPromotionNamesWhatTheBranchHasNotTakenIn`), `Tests/SiloAdminTests/ConsoleModelTests.swift`
(`aRefusedPromotionLeadsToADraftTakingTheStandardIn`).

### Requirement: A draft is shown parsed or as its text
SiloAdmin SHALL show a draft in two views of the one text, toggled: the text, editable, and the draft
parsed — the rules by scope in the order that decides, each with its name, conditions and action, and
the outputs. The console SHALL parse the draft itself, with the reader the silo runs. When the text
cannot be read, the parsed view SHALL show the reader's refusal, with the line and column for XML that
is not well formed.

#### Scenario: text that is not well formed
- **WHEN** the operator deletes the `>` that closes a rule's opening tag
- **THEN** the parsed view gives way to the reader's refusal, naming the line and column where reading
  stopped, and nothing has been stored

Pinned by: `Tests/SiloAdminKitTests/DraftTests.swift` (`aDraftIsReadByTheConsoleWithTheSilosReader`).

### Requirement: A draft is edited in a form built from the rule language
SiloAdmin SHALL edit a draft in a form: rules added, edited, deleted, and dragged by a handle to
reorder within their scope; outputs added, edited and deleted. Each rule SHALL read as its clauses:
IF its first condition and AND each other, then THEN its action, an encode followed by WHERE its first
setting and AND each other. A rule after the first of its scope SHALL read OTHERWISE IF in place of IF,
and a rule with no condition SHALL read ALWAYS its action when it is its scope's first rule and
OTHERWISE its action after another. A rule's facts SHALL be named without its scope's prefix, and its
id shown only when it has one. A condition's fact SHALL be chosen from the rule language's facts,
offering only the tests the fact takes, named in words, and, where the fact's values are a closed set,
only those values, or, for `kind`, the types SmdKit names, `episode` and `movie` first and then the
extra types, offered beside a field that takes any; a `one of` SHALL take each value in a field of its own. An action SHALL be copy,
drop, or an encode with its settings as fields, its codec offered by the name a condition on the codec
uses, written as the encoder `ffmpeg` lists for it, and a new encode starting with a codec of the
rule's scope. An encode SHALL offer only the settings its codec takes — a video encode its preset,
CRF, bitrate and pixel format, and, when its encoder can take them and it has a bitrate and no CRF, two
passes; an audio encode its channels and, unless its codec is lossless, its
bitrate; and a subtitle encode none — and SHALL write no other, so that a change of codec, bitrate or CRF
that rules two passes out removes them. Every change SHALL be made by splicing the draft's text, so the text view shows exactly
what changed. While the text cannot be read, the form SHALL show the reader's refusal and make no
change.

#### Scenario: a rule moved in the form
- **WHEN** the operator drags the commentary rule above the lossless rule
- **THEN** the text shows the rule moved with its comment, and no other difference

#### Scenario: a fact's tests
- **WHEN** the operator adds a condition on `audio.channels`
- **THEN** the form offers the seven tests, and for `audio.role` only `is`, `ne` and `in`, with its
  roles as the values

#### Scenario: a rule read in the form
- **WHEN** a video rule encodes with `libx265` and `crf` 20 when `video.interlaced` is `true`, and the
  scope's next rule drops when `video.width` is below 720
- **THEN** the first reads IF `interlaced is true` THEN `encode` WHERE `codec is hevc` AND `crf is 20`,
  and the second OTHERWISE IF `width < 720` THEN `drop`

#### Scenario: a rule with no condition
- **WHEN** a subtitle rule copies with no condition
- **THEN** it reads ALWAYS `copy` as its scope's first rule, and OTHERWISE `copy` after another

#### Scenario: an item's kind
- **WHEN** the operator adds a condition on `kind`
- **THEN** the form offers `episode`, `movie`, and then the extra types from `featurette` to
  `themeVideo`, and takes a type it does not offer

#### Scenario: tests named in words
- **WHEN** the operator chooses a condition's test
- **THEN** `ne` is offered as `is not`, `in` as `one of`, and `lt`, `le`, `gt` and `ge` as `<`, `≤`,
  `>` and `≥`

#### Scenario: an encode's codec
- **WHEN** the operator makes a new video rule an encode and chooses the codec `hevc`
- **THEN** its codec starts as `h264`, and the document's encode names the encoder `libx265`

#### Scenario: an encode's settings
- **WHEN** the operator makes an audio rule an encode with `aac`, then changes its codec to `flac`
- **THEN** the form offers its bitrate and channels, then only its channels, and the document's
  encode carries no bitrate

#### Scenario: two passes ruled out
- **WHEN** a video encode with `libx265`, a bitrate and two passes has its bitrate cleared in the form
- **THEN** the document's encode carries no `passes`, and the form does not offer it

Pinned by: `Tests/SiloKitTests/RulesetTextTests.swift` (`aMoveLeavesEverythingElseAsItWas`, for the
splice a drag makes, and `aFactOffersTheTestsAndValuesItTakes`, for what a condition offers), and
`Tests/SiloAdminKitTests/RuleSentencesTests.swift` (`aRuleReadsAsIfAndThenWhere`,
`aLaterRuleIsReachedOnlyOtherwise`, `testsAreNamedInWordsAndFactsWithoutTheirScope`,
`anEncodeIsOfferedByCodecAndWritesItsEncoder`, `anEncodeTakesTheSettingsItsCodecHas` and
`aKindIsOfferedFromTheTypesSmdKitNames`); the form itself is shell rendering, and the shell has
no test target.
`Tests/SiloAdminKitTests/RuleSentencesTests.swift` (`twoPassesAreOfferedWhereTheReaderTakesThem`), for
when the form offers two passes; the form itself is pinned by nothing.

### Requirement: A branch's version is tried on chosen bindings, and each trial compared with what is placed
From a version on a branch, SiloAdmin SHALL let the operator choose bindings to try it on, offering
first the bindings of the presentations its impact on the standard lists, and any other by its id, and
SHALL apply the branch at that version to each and make a trial job of each recipe the application
makes, telling a binding the version cannot be applied to in the silo's words. It SHALL show each trial
job's progress, and for a tried trial, beside the presentation its binding placed for the same output
when the branch's impact lists it, each stream's decision in the placed recipe and in the trial's, and
both files to play. It SHALL place nothing.

#### Scenario: three trials of a lowered bitrate
- **WHEN** the operator tries a branch's version that lowers the commentary bitrate on three bindings
  its impact lists, and the trials are encoded
- **THEN** each trial shows its commentary at the new bitrate beside the placed presentation's at the
  old, and nothing has been placed

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aBranchsVersionIsTriedOnChosenBindingsAndComparedWithWhatIsPlaced`); the sheet and the panel are
shell rendering, and the shell has no test target.

### Requirement: The console shows a silo's libraries, and adds and removes them within the roots
For a silo classified with access, SiloAdmin SHALL show each library with its path, whether it is
available, when it was last walked, and the findings of that walk, and with the ruleset that is its
standard, which the operator MAY name or clear through `PUT /v1/libraries/{library}/ruleset`. The
section SHALL read the libraries and their walks again at the console's cadence while it is open.
It SHALL add a library through `POST /v1/libraries`, offering the silo's library roots as the places
to choose within, and when the roots are empty SHALL say that the silo has none rather than offer a
path the silo will refuse. While the operator names a folder, it SHALL ask
`POST /v1/libraries/check` and show the path, in a sentence saying whether a library will be created
there, with the part that exists told apart from the part that does not: the missing folders as
refused while nothing asks for them to be made, and as to be made once the operator asks and the
silo would make them, saying how many; a path whose folders all exist SHALL be said to exist. Any
other refusal of the path SHALL be given in that sentence in the silo's words, and a refusal of the
name, which leaves the path good, SHALL be shown apart from it in the silo's words. When folders are missing it SHALL offer
to make them, and SHALL send `create` only when the operator has asked for them to be made. It SHALL
remove a library through `DELETE /v1/libraries/{library}`, and a refusal SHALL be shown in words.
The console SHALL offer no way to start a walk.

#### Scenario: an unavailable library is shown as such
- **WHEN** the operator opens the libraries of a silo whose `films` folder is missing
- **THEN** `films` is shown unavailable, with when it was last walked

#### Scenario: a library's standard named
- **WHEN** the operator names `household` as a library's standard from the console
- **THEN** the route is sent, and the library shows the standard the silo answered with

#### Scenario: empty roots, no picker
- **WHEN** the operator goes to add a library to a silo whose library roots are an empty list
- **THEN** the console says the silo has no library roots, rather than offering a path

#### Scenario: missing folders shown, and made when asked
- **WHEN** the operator names a folder within a root, two of whose folders do not exist
- **THEN** the console shows the path with both apart from the part that exists, says a library
  cannot be created there because the two folders do not exist, and once the operator asks for them
  to be made says a library will be created there and the two folders made; the addition sends
  `create` only then

#### Scenario: a name already taken leaves the path good
- **WHEN** the operator names a folder that exists, for a library whose name the silo already has
- **THEN** the console says a library will be created at the path, which exists, and shows apart from
  it the silo's refusal of the name

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`librariesAreAddedAndRemovedFromTheConsole`,
`aLibrarysStandardIsNamedFromTheConsole`, `aLibrarysPathIsCheckedAndItsFoldersMadeFromTheConsole`),
`Tests/SiloAdminTests/ConsoleModelTests.swift` (`anUnavailableLibraryIsShownWithItsLastWalk`,
`theLibrariesSectionKeepsItselfCurrent`, `aLibrarysStandardShowsWhatTheSiloAnswered`,
`withTheRootsEmptiedTheConsoleSaysSoAndShowsTheRefusal`), `Tests/SiloTests/ServerTests.swift`
(`theConsolesTypesReadTheSilosAnswers`), which pin the engine, the model the pane is drawn from and
the console's types against the silo's answers; the pane itself is pinned by nothing yet.

### Requirement: The console shows each library's containers, and a container as its library's sidecar says it
For a silo classified with access, SiloAdmin SHALL show each library's containers as a tree
beneath the library, in the section that shows the libraries, from the containers at the top of
the library down through the children each sidecar names, listed and unlisted alike, read from
the library's own container routes. A container SHALL be
shown as the library's sidecar says it: its own fields, its alternatives and features, its
sequences and extras with each item's presentations in that library — by display name, profile,
alternative and file — and the items that have none, its children, its artwork, and the
findings the library's last walk reported on its sidecar. A missing container SHALL be shown where
it was last read, labelled *Missing*, with its reason and since when, from the `missing` the silo
answers; it SHALL offer to be forgotten, and SHALL NOT be edited. The console SHALL add no reading of
its own. The section SHALL read each library's containers again at the console's cadence while
it is open, as it reads the libraries and their walks.

#### Scenario: a season with gaps
- **WHEN** the operator opens a season of which the library holds presentations of four
  episodes out of six
- **THEN** the season shows six episodes, four with their presentations and two with none

#### Scenario: a container the walk found wrong
- **WHEN** the library's last walk reported an error on a container's sidecar
- **THEN** the container shows the error in the walk's words

#### Scenario: a missing season
- **WHEN** a library's season is missing as `gone`
- **THEN** the season is shown beneath its series labelled *Missing*, with since when, and its form
  cannot be edited

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aLibrarysContainersAreBrowsedAndEditedFromTheConsole`, `aMissingContainerReadsAsMissingAndIsForgotten`),
`Tests/SiloAdminTests/ConsoleModelTests.swift` (`theLibrariesSectionKeepsItselfCurrent`),
`Tests/SiloTests/ServerTests.swift` (`theConsolesTypesReadTheSilosAnswers`). The browser itself and
its tree are pinned by nothing yet, as the rest of the shell is, and so is the *Missing* label.

### Requirement: A container's own fields are edited in a form, as a draft kept on this Mac
SiloAdmin SHALL edit a container's own fields in a form: its title, year, type, type label, outline,
whether it is listed, and its external references; and its alternatives, features, sequences, items
and extras, each added, edited, removed and reordered. An outline attributed to a provider SHALL be
shown with its attribution: editing the text SHALL keep the attribution, removing the outline SHALL
remove it. An outline written or changed in a draft while it is attributed to no provider SHALL be
attributed to the provider `operator`, with the value `operator` and the day it was written as its
`read`. The operator MAY say that an outline attributed to another provider, or to none, is their own
words, which SHALL attribute it to `operator`, and MAY say that one attributed to `operator` is not,
which SHALL remove its attribution alone; the console SHALL confirm either with them first. An outline
with no attribution that the operator has neither changed nor claimed, or has put back as it was, SHALL
be given none. Text that does not read as a container SHALL change no attribution until it reads again. An
alternative's outline SHALL be treated as the container's is, and SHALL keep its attribution when the
alternative is given another id. A new container's form in a walk SHALL do the same. A draft SHALL keep its attributions of the container's own fields, and its store SHALL
carry them. An edit SHALL be a draft, kept on this Mac for the silo by its `ServerID`, the library
and the container, with the digest of the sidecar it was based on, saved a moment after the operator
stops editing so that it outlives the section, its refresh and the app. A draft whose library's
sidecar has changed since SHALL be marked behind. As the operator types, and a moment after they
stop, the console SHALL ask the silo for a dry run of the draft and show its findings. Before a
draft is stored, the console SHALL show its document's difference from the sidecar it was based on,
and the findings. While a store is under way the console SHALL say so, and SHALL NOT send another.
A store SHALL name its base; a 409 SHALL keep the draft, show the sidecar that
landed and how it differs from the base, and offer to re-base the draft on it or discard it, and the
console SHALL NOT merge; a 422 SHALL keep the draft and show the findings that refused it. A draft
SHALL end only when it is stored or discarded, or its silo forgotten.

#### Scenario: an edit left overnight
- **WHEN** the operator corrects a container's year, quits the app before storing, and opens
  it again
- **THEN** the draft is there for the container, with the correction

#### Scenario: someone edited first
- **WHEN** the operator stores a draft and the container's sidecar was changed from another Mac
  after the draft was based on it
- **THEN** the draft is kept, the sidecar that landed and its difference from the base are
  shown, and the operator may re-base the draft or discard it

#### Scenario: an edit the silo refuses
- **WHEN** the operator removes an alternative two of the library's presentations are of
- **THEN** the dry run's findings name both presentations before anything is stored

#### Scenario: an attributed outline reworded
- **WHEN** the operator rewords an outline the library's sidecar attributes to TMDb, and stores the
  draft
- **THEN** the sidecar holds the reworded outline, still attributed to TMDb

#### Scenario: an attribution removed alone
- **WHEN** the operator says that an outline attributed to `operator` is not their own words, confirms
  it, and stores the draft
- **THEN** the sidecar holds the outline as it was, with no attribution

#### Scenario: an outline written by the operator
- **WHEN** the operator writes an outline for a film that has none, and stores the draft
- **THEN** the sidecar holds the outline, attributed to `operator` and read today

#### Scenario: an outline claimed by the operator
- **WHEN** the operator says that an outline attributed to TMDb is their own words, confirms it, and
  stores the draft
- **THEN** the sidecar holds the outline as it was, attributed to `operator`

Pinned by: `Tests/SiloAdminKitTests/OutlineAuthorshipTests.swift` (`anOutlineTheOperatorWritesIsTheirs`,
`anEditIsReadOnceItsTextReadsAgainstWhatLastDid`, `anOutlineIsClaimedAndGivenUp`,
`anAlternativeGivenAnotherIdKeepsItsOutlinesAttribution`, `anOutlineWrittenInAWalksNewContainerIsTheirs`),
`Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aLibrarysContainersAreBrowsedAndEditedFromTheConsole`,
`anAttributedOutlineIsKeptThroughAnEdit`), `Tests/SiloAdminTests/ConsoleModelTests.swift`
(`aStoredNameIsShownInTheTreeAtOnce`). The form, the saving a moment after the
operator stops, the dry run as they type and the review are pinned by nothing yet, as the rest of
the shell is.

### Requirement: A container's artwork is shown, put and removed from the console
SiloAdmin SHALL show, for a container, each artwork kind its folder holds, and SHALL let the
operator put an image as a kind — dropped onto it, or chosen — and remove a kind, through the
library's artwork routes. For a container whose TMDb record the console finds, as its differences
from TMDb find it, SiloAdmin SHALL let the operator browse TMDb's images for the record — its posters
for `poster`, its backdrops for `fanart` and its logos for `logo` — and put one, with its
attribution to `tmdb` and the record's id. A kind whose image is attributed SHALL be shown with its
attribution, and an image dropped or chosen from this Mac SHALL be put with none, removing any the
kind had. A refusal SHALL be shown in words. Every image of artwork the console shows, a
container's own and those TMDb offers, in a walk or not, SHALL be shown whole in Quick Look when it
is double-clicked, or when Space is pressed with the pointer over it and no text being edited, and
Space SHALL close it again.

#### Scenario: a poster seen whole
- **WHEN** the operator presses Space with the pointer over one of TMDb's posters offered for a
  container
- **THEN** the poster is shown whole in Quick Look, and Space closes it

#### Scenario: a poster dropped
- **WHEN** the operator drops a JPEG onto a container's poster
- **THEN** the image is put, and the container shows the poster the silo serves

#### Scenario: a poster taken from TMDb
- **WHEN** the operator puts one of TMDb's posters for a film the library holds by its TMDb
  reference
- **THEN** the container shows the poster the silo serves, credited to TMDb

#### Scenario: a TMDb poster replaced with the operator's own
- **WHEN** the operator drops a JPEG onto a poster credited to TMDb
- **THEN** the container shows the new poster, credited to no one

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aLibrarysContainersAreBrowsedAndEditedFromTheConsole`,
`artworkIsTakenFromTMDbWithItsAttribution`), and `Tests/SiloAdminTests/ArtworkPreviewTests.swift`
(`anImageIsNamedForWhatItsBytesAre`). Dropping and choosing an image, and seeing one whole, are
pinned by nothing yet, as the rest of the shell is.

### Requirement: The console shows the moves an edit makes, and lays a library out again
Before a container draft is stored, SiloAdmin's review SHALL list the folders the silo's dry run
says the store would move, `from` and `to`. A library's detail SHALL offer to lay the library out
again: the console SHALL ask the silo for the layout's dry run, show its moves and findings, and
apply them when the operator confirms, showing any rename that failed in the silo's words.

#### Scenario: a title edit reviewed
- **WHEN** the operator reviews an edit correcting a film's year
- **THEN** the review lists the film's folder moving to the name with the corrected year

#### Scenario: a library laid out again
- **WHEN** the operator lays out a library whose folders were renamed by hand
- **THEN** the console lists each folder's move before anything moves, and after applying, the library's last walk warns of none of them

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`aLibraryIsLaidOutFromTheConsole`).
The review's list and the layout sheet are pinned by nothing yet, as the rest of the shell is.

### Requirement: The console reads smddb from a clone on this Mac, and never commits to it
SiloAdmin's settings SHALL name a folder on this Mac as a clone of smddb's data repository, and
the console SHALL read it through SmdKit's `LocalRepository`, reading it again when the app becomes
active and when the operator asks. The console SHALL NOT clone, pull, commit or push. With no
folder named, or one whose containers cannot be read, the console's smddb actions SHALL be
unavailable and SHALL say why. For each container a library holds, the browser SHALL say whether
the clone holds the same id and, when it does, whether the library's own fields match smddb's
record or differ from it, comparing the two documents without asking the silo. A field the
library's sidecar attributes to a provider whose content is not CC0, other than `operator`, which smddb
never takes, SHALL be no difference: the library's container is compared as smddb may take it, with each such field as
smddb's record holds it. To learn which of a library's containers differ, the console SHALL compare
the library's digests, as the silo answers them, with the digest of each of the clone's containers as
SmdKit's `ContainerFile` writes it, less the fields the library's digest names as omitted, and SHALL
read in full only the containers whose digests differ, to say how they differ. Wherever the console
takes smddb's record of a container the library holds, as an edit draft or in *Update All…*, each such
field, and each attributed to `operator`, SHALL keep the library's value and its attribution, and every other of the container's own fields
SHALL be smddb's; an alternative the record does not have SHALL go, its outline with it.

#### Scenario: a container corrected in the library
- **WHEN** the operator has corrected a container's year in a library, and the clone holds the
  container with the old year
- **THEN** the browser says the library's container differs from smddb's record

#### Scenario: no clone named
- **WHEN** the console's settings name no clone
- **THEN** the smddb actions are unavailable, and say that no clone is named

#### Scenario: an outline read from TMDb
- **WHEN** a library's film carries an outline its sidecar attributes to TMDb, and smddb's record of
  the film holds another outline and is otherwise the same
- **THEN** the browser says the film matches smddb's record, and the smddb section does not list it

#### Scenario: a record taken over an outline read from TMDb
- **WHEN** a library's film has another year than smddb's record and an outline its sidecar attributes
  to TMDb, and the operator takes smddb's record
- **THEN** the film has smddb's year, and its outline and that outline's attribution are as they were

#### Scenario: a record taken over the operator's own words
- **WHEN** a library's film has another year than smddb's record and an outline its sidecar attributes
  to `operator`, and the operator takes smddb's record, which has an outline of its own
- **THEN** the film has smddb's year, keeps its outline and the attribution, and still differs from
  smddb's record by the outline

#### Scenario: a large library compared
- **WHEN** a library holds two thousand containers, of which three differ from the clone
- **THEN** the console reads the library's digests and those three containers, and no other

Pinned by: `Tests/SiloAdminKitTests/OutlineAuthorshipTests.swift` (`takingARecordKeepsTheOperatorsWords`),
`Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aLibrarysContainersStandAgainstSmddb`, `eachLibrarysPendingActionsAreReadAndComparedWithSmddbByDigest`,
`smddbsRecordIsTakenForEachContainerThatDiffersAndARefusalIsAnOutcome`,
`anAlternativesOutlineIsAttributedAsTheContainersIs`).
The setting and the reading again are pinned by nothing yet, as the rest of the shell is.

### Requirement: A container is imported from smddb into a library, beneath the nearest ancestor the library holds
SiloAdmin SHALL let the operator search the clone's containers by title and by provider id, pick a
container, and choose which of its descendants to bring, all of them chosen to begin with and those
the library already holds shown and not choosable. The console SHALL take as the parent the nearest
of the container's ancestors in smddb that the library holds, or none, and SHALL ask the silo to
make every container from just below the parent down to the ones chosen, first as a dry run whose
writes and findings it shows, and then, when the operator confirms, for real. When the parent's
sidecar does not name the next container down, the console SHALL offer to bring the parent's own
fields from smddb as an edit draft, stored as any edit is. A container the library already holds
SHALL NOT be imported: the console SHALL offer smddb's record as an edit draft of the library's
container, based on the sidecar the browser read.

#### Scenario: a season whose series the library holds
- **WHEN** the operator imports a season from smddb into a library that holds its series, whose
  sidecar names the season
- **THEN** the console creates the season and its chosen serials beneath the series, and the
  browser shows them with no presentations

#### Scenario: a series sidecar older than smddb's record
- **WHEN** the operator imports a season whose series the library holds, and the library's series
  sidecar does not name the season
- **THEN** the dry run's refusal is shown, and the console offers an edit draft of the series with
  smddb's own fields

#### Scenario: a container the library holds
- **WHEN** the operator picks in smddb a container the library already holds
- **THEN** the console offers an edit draft of the library's container whose document is smddb's,
  but for a field smddb never takes, which stays the library's, and imports nothing

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aContainerIsImportedFromSmddbBeneathTheNearestHeldAncestor`). The search and the choosing are
pinned by nothing yet, as the rest of the shell is.

### Requirement: A container is created in the console with a provisional id
SiloAdmin SHALL create a container in the container form, over an empty container whose id is the
one the clone's `provisionalID()` answers, at the top of a library or as a child of a container
the library holds, at a sequence and position of the parent's the operator chooses. A new container
SHALL be a draft kept on this Mac, as an edit draft is, until it is created or discarded. Creating
a child SHALL first store an edit of the parent naming the new child, based on the parent's
sidecar, and then ask the silo to make the child. A refusal of either SHALL be shown in words and
SHALL keep the new container's draft.

#### Scenario: a container created at the top of a library
- **WHEN** the operator creates a film in a library, and stores it
- **THEN** the library holds the film with an id the clone has no file for, and no presentations

#### Scenario: a season created beneath a series
- **WHEN** the operator creates a season as the next entry of a series' seasons
- **THEN** the series' sidecar names the season, and the library holds the season beneath it

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`aContainerIsCreatedWithAProvisionalID`).
The form and its drafts are pinned by nothing yet, as the rest of the shell is.

### Requirement: A library's container is proposed to smddb from its sidecar
SiloAdmin SHALL propose a library's container to smddb by contributing, through the clone, the
container's own fields as that library's sidecar says them, as a repository document. In each
container it contributes, a field the library's sidecar attributes to a provider whose content is not CC0, other than `operator`, SHALL take
instead the value the clone's record of the same id holds, or none when the clone has no record, and
the console SHALL list each field it left out with its provider. A field attributed to a provider whose
content is CC0, as Wikidata's is, or to `operator`, whose words are theirs to give, SHALL be contributed as it stands, and is not left out. Before it contributes, the console
SHALL show the document's difference, as it will be contributed, from the clone's record of the same
id, or say the clone has none, and SHALL offer with it, chosen, the containers it names that the
clone does not hold, as children beneath it or through a ref, from the library's sidecars; one the
library does not hold either SHALL be shown as the reason the contribution would be refused. After
it contributes, the console SHALL say which files it wrote in the clone. The library's sidecar SHALL
NOT change, and the document SHALL carry none of the library's presentations, children's paths or
rules.

#### Scenario: a container created in the console proposed
- **WHEN** the operator proposes a container that was created in the console and is not in the
  clone
- **THEN** the console shows that the clone has no record of it, writes its file into the clone's
  containers, and says which file it wrote

#### Scenario: a correction proposed
- **WHEN** the operator proposes a container whose year was corrected in the library
- **THEN** the difference shown is the year, and the clone's file carries the corrected year and
  none of the library's presentations

#### Scenario: an attributed outline proposed
- **WHEN** the operator proposes a container whose outline the library attributes to TMDb, and the
  clone has no record of it
- **THEN** the review lists the outline as left out, attributed to TMDb, and the file written into
  the clone carries no outline

#### Scenario: an attributed outline over smddb's own
- **WHEN** the operator proposes a container whose outline the library attributes to TMDb, and the
  clone's record of it has an outline of its own
- **THEN** the difference shown has no change to the outline, and the clone's file keeps its own
  outline

#### Scenario: an outline attributed to Wikidata proposed
- **WHEN** the operator proposes a container whose outline the library attributes to Wikidata, and
  one of whose alternatives' outlines it attributes to TMDb
- **THEN** the contribution carries the container's outline as it stands and no outline for the
  alternative, and lists only the alternative's outline as left out

#### Scenario: the operator's own words proposed
- **WHEN** the operator proposes a container whose outline the library attributes to `operator`
- **THEN** the contribution carries the outline as it stands, and does not list it as left out

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aLibrarysContainerIsProposedToSmddb`,
`anAttributedFieldIsLeftOutOfAContribution`, `aFieldAttributedToACC0ProviderIsContributed`). The review before contributing is pinned by nothing yet,
as the rest of the shell is.

### Requirement: The console reads TMDb with a token kept on this Mac, and credits it
SiloAdmin's Settings window, this Mac's settings for every silo, SHALL take a TMDb read access token, kept in this Mac's keychain and never
written to a file by the app, and a language for TMDb's answers, the Mac's by default. The console
SHALL reach TMDb itself. The silo SHALL NOT be given the token, and SHALL NOT be asked to reach TMDb.
The console SHALL read only content from TMDb, an outline and artwork, and SHALL take
nothing TMDb holds as a fact. With no token, or one TMDb refuses, the console SHALL read no content,
and SHALL say why wherever it would have shown some; it SHALL still search, draft and walk from
Wikidata, a draft holding every fact Wikidata holds and no outline or artwork, and a walk's stops
listing every fact that differs from Wikidata's. A reading that TMDb does not answer SHALL read the
facts alone, and say what TMDb answered. The settings SHALL carry TMDb's logo and the notice that the product uses the TMDb API but is
not endorsed or certified by TMDb. Wherever the console shows something it read from TMDb, it SHALL
mark it as TMDb's.

#### Scenario: no token given
- **WHEN** the console's settings hold no TMDb token
- **THEN** the console reads no outline or artwork from TMDb, and says that no token is given

#### Scenario: a token TMDb refuses
- **WHEN** the console's TMDb token is one TMDb answers as unauthorized
- **THEN** the console reads no outline or artwork from TMDb, and says that TMDb refused the token

#### Scenario: a draft with no token
- **WHEN** a film is drafted with no TMDb token given
- **THEN** the draft holds the film's title, year and every provider's id Wikidata holds for it, and
  no outline, and offers no artwork

#### Scenario: a walk with no token
- **WHEN** a held season that lacks one of Wikidata's episodes, and one of whose entries lacks an
  IMDb id Wikidata holds for its episode, is walked with no TMDb token given
- **THEN** its stop lists the missing episode and the entry's IMDb id, offers no outline or artwork,
  and says that no token is given

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`tmdbIsUnavailableWithoutAToken`,
`aDraftWithNoTMDbHoldsEveryFactAndNoContent`, `aHeldContainersDifferencesFromWikidataAreTakenOrLeft`). The
setting, the keychain and the credit are pinned by nothing yet, as the rest of the shell is.

### Requirement: A walk is kept on this Mac until it is stored or discarded
A walk SHALL be kept on this Mac, with its stops, their states, choices and placements, and the series'
unassigned specials, until it is stored whole or the operator discards it. Opening the differences of a
container that roots a kept walk SHALL offer to resume the walk or start again. The silo SHALL hold
nothing of a walk but the record of its store. An edit whose sidecar has changed since its stop, or the
list, read it SHALL refuse the store before any of it is made, the console SHALL say so, and the stop
SHALL be read again and be pending, its choices kept, until the operator confirms it again.

Once the walk is stored with nothing confirmed left to store, the console SHALL keep it on this Mac no
longer, whatever of it is looked at, and SHALL offer, as the walk's default, to be done with it, which
closes it and leaves no copy on this Mac. It SHALL NOT then offer to discard the walk. While stops of it
are pending, it SHALL offer beside that to keep the walk for them.

#### Scenario: a walk resumed
- **WHEN** a walk with two confirmed stops and one placed special is kept, and the console is opened
  again
- **THEN** resuming the walk shows the same stops, states, choices and placement

#### Scenario: a walk discarded
- **WHEN** a kept walk is discarded
- **THEN** opening its root's differences starts a new walk

#### Scenario: a sidecar changed behind the walk
- **WHEN** a stop's sidecar changes in the library after the stop was read, and the walk is stored
- **THEN** the store is refused before any of it is made and says that stop's edit was, and the stop is
  read again

#### Scenario: a walk stored whole
- **WHEN** a walk is stored, a stop of it is looked at, and the operator is done with it
- **THEN** the walk closes, and this Mac keeps no walk of the tree

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`aWalkIsKeptOnThisMacAndResumed`,
`aDiscardedWalkIsGone`, `aStopWhoseSidecarChangedIsReadAgain`),
`Tests/SiloAdminTests/ConsoleModelTests.swift` (`aStoredWalkIsClosedAndNotKept`). The offer to resume is pinned by
nothing yet, as the rest of the shell is.

### Requirement: A companion series of the operator's own is a stop of a walk
Beneath the walk's tree, the console SHALL offer to add a companion series of the operator's own
beside the walked series, with the title the operator gives it, unlisted to begin with and listed
when the operator says, holding nothing yet. A new companion series made for a special as it is
placed SHALL be one too. Each SHALL be a new stop of the walk with no stop above it, listed after
the root's tree in the order the companions were added, and the walk's tree SHALL show it as a new
companion series. It SHALL be opened, shaped and confirmed as any new stop is: specials SHALL be
placeable in it, alternatives drafted for it, extras dropped on it, and new containers added beneath
it, each a new stop beneath it once it is confirmed. Storing the walk SHALL create a confirmed
companion series, with the containers beneath it in one creation, at the top of the library before
anything else the walk makes, holding after its own entries each entry placed in it from another
stop. A companion series not confirmed SHALL make nothing, nor SHALL a special placed in it from
another stop make an entry in it or a reference to that entry. The operator SHALL be able to take a
companion series out of the walk, which SHALL take every stop beneath it out too, SHALL unassign
again the specials placed in it or beneath it and those placed in it from another stop, and SHALL
make those other stops pending again. A walk kept before companion series were stops SHALL be read
with each new companion series it made as a stop of its own, confirmed.

#### Scenario: a companion series added
- **WHEN** a companion series is added to a walk of a held series
- **THEN** it is a pending new stop with no stop above it, listed after the series' tree

#### Scenario: a companion series stored
- **WHEN** a special is placed as an entry of a new companion series, a collection is added beneath
  it, another special is placed in it from a season, and the companion series, the collection and
  the season are confirmed and the walk is stored
- **THEN** the companion series is created first, at the top of the library, with the collection
  beneath it, holding the collection, the first special's entry, then the second's, and the
  season's edit refers to the second special's entry

#### Scenario: a companion series not confirmed
- **WHEN** a special is placed in a new companion series from a season, and the season is confirmed
  and the companion series is not
- **THEN** storing the walk makes nothing of the companion series, and the season's edit refers to
  nothing in it

#### Scenario: a companion series taken out
- **WHEN** a companion series holding a container beneath it, one special placed in it and another
  placed in it from a season, is taken out of the walk
- **THEN** its stop and the container's leave the walk, both specials are unassigned again, and the
  season's stop is pending again

#### Scenario: a walk kept before companion series were stops
- **WHEN** a walk kept with a new companion series made for a special is read
- **THEN** the companion series is a confirmed stop of the walk, which storing the walk creates

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`aCompanionSeriesIsAStopOfItsOwn`,
`aWalkKeptBeforeCompanionsWereStopsReadsThemAsStops`). The walk's view is pinned by nothing yet, as
the rest of the shell is.

### Requirement: A record the library does not hold is walked from a draft of it
Picking a Wikidata item that neither smddb's clone nor the library holds SHALL start a walk rooted at
the draft's top, shown as a walk of a held tree is: the walk's tree, the open stop and,
for a series, its specials beside every stop. The root SHALL be a new stop with no stop above it in
the walk, opened, shaped and confirmed as any new stop is, its fields and references chosen to begin
with but those this Mac's settings leave unticked; confirming it SHALL add the containers of its draft beneath it as new stops. A drafted series
SHALL be the series whose specials sit beside every stop, each suggested where it goes as a draft's
specials are, and placed where the draft placed them; a new breakout the draft made for them SHALL be
a companion series of the walk, and the alternatives drafted for the draft's containers SHALL be the
walk's. Storing the walk SHALL make nothing of a root not confirmed. A confirmed root SHALL be
made, with the confirmed containers beneath it and their attributions, in one creation: at the top of
the library, after the walk's companion series and before any other step; or, for a film filed beneath
a collection the library holds, beneath that collection, once that collection's sidecar is edited to
name it. A drafted series SHALL then decline the specials declined in it. A creation the silo refuses
SHALL stop the store there, say why in the silo's words, and keep what was not made, to be stored
again. The walk SHALL be kept on
this Mac as a walk of a held tree is, and picking the same item for the same library again SHALL
offer to resume it or start again, starting again drafting the item afresh.

#### Scenario: a series the library lacks
- **WHEN** the operator picks a series neither the clone nor the library holds, declines its one
  special, and confirms the series' stop and the stop of its one season
- **THEN** storing the walk makes the series at the top of the library with the season beneath it,
  and the series declines the special

#### Scenario: a drafted root not confirmed
- **WHEN** a walk rooted at a draft of a series is stored before the series' stop is confirmed
- **THEN** storing makes nothing

#### Scenario: a film in a collection the library holds
- **WHEN** the operator picks a film the library lacks whose collection the library holds, and
  confirms the film's stop
- **THEN** storing the walk names the film in the collection first, then makes it beneath the
  collection

#### Scenario: a walk of a record resumed
- **WHEN** a walk rooted at a draft of a record is kept, and the same record is picked for the same
  library again
- **THEN** the console offers to resume that walk, or start again with a new draft of the record

#### Scenario: a drafted root the silo refuses
- **WHEN** a walk rooted at a draft of a film the silo's validator refuses is confirmed and stored
- **THEN** the store makes nothing, says the validator's refusal, and the film's creation is still to
  be stored

#### Scenario: a draft's new breakout
- **WHEN** a series is drafted with two of its specials placed in a new breakout, and the walk rooted
  at the draft is confirmed throughout and stored
- **THEN** the breakout is a companion series of the walk, made at the top of the library before the
  series, holding an entry for each special

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`aRecordTheLibraryLacksIsWalkedFromADraft`,
`aWalkFromADraftStartsAndSuggestsAsADraftDoes`, `aDraftTheSiloRefusesIsKeptInItsWalk`,
`aSeriesSpecialsArePlacedFromThePool`). The walk's view, the offer to resume, and starting again are pinned by nothing yet, as the rest of
the shell is.

### Requirement: A walk's store says each step as it goes
While SiloAdmin stores a walk, the console SHALL first say that it is sending the images, and then the
step of the plan being made, as the plan describes it, as the store's record at the silo says it, asked
after every second. With each it SHALL say how many are done of the images and the steps together, one
count that never goes back, and once the last step is made, that all of them are. A store the silo refuses SHALL say
no step past the one refused. While the store is under way, the console SHALL take neither a second
store nor the operator putting the store off.

#### Scenario: a store refused part of the way through
- **WHEN** a walk of three edits is stored, and the silo refuses the second
- **THEN** the first edit is said as begun with none of three made, the second with one of three made,
  and the third is never said

#### Scenario: a walk opened while its store is under way
- **WHEN** the console quits while a walk's store is under way at the silo, and the walk is opened again
- **THEN** the store's step is said as the silo's record says it, and the store is not sent again

#### Scenario: a store that sends an image
- **WHEN** a walk whose store sends one image and makes two steps is stored
- **THEN** none, one, two and then three of three are said done

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`aWalksStoreStopsAtTheFirstRefusal`,
`aWalkKeptWhileItsStoreIsUnderWayAsksAfterIt`, `contentKeptLongerThanTMDbsTermsAllowIsReadAgainOrRemoved`). The sheet's showing it is pinned by nothing yet, as the
rest of the shell is.

### Requirement: A stop's artwork is chosen from the images TMDb offers for the kind
For each artwork kind a stop of a walk offers, the console SHALL show the image storing the walk would
put, with its size in pixels when TMDb says it, and, when TMDb offers more than one image for the kind,
each of them, best first, with that image marked. The image put SHALL be the first TMDb offers until the operator chooses another. Choosing
another image SHALL tick the kind, SHALL make the stop pending again if it changes the image, and
SHALL be kept with the walk. Storing the walk SHALL put the image chosen, with its attribution to TMDb.
A held season's images SHALL be read through the series above it, which TMDb holds them beneath, and
its artwork SHALL be credited to the season's own TMDb id. A held episode whose folder has no `thumb`
SHALL be offered, for its `thumb`, TMDb's stills of it, the one its season gives it first, read beneath
the season and the series above it, and credited to the episode's own TMDb id. An image TMDb holds as an SVG SHALL be
shown, and put, as the PNG TMDb renders of it, since the silo takes artwork as a JPEG or a PNG; an
image TMDb does not give SHALL be shown as missing, not as loading.

#### Scenario: a second poster chosen
- **WHEN** a held film whose folder has no poster is walked, TMDb offering two posters for it, the
  second is chosen, and the film's stop is confirmed
- **THEN** storing the walk puts the second poster, and not the first

#### Scenario: a held season's poster
- **WHEN** a held season whose folder has no poster is walked, TMDb offering two posters for the
  season, and the second is chosen and the season's stop confirmed
- **THEN** storing the walk puts the second poster on the season, credited to the season's TMDb id

#### Scenario: a held episode's still
- **WHEN** a held episode whose folder has no thumb is walked, TMDb holding two stills of it, its
  season giving it the second
- **THEN** the episode's stop offers both for its thumb, the season's first, credited to the episode's
  TMDb id

#### Scenario: a held episode with a thumb
- **WHEN** a held episode whose folder has a thumb is walked
- **THEN** the episode's stop offers no thumb

#### Scenario: an image's size
- **WHEN** a held season is walked, TMDb offering a poster it says is 1000 by 1500 pixels and another
  whose size it does not say
- **THEN** the stop has the first poster's size as 1000 by 1500 pixels, and the other's as unknown

#### Scenario: an image chosen at a confirmed stop
- **WHEN** another poster is chosen at a confirmed stop
- **THEN** the stop is pending again

#### Scenario: an image chosen for a kind not ticked
- **WHEN** an image is chosen for an artwork kind whose difference is not ticked
- **THEN** the kind is ticked

#### Scenario: a logo TMDb holds as an SVG
- **WHEN** a logo TMDb holds as an SVG is fetched to be put
- **THEN** the console fetches the PNG TMDb renders of it, at the same path ending `.png`

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`artworkIsTakenFromTMDbWithItsAttribution`,
`aHeldSeasonsArtworkIsOfferedFromTMDbsImagesOfTheSeason`, `anEpisodesStillsAreOfferedAsItsThumb`);
`Tests/SiloAdminKitTests/TMDbClientTests.swift` (`aRecordsImagesAreListedInTheLanguageOrNoneAndFetchedWhole`,
`aSeriesIsReadWithItsSeasonsAndASeasonByItsNumber`).
The sheet's showing the images is pinned by nothing yet, as the rest of the shell is.

### Requirement: A new stop's artwork is read with its draft and put once it is made
A draft from Wikidata SHALL read, with each container whose item Wikidata holds a TMDb id for, a film,
a series, a collection or a season, the images TMDb holds for that record, a season's through its
series, and, with each episode Wikidata holds a TMDb id for, TMDb's stills of the episode, the one its
season gives it first, offered for its `thumb` and credited to the episode's TMDb id; a draft SHALL be read without them when there is no TMDb token or TMDb does not answer. A new stop SHALL offer each artwork kind TMDb has
an image for, ticked to begin with unless this Mac's settings leave the kind unticked, and its image SHALL be chosen as a held stop's is. Storing the walk
SHALL put a new stop's ticked artwork after the containers are made, credited to the record it was read
from.

#### Scenario: a missing season's second poster
- **WHEN** a missing season is chosen at a held series' stop, TMDb offering two posters for the season,
  and at the season's new stop the second poster is chosen and the stop confirmed
- **THEN** storing the walk makes the season and then puts the second poster on it, credited to the
  season's TMDb id

#### Scenario: a drafted episode's still
- **WHEN** a season is drafted, TMDb holding stills of one of its episodes and none of another, and the
  walk is confirmed and stored
- **THEN** the first episode's new stop offers the stills for its thumb, ticked to begin with, and
  storing puts the first on the episode, credited to the episode's TMDb id; the other is offered no
  thumb

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`aNewStopsArtworkIsOfferedAndPutOnceItIsMade`,
`anEpisodesStillsAreOfferedAsItsThumb`).
The new stop's pane showing it is pinned by nothing yet, as the rest of the shell is.

### Requirement: An attribution the console makes says the day its content was read
Each attribution SiloAdmin makes SHALL carry, as its `read`, the day the console read the content it
attributes from the provider: an outline taken into a draft from a provider's record, in a drafted
tree or at a walk's stop, and an image taken from a provider and put as a kind of a container's
artwork, each read on the day it is taken.

#### Scenario: a drafted outline
- **WHEN** a collection is drafted from Wikidata's item, with TMDb's overview as its outline
- **THEN** the draft attributes the outline to TMDb's collection, read today

#### Scenario: an outline taken at a stop
- **WHEN** the operator takes TMDb's outline at a held film's stop and the walk is stored
- **THEN** the film's draft attributes the outline to TMDb's record, read today

#### Scenario: a poster taken from TMDb
- **WHEN** the operator takes one of TMDb's posters for a container
- **THEN** the image is put attributed to TMDb, read today

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`aCollectionIsDraftedAndAFilmFiledBeneathTheOneHeld`,
`aFilmsAndACollectionsFieldsAreTakenFromWikidata`, `artworkIsTakenFromTMDbWithItsAttribution`).

### Requirement: Wikidata is read without a key, as its policy asks
SiloAdminKit's `WikidataClient`, a `WikidataSource`, SHALL read items' own statements through
Wikidata's API, `wbgetentities`, at most fifty items to a request, and what points at an item and who
people are through Wikidata's query service, by SPARQL. Every request SHALL carry the User-Agent
`Wikidata.userAgent`, naming SiloAdmin and its repository, and no key. Labels and descriptions SHALL be
asked in the language the settings name, then its base language, then `mul` and English, and read in
the first of them that has one. A search SHALL be asked in the first of those languages Wikidata's
search does not refuse. A request Wikidata's API answers with an error in place of an answer SHALL
throw `refused`, with the code and the reason the error gives. A request answered 429 SHALL be asked again after the wait its
`Retry-After` names, or a second, at most three times, and one whose wait is longer than thirty
seconds SHALL not be waited, the 429 being thrown as `Wikidata.Unavailable.answered`. Reading an item
as a kind it is not an instance of, or of a subclass of, SHALL throw `notA`, and one Wikidata does not
hold `notThere`. Each of these SHALL say why in words, which the console shows in place of the error.

#### Scenario: a film read in the settings' language
- **WHEN** the settings name `en-GB` and a film is read
- **THEN** each request carries SiloAdmin's User-Agent and no `Authorization`, and asks its labels in
  `en-gb`, `en` and `mul`

#### Scenario: a search in a language Wikidata's search refuses
- **WHEN** the settings name a language and region Wikidata's search does not know, and a title is
  searched
- **THEN** the search is asked again in the base language, and what it finds is answered

#### Scenario: a request Wikidata's API refuses
- **WHEN** Wikidata's API answers a request with an error
- **THEN** the request throws `refused`, with the error's code and reason

#### Scenario: too many at once
- **WHEN** every request is answered 429 with `Retry-After: 0`
- **THEN** the request is asked four times, and the 429 is thrown

#### Scenario: a wait too long to keep
- **WHEN** a request is answered 429 with `Retry-After: 600`
- **THEN** it is asked once, and the 429 is thrown

#### Scenario: a series read as a film
- **WHEN** a television series is read as a film
- **THEN** reading throws `notA` naming `film` and the series' id

Pinned by: `Tests/SiloAdminKitTests/WikidataClientTests.swift` (`everyRequestNamesSiloAdminAndAsksInTheSettingsLanguage`,
`aSearchInALanguageWikidataRefusesIsAskedInTheNext`, `tooManyAtOnceIsAskedAgainAfterAWaitThatIsNotTooLong`,
`anItemOfAnotherKindOrNoneIsRefused`).

### Requirement: An item is read as a work from its own statements
A film, collection, series, season, serial or episode SHALL be read as a `Wikidata.Work`: its label as
its title, its description, its first date and its year, its references, and its directors (P57),
screenwriters (P58) and cast (P161). Statements SHALL be read as Wikidata's truthy ones are: the
preferred where a property has any, and otherwise every one not deprecated; a credit SHALL be read from
every statement not deprecated. The first date SHALL be the earliest publication date (P577), or start
time (P580) where there is none, that Wikidata knows to the day, and the year the earliest it knows at
all, so that a date known only to its year gives a year and no date. The references SHALL be
Wikidata's own and then, by kind, IMDb's, TMDb's and TVDB's: a film's TMDb movie id, a collection's TMDb
collection id, a series' TMDb and TVDB series ids, a season's TMDb season id, and an episode's TMDb and
TVDB episode ids. Credits SHALL be in the order their editors numbered them (P1545), then in the order
the item lists them, each with the person's label, the character played (P453, or P4633 by name), and
the person's Wikidata, IMDb, TMDb and TVDB ids.

#### Scenario: a day, a year and a preferred id
- **WHEN** a film's statements date it 25 May 1979 to the day, 1978 to the year, and 1 January 1970 in
  a deprecated statement, and give two TMDb movie ids of which one is preferred
- **THEN** the film's first date is 1979-05-25, its year 1978, and its TMDb reference the preferred id

#### Scenario: a film's credits
- **WHEN** *Alien* is read
- **THEN** its director is Ridley Scott, with his TMDb id, and its cast is in the order Wikidata lists
  it, Sigourney Weaver among it playing Ellen Ripley with her IMDb id

Pinned by: `Tests/SiloAdminKitTests/WikidataClientTests.swift` (`anItemsStatementsAreReadAsWikidataMeansThem`,
`aFilmIsReadWithItsCreditsAndItsIDs`).

### Requirement: Wikidata is searched for films, series and collections
`search` SHALL ask Wikidata for up to fifty items whose labels match the text, and SHALL answer those
that are films, television series or film series, each as a `Wikidata.SearchResult` with its kind, its
label, its description and the year it was first shown, the one linked from most Wikipedias first and
otherwise in the order Wikidata found them. An item of two of those kinds SHALL be a series before a
film, and a film before a collection.

#### Scenario: a film, its franchise and a game
- **WHEN** the operator searches for `Alien`
- **THEN** the first result is the 1979 film, the franchise is among them as a collection, and the
  video game of that name is not

Pinned by: `Tests/SiloAdminKitTests/WikidataClientTests.swift` (`aSearchFindsFilmsSeriesAndCollectionsTheMostKnownFirst`).

### Requirement: What an item holds is read in Wikidata's order
A series SHALL be read with its seasons, the items that are part of the series (P179) and are seasons,
in the order of the number the series gives each, then by first date, and those it numbers not after
the rest. A season SHALL be read with the items it is the season of (P4908): those that are parts of a
television season SHALL be read as serials, each holding the season's items that are part of it (P361)
as its parts, and the rest as episodes; a season numbers its serials and its episodes with the same
ordinal, so serials SHALL be ordered by their number among serials and parts by theirs among parts, and
a season holding both serials and episodes of its own SHALL order them by first date. A serial SHALL be
read with the items that are part of it, by the number their season gives them, then in the order the
serial lists them (P527). A collection SHALL be read with the films that are part of it, by the number
it gives each, then by first date.

#### Scenario: a series' seasons
- **WHEN** *Andor* is read
- **THEN** it holds its two seasons, numbered one and two, in that order

#### Scenario: a season of episodes
- **WHEN** *Andor*'s first season is read
- **THEN** it holds twelve episodes from *Kassa* to *Rix Road*, *Kassa* first shown on 21 September
  2022 and carrying its Wikidata, IMDb, TMDb and TVDB ids

#### Scenario: a season of serials
- **WHEN** *Doctor Who*'s thirteenth season is read
- **THEN** it holds six serials, from *Terror of the Zygons* to *The Seeds of Doom*, *Pyramids of Mars*
  third with its four parts in order

#### Scenario: a collection's films
- **WHEN** the *Alien* franchise is read as a collection
- **THEN** its films are in the order they came out, from *Alien* and *Aliens*

Pinned by: `Tests/SiloAdminKitTests/WikidataClientTests.swift` (`aSeriesIsReadWithItsSeasonsInOrder`,
`aSeasonIsReadAsItsEpisodesInOrder`, `aSeasonIsReadAsItsSerialsWithTheirParts`,
`aSerialIsReadWithItsPartsInOrder`, `aCollectionIsReadWithItsFilmsInTheOrderTheyCameOut`).

### Requirement: A container is drafted from Wikidata's item, and shaped before it is created
SiloAdmin SHALL search Wikidata's films, series and collections by title, the most widely known
first, each shown with Wikidata's description of it and its kind. Picking an item whose `wikidata`
reference the clone holds on a container of the same kind SHALL offer that container's import from
smddb, and SHALL NOT draft it. Picking one whose reference a container of the library carries SHALL
NOT draft it, and the console SHALL say the library holds it. Otherwise the console SHALL read the
item as containers, as Wikidata's statements say them: a film as a `movie`; a series as a `series`
with a `season` child for each of Wikidata's seasons of it, every one drafted, a season not wanted
being left out where the series is walked; a season as a `season` holding, in Wikidata's order, each of its episodes as an `episode`
container beneath it and each of its serials as a `serial` beneath it, holding the serial's parts as
`episode` containers in Wikidata's order, as a walk drafts each episode; and a collection as a `collection` with each of its films as a child. Each container SHALL
carry its item's label as its title, its year where its type has one, a `wikidata` reference, and a
reference for each other provider's id Wikidata holds for it. The entry naming an episode's container
SHALL carry no references of its own: they are the container's. A container's outline SHALL
be the overview of the TMDb record named by the TMDb id Wikidata holds for its item, attributed to
`tmdb` with that id: a film's, a collection's or a series' own, and a season's beneath the series
above it, read by the number TMDb's series gives the season of that id. A container whose item
holds no TMDb id, or whose record TMDb does not answer for, SHALL be drafted with no outline. TMDb's
season 0 SHALL NOT be read: a series' specials are those Wikidata files beneath it.

Each container SHALL be a draft of a new container with an id from the clone's `provisionalID()`,
kept on this Mac with the walk it roots. The top SHALL be filed beneath the container of the
library that carries the reference of the record above it, when there is one, or at the top of the
library. The form SHALL show each episode by its container's title, as one of its container's entries
and never as a group, whether it is an entry of its own or a container of its own. The operator SHALL be able to shape the tree before it is created: re-type a
container, rename its primary sequence with the alternatives and placed specials naming it, and, when the
operator says, the primary sequence of each container beneath it, group entries into child containers, and drop what they will not hold. Each entry, and each
group as one, SHALL be ticked to be made, all of them ticked to begin with; one unticked SHALL be left
out when the tree is made, a group with everything in it, and an entry naming a container the library
holds already SHALL be shown ticked and SHALL NOT be choosable. The container's heading SHALL say how
many of its entries are ticked, and tick them all or none. A tick SHALL only say whether a child is made or taken: grouping SHALL work on
the entries the operator selects, each selected alone, a range of them, or one more at a time, and
no group SHALL be selected, so that a group is made of entries alone. The grouping SHALL be offered
both above the entries and on a right-click of the selection, or of the entry clicked when it is not
selected. Once a group is made, nothing
SHALL be selected. The heading and the grouping's actions SHALL stay in sight above the entries while
the entries scroll, and choosing a new group's kind SHALL leave its title ready to be typed. Entries SHALL be
selected, and those selected made a new group, of the kind, title and label the operator gives, its
primary sequence going by the id of the container's it is made out of, at the first one's place, ticked, or added to a group the draft holds beneath the same container, the group's entries
then in the container's order. A group SHALL be ticked whole; its entries SHALL be shown in it, none
choosable, each only to be taken out of it, back beside the group; and the group SHALL be able to be
ungrouped, its entries back in its place and the specials placed in it unassigned again. A group left
with nothing SHALL be ungrouped. Each of the container's entries, an episode or the entry naming a group,
SHALL be movable before another entry of its sequence, or last, by dragging its grab handle onto the entry it is to
go before or past the last, or from its right-click menu, a place up or down or to either end. One dropped where it already is, on
itself, on the entry after it or past the last when it is last, SHALL stay there, nothing moved. A group's handle SHALL run beside all
its entries, and while the pointer is on a handle what it moves SHALL be shaded. A
special placed in the sequence SHALL keep after the entry it followed, and one placed first SHALL stay
first. From the primary sequence's menu, a new container of the kind and title the operator gives
SHALL be added beneath the container, holding nothing yet, named last in its primary sequence, its own
primary sequence going by that one's id, and made with the draft; entries SHALL be added to it, and it
removed, as a group's are. A run of two or more entries in one sequence whose episodes Wikidata
titles as the parts of one story, as `Terror of the Zygons (1)` to `(4)` are, SHALL be bracketed and
suggested as a group titled by the story, to be grouped one at a time or all at once. A part numbered
one after the part before it SHALL be one of that story's parts though Wikidata titles its story otherwise,
as `Invasion (1)` is followed by `Invasion of the Dinosaurs (2)`, and the run SHALL be titled by the
story most of its parts name, the later on a tie. No kind SHALL be
assumed for a group: the kind the container's groups mostly are SHALL be chosen to begin with, when
it has any, and otherwise the operator SHALL choose one before any group is made. A run that is the
parts of the story the container is titled as, or that is every entry the container holds, as a
group made of a story's parts holds them, SHALL NOT be suggested as a group: it SHALL be suggested
instead to be titled by its parts' numbers, as `Episode 1` and on or `Part 1` and on, as the operator
chooses, the choice worded by the first and last of those numbers, an episode container itself
retitled, and once titled SHALL be suggested as nothing. An episode container grouped and ungrouped
SHALL keep its title. The
draft SHALL be shaped and made as the walk rooted at its top, which is how a record the library does
not hold is walked from a draft of it. A season chosen from Wikidata's seasons of a series the library
holds by its reference SHALL NOT be drafted on its own: the series' walk SHALL open with the season chosen among its missing
children, drafted beneath the series once the series' stop is confirmed.

#### Scenario: a film neither smddb nor the library holds
- **WHEN** the operator picks from Wikidata a film whose reference neither the clone nor the library
  holds, and whose item holds a TMDb id
- **THEN** a draft of a movie opens with the film's title and year, a `wikidata` reference and the
  other providers' ids Wikidata holds, and TMDb's overview as its outline, attributed to TMDb

#### Scenario: a series smddb holds
- **WHEN** the operator picks from Wikidata a series whose reference a series in the clone carries
- **THEN** the console offers that series' import from smddb, and drafts nothing

#### Scenario: a series drafted with every season
- **WHEN** the operator picks from Wikidata a series neither the clone nor the library holds, and
  unticks all but one of its seasons at the series' stop
- **THEN** the series is drafted with every one of its seasons, and once the series and the season
  left ticked are confirmed and the walk is stored, the library holds the series with that season
  alone

#### Scenario: a season's episode containers grouped as a serial
- **WHEN** a drafted season whose episodes are containers of their own, three of them titled at
  Wikidata as the parts of one story, is shown, and the three are grouped as a serial titled by the
  story, titled by their part numbers and ungrouped
- **THEN** the season shows no group to begin with and suggests the three as one; grouped, each episode
  is beneath the serial and the serial suggests them titled `Part 1` to `Part 3`; and ungrouped, the
  episodes are the season's entries again, titled `Part 1` to `Part 3`

#### Scenario: a season drafted beneath its series
- **WHEN** the operator chooses one of Wikidata's seasons of a series the library holds by its
  reference
- **THEN** the series' walk opens with the season chosen among its missing children; once the series'
  stop, the season's and its episodes' are confirmed and the walk is stored, the series' sidecar
  names the season, and the library holds the season naming a container for each episode, carrying
  its title and references, and no presentations

#### Scenario: a season's serials suggested from Wikidata's titles
- **WHEN** a drafted season's episodes are titled at Wikidata as three parts of one story, two of another,
  and one with no part number
- **THEN** the first three are suggested as a group titled by the first story, the next two as one
  titled by the second, and the last as none

#### Scenario: a serial's own parts
- **WHEN** a drafted season's three parts of one story are grouped as a serial titled by the story,
  and the serial is opened
- **THEN** its parts are not suggested as a group, and are suggested to be titled by their numbers;
  titled as parts, they are `Part 1` to `Part 3`, and are suggested as nothing

#### Scenario: a story's first part titled otherwise
- **WHEN** a drafted season's first episode is titled at Wikidata as the first part of one story, and the
  next five as its second to sixth parts under a longer title
- **THEN** all six are suggested as one group titled by the longer title; grouped as a serial and
  titled as parts, they are `Part 1` to `Part 6`

#### Scenario: entries moved
- **WHEN** a drafted season's last episode is moved before the group its first episodes were made, and
  the group is then moved last, with one special placed after the group and one placed first
- **THEN** the season holds the episode first and the group last, the special placed after the group
  still follows it, and the one placed first is still first

#### Scenario: an entry dropped where it is
- **WHEN** a drafted season's entry is dragged by its handle and dropped on itself, and then on the
  entry after it
- **THEN** the season's entries are in the order they were, and nothing is moved

#### Scenario: a container added
- **WHEN** a new serial is added to a drafted season, and one of the season's episodes is then added
  to it
- **THEN** the serial is named in the season, holding nothing until the episode is added, and is made
  with the draft holding the episode

#### Scenario: a group added to and taken from
- **WHEN** an entry before a group is added to it, and its last entry is then taken out of it
- **THEN** the group holds its entries in the season's order at the first one's place, and the entry
  taken out follows the group

#### Scenario: an entry and a group unticked
- **WHEN** one of a drafted season's entries and a group of three others are unticked, and the season
  is made
- **THEN** the season is made without the entry, and neither the group nor its three entries are made

#### Scenario: groups made one after another
- **WHEN** the operator selects three entries, makes them a group, and selects the next two
- **THEN** nothing is selected once the group is made, and only the two are selected for the next
  group; the group is never among them

#### Scenario: a group ungrouped
- **WHEN** a group a special is placed in is ungrouped
- **THEN** its entries are back in its place, and the special is unassigned again

#### Scenario: a season regrouped into serials
- **WHEN** the operator regroups a drafted season's episodes into two serials beneath it, and makes it
- **THEN** the library holds the season, with the two serials beneath it, each holding its episodes in
  Wikidata's order

#### Scenario: a season Wikidata holds as serials
- **WHEN** a season is drafted whose item Wikidata lists two serials of, each with its parts
- **THEN** the draft of the season holds a serial beneath it for each, in Wikidata's order, each
  holding its parts as entries in Wikidata's order

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`aContainerIsDraftedFromWikidata`,
`aRecordSmddbHoldsIsImportedRatherThanDrafted`, `serialsAreSuggestedFromWikidatasTitlesForTheirParts`,
`aSeasonOfSerialsIsDraftedAsItsSerials`,
`aDraftsGroupIsAddedToTakenFromAndUngrouped`, `aDraftsEntryUntickedIsLeftOutOfWhatIsMade`,
`aGroupsOwnPartsAreSuggestedToBeTitledByNumberRatherThanGroupedAgain`,
`aPartTitledOtherwiseButNumberedOnIsOneOfItsStorysParts`,
`aDraftsEntriesAndGroupsAreMovedWithTheSpecialsAfterThem`,
`aContainerAddedToADraftIsAnEmptyGroupMadeWithIt`, `aRecordTheLibraryLacksIsWalkedFromADraft`,
`aSeasonsEpisodeContainersAreItsEntriesAndNoGroups`). The search, and the walk the draft is shaped in,
are pinned by nothing yet, as the rest of the shell is, but for where a child dropped where it is goes: `Tests/SiloAdminTests/GroupingSuggestionTests.swift` (`aChildDroppedWhereItIsStays`).

### Requirement: A series' specials are the episodes Wikidata files beneath it in no season, unassigned until the operator places or declines each
SiloAdmin SHALL read as a series' specials the episodes Wikidata files as the series' and in none of
its seasons, in the order they first aired, each with its Wikidata id, its first date, its title and
each other provider's id Wikidata holds for it, and SHALL show them beside a draft of the series as
unassigned. TMDb's season 0 SHALL NOT be read. The operator SHALL place each special, or not, as one of these:

- an entry in one of the tree's sequences, at a position the operator chooses, or in a container's
  primary sequence by dropping it among the container's children, before the child it is dropped on
  or past the last, and listed among them in its place, moved as they are;
- an extra of the series or of a container beneath it, typed with one of the extra types SmdKit names;
- a child container beneath the series, drafted as a child is;
- a duplicate of an item a library holds, this one or another: the special's home is the film's own
  item or the entry that carries one of the special's ids. The home's entry SHALL carry the special's
  Wikidata id beside its own, and the series SHALL refer to it as `container#item`, from its extras or
  a sequence;
- an entry in a breakout, a companion series of the operator's own beside the series: any series the
  library holds other than the one being drafted or walked, listed or unlisted, or a new one with the
  title the operator gives it, unlisted to begin with and listed when the operator says, created at
  the top of the library before anything that refers to it, and in a walk a stop of its own, created
  once that stop is confirmed; the series SHALL refer to the entry in it, from its extras or a
  sequence;
- an alternative of the container it is placed in, a cut naming the sequence it plays: an entry in an
  alternate sequence the container has, at a position; or an entry in an alternative drafted for the
  container. The operator SHALL be able to draft an alternative of a container with a title, playing
  one special or nothing yet; cloned from one of the container's sequences, playing each item the
  sequence declares or refers to of the container's own, by reference; or cloned from another drafted
  alternative, playing what it plays, its specials included. The operator SHALL be able to place a
  special in a drafted alternative at a position or in place of one of its entries, move its entries,
  take entries out of it, retitle it and discard it. From a drafted alternative's menu, the operator
  SHALL be able to add to it a new container of the kind and title given, holding nothing yet, beneath
  the container and played in its alternatives alone: in a draft, a container of the draft; in a walk, a
  new stop beneath a held stop, not listed among its children since only the alternative plays it, or a container of a new stop's draft and
  a stop once that one is confirmed. Taken out of every alternative playing it, it SHALL leave the draft
  or the walk. A special or a new container in more than one of a container's drafted alternatives
  SHALL be an entry of the first that plays it and referred to from the rest. A
  special replaced, taken out, or in a discarded alternative SHALL leave that alternative, staying placed
  while another still plays it, and a special placed elsewhere SHALL leave every one. Placing a special as a new edition of a container SHALL draft an alternative playing it alone,
  as an omnibus edition is, and placing it as a version of one item SHALL draft one cloned from the
  sequence holding the item with the special in the item's place, as a version of one episode is.
  Making or storing the container SHALL make each drafted alternative that plays anything as a new
  sequence holding its entries in order, each special as an entry carrying its references, each item
  as a reference to it, and each new container made with it as the entry naming it, which none of the
  container's own sequences does, named by a new alternative with its title. A walk or draft kept with a special
  as a new edition or a version SHALL be read with that drafted as an alternative the special is placed
  in;
- declined, which SHALL record the special's ref as declined in the series' sidecar.

For each special the console SHALL pre-fill a suggestion and the reason for it, and SHALL take none
until the operator does. It SHALL suggest, strongest first: where smddb's record of the series files
the special's ref, when the clone holds the series; the breakout that holds the specials before and
after it in the order they aired; a duplicate of the item a library holds that carries one of the ids
other than Wikidata's that Wikidata holds for the special, as its IMDb or TVDB id; a new edition of a
container whose title the special's title names, beside a word such as "Omnibus"; a version of an item
whose title the special's title names beside words such as "Special Edition"; in a
walk, each of these two read from the stops read so far, in place of a weaker suggestion; an entry
between the two episodes the special aired between; and, for a special whose title names it as one,
an extra of the type its title suggests, or declined for a trailer. A special left unassigned
SHALL NOT stop the tree from being created, and creating SHALL hold none of the unassigned. Placing a
special in a duplicate's home or a breakout that the library holds SHALL be an edit of that container,
and the console SHALL list every edit and creation the placements make before it stores any.

#### Scenario: a special that is also a film
- **WHEN** a series' special's IMDb id, which Wikidata holds for it, is carried by a film that another
  library holds, and the operator takes the suggestion
- **THEN** the film's entry carries the special's Wikidata id beside its own, and the series refers to
  that entry

#### Scenario: specials broken out into a series of their own
- **WHEN** the operator files two of a series' specials in a new unlisted breakout, from the extras of
  two serials
- **THEN** the library holds the breakout with an entry for each special carrying its Wikidata id, and
  each serial's extras refer to its entry

#### Scenario: the next special suggested for the breakout
- **WHEN** the specials that aired just before and just after an unassigned special were filed in a
  breakout
- **THEN** the unassigned special is suggested for the same breakout, with that as its reason

#### Scenario: a trailer declined
- **WHEN** the operator declines a special and creates the series
- **THEN** the series' sidecar declines the special's ref, and the library holds no entry for it

#### Scenario: specials left unassigned
- **WHEN** the operator creates a series with every special unassigned
- **THEN** the library holds the series and its seasons, and no special

#### Scenario: a series' specials read from Wikidata
- **WHEN** a series is drafted whose item Wikidata files two episodes beneath, in none of its seasons
- **THEN** the two are the series' unassigned specials, in the order they aired, each with the ids
  Wikidata holds for it, and none of the series' seasons holds them

#### Scenario: an omnibus edition
- **WHEN** a special is placed as a new edition of a serial, titled by the operator
- **THEN** the serial gains a sequence holding only the special's entry, carrying its references, and
  an alternative with that title naming the sequence, and its other sequences are unchanged

#### Scenario: one episode with new effects
- **WHEN** a special is placed as a version of the first of a serial's four episodes
- **THEN** the serial gains a sequence holding the special's entry first and referring to the other
  three episodes, and an alternative naming it, and the serial still holds one entry for each episode

#### Scenario: a container added to a drafted alternative
- **WHEN** a new collection is added to an alternative drafted for a season, the alternative is cloned,
  and the draft is made
- **THEN** the collection is made beneath the season, the alternative's sequence names it, the clone's
  refers to it, and the season's own sequence names it nowhere

#### Scenario: an alternative drafted from a sequence
- **WHEN** a serial's sequence of four episodes is cloned as a new alternative, and one special is put
  in place of the first episode, another added last, the third episode taken out and the fourth moved
  before the second
- **THEN** storing makes one sequence, playing the first special, the fourth and second episodes by
  reference, then the second special, named by an alternative with the alternative's title

#### Scenario: a drafted alternative cloned
- **WHEN** a drafted alternative playing a special in place of a serial's first episode is cloned, and
  the clone has one of the serial's episodes taken out
- **THEN** storing makes both alternatives, the first holding the special's entry and the clone
  referring to it

#### Scenario: a version kept before alternatives were drafted
- **WHEN** a walk kept with a special as a version of a serial's first episode is read
- **THEN** the special is in a drafted alternative that plays it, then the serial's other episodes

#### Scenario: an alternative suggested
- **WHEN** a special's title names a serial beside the word "Omnibus", and another's names one of the
  serial's episodes beside the words "Special Edition"
- **THEN** the first is suggested as a new edition of the serial, and the second as a version of that
  episode, each with that as its reason

#### Scenario: a companion series the library holds
- **WHEN** a special is placed in a listed series the library already holds, referred to from a
  season's extras
- **THEN** that series' edit adds an entry carrying the special's references, the season's extras
  refer to it, and the series stays listed

#### Scenario: a special dropped among a draft's children
- **WHEN** a special is dropped on the second of a drafted season's entries
- **THEN** it is placed in the season's primary sequence at that entry's position, and listed among
  the season's children before the entry

#### Scenario: a new companion series made listed
- **WHEN** a special is placed in a new companion series the operator titles and lists, and the
  companion series' stop is confirmed
- **THEN** the companion series is created listed, holding the special's entry, before the edit that
  refers to it

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`aSeriesSpecialsArePlacedFromThePool`,
`aSpecialDroppedAmongAStopsChildrenIsPlacedBeforeTheChild`,
`aContainerAddedToADraftedAlternativeIsNamedInItAlone`,
`aContainerAddedToAStopsDraftedAlternativeIsMadeInItAlone`,
`aSpecialIsSuggestedAsAMoviesDuplicate`, `aSpecialPlacedAsANewEditionIsASequenceOfItsOwn`,
`aSpecialPlacedAsAVersionOfAnEpisodeRefersToTheRest`,
`anOmnibusAndASpecialEditionAreSuggestedAsAlternatives`,
`anAlternativeDraftedFromASequenceIsEditedAndStoredAsLeft`,
`aDraftedAlternativeClonedSharesItsSpecials`,
`versionsKeptBeforeAlternativesWereDraftedAreReadAsDrafts`, `aNewStopsDraftedAlternativesLeaveWithIt`,
`aSpecialIsPlacedInACompanionSeriesTheLibraryHolds`,
`aNewCompanionSeriesIsCreatedListedWhenTheOperatorSays`). The pool and its choosing are pinned by
nothing yet, as the rest of the shell is.

### Requirement: A held container's differences from Wikidata and TMDb are listed, and the operator takes each or leaves it
For a container the library holds, SiloAdmin SHALL read Wikidata's item of the container's
`wikidata` reference for its facts, as a draft from Wikidata reads it, and TMDb's record of the TMDb
id Wikidata holds for the item, or failing one the container's own `tmdb` reference, for its content.
A container with no `wikidata` reference of its own SHALL be read through the nearest container above
it that has one, or, when none above it has one, through the Wikidata ids its entries carry, as a
breakout's are; its differences SHALL be about the entries it holds, and the reading SHALL say what it
was read through. A container none of which carries a Wikidata id SHALL be read through nothing, and
say why. Picking from Wikidata an item whose reference a container of the library carries SHALL open
that container's differences. An episode SHALL be matched to an entry carrying its Wikidata id or one
of the other ids Wikidata holds for it, or naming an episode container that carries one, and SHALL
count as covered when the container, a container beneath it, or an item the container refers to
carries one of them, or when the container's sidecar declines one. The console SHALL list how the library's sidecar differs from the reading:

- a title or year that differs from Wikidata's, and an outline that differs from TMDb's, the outline
  shown with its attribution;
- each provider's id Wikidata holds that the sidecar lacks, for the container and for each entry it
  holds, an episode container's at its own stop;
- each of Wikidata's episodes, seasons or serials, other than a special, that is not covered, with
  where Wikidata puts it, and each of its seasons or serials the container holds beneath it, shown
  among its children and never chosen;
- items that both hold, at the same level, in an order other than Wikidata's;
- each artwork kind the container's folder has no file for and TMDb has an image for;
- for a series, each special whose id is not covered, as unassigned, to be placed or declined as a
  draft's specials are, with its suggestion;
- for a series, collapsed, each special its sidecar declines, which the operator may place after all,
  removing the decline.

An item, child or extra the library holds and Wikidata does not SHALL be shown, and SHALL NOT be offered
for removal. Each difference SHALL be chosen or not, none chosen to begin with, and one not chosen
SHALL change nothing. Each group's differences SHALL be chosen all at once or none, the group showing
when only some of them are chosen. Confirming the container's stop in a walk SHALL keep its chosen
field, reference, entry and order differences as one pending edit of the container, based on the
sidecar its stop read, carrying the outline's attribution when the outline is chosen, and the declined
refs when a special is declined or placed after all, and stored when the walk is stored. A special
placed in a duplicate's home or a breakout SHALL be an edit of that container too, and the console
SHALL list every edit before it stores any. A chosen child container, or a chosen missing episode,
SHALL join the walk as a new stop beneath the container. The episodes a held container lacks SHALL be groupable into new containers
beneath it as a draft's entries are, a group of the kind, title and label the operator gives, made
of the episodes selected, its primary sequence going by the id of the held container's as the walk
leaves it, as a draft's entries are, ticked, or added to a group made there already; runs Wikidata titles as the parts of one
story SHALL be suggested as a draft's are, but for a run of the story the held container is titled
as, which is its own parts, and SHALL instead be offered to be titled by its part numbers, as a
draft's own parts are, the episode containers the walk drafts for them carrying those titles. A group SHALL be chosen whole, its episodes shown in it,
each only to be taken out of it or the group ungrouped, each episode then chosen as the group was. A
group chosen SHALL be made, when the walk is stored, as a container beneath the held one holding its
episodes as episode containers in Wikidata's order, named in the held container's edit where the first of them would have gone,
and none of its episodes SHALL be added to the held container itself. Confirming the held
container's stop SHALL add each group it takes to the walk as a new stop beneath it, holding its
episodes, where specials SHALL be placeable and its parts shaped as in a new stop drafted from Wikidata;
storing the walk SHALL make it from that stop, with what was placed and shaped there, only once that
stop is confirmed, as every new container is, and not otherwise. A group whose episodes change SHALL be a new stop again,
the specials placed in it unassigned, once the held container's stop is confirmed again, and one
ungrouped or unchosen SHALL leave the walk then. Each container the held one
holds beneath it SHALL be shown among its children, at the place of the first of Wikidata's episodes it
holds, or after them when it holds none, and its missing episodes selected SHALL be addable to it as
to a group made there, each only to be taken out of it again, chosen then, or grouped instead. One
put there SHALL be one of that container's own missing episodes from then on, chosen at its stop to
begin with, and grouped and taken there as any of its own are; none of them SHALL be added to the held
container itself, and an entry Wikidata puts after one of them SHALL follow the container.
A held stop's children SHALL be listed in one list, in its primary sequence's order as storing would
leave it were every child listed ticked: what it holds already and each special placed in it, those
storing adds marked, among a series' seasons, held or missing, its missing episodes, its groups and
the containers held beneath it, an unticked child in its place to be ticked there, and a missing season
or a group whose own stop is not yet drafted after the child it follows. Each SHALL be movable before another, or last, by its grab handle or from its
right-click menu, as a draft's entries are, and the walk SHALL take the stops beneath it in the order
they are moved into, as soon as they are moved; until then, a series' seasons in Wikidata's order. A
missing season, which no sequence names until it is made, SHALL be named in the series when it is made
before the first child it was moved before that the series names. The order SHALL be kept
with the walk, the stop pending again, and SHALL give the stop's edit its primary sequence; an entry the
order does not name, as a special placed after the order was given, SHALL keep its place. The moves SHALL
be undoable at once, the entries then listed as they would have been. From the primary sequence's menu,
a new container of the kind and title the operator gives SHALL be added beneath a held stop, holding
nothing yet, its primary sequence going by the held stop's id: a new stop of the walk, listed among the
held stop's children, last to begin with, ticked there and removable there at once, where specials
SHALL be placeable and its own children shaped as in any new stop. It SHALL be made beneath the held container when the walk is stored, once both are
confirmed, named in it where a new container is; unticked, it SHALL leave the walk once the held stop
is confirmed. Added beneath a new stop, it SHALL be a container of that stop's draft, as one added to a
draft is.
Chosen artwork SHALL be put with its attribution when the walk is stored. The
console SHALL read a container against Wikidata and TMDb only when its stop is opened, or as the next
stop to be opened.

#### Scenario: a container added beneath a held stop
- **WHEN** two containers are added beneath a held serial, one is unticked, the serial is confirmed,
  and the other's stop is confirmed and the walk stored
- **THEN** the unticked one has left the walk, and the other is made beneath the serial, named last in
  its primary sequence

#### Scenario: a held stop's entries moved
- **WHEN** a held serial's first part is moved last at its stop, with a special placed in it before
  the move and another placed first after it, and the walk is stored
- **THEN** the serial's primary sequence holds the special placed after the move first, then the
  other special, the rest of its parts, and the first part last

#### Scenario: a held stop's children listed in order
- **WHEN** a held season holds a serial and lacks four episodes, one of them unticked, and the parts of
  the next story grouped, and the group is moved before the serial
- **THEN** its children list the group, the serial, then the four episodes, the unticked one in its
  place; once the season and the group are confirmed, storing names the group first

#### Scenario: a series' seasons moved
- **WHEN** a held series holds three seasons and lacks a fourth, which is ticked, the fourth is moved
  first and the series' second held season last, and the series and the new season are confirmed and
  the walk stored
- **THEN** the series names the new season first and the moved held season last, and the walk took the
  stops beneath the series in that order once it was confirmed

#### Scenario: an episode Wikidata has gained
- **WHEN** a season the library holds lacks an episode Wikidata's item of the season has, and the
  operator chooses that difference alone, confirms the season's stop and stores the walk
- **THEN** the episode is a new stop beneath the season; once that stop is confirmed too, storing the
  walk names the episode's container in the season's edit at Wikidata's position, changing nothing
  else, and makes it beneath the season

#### Scenario: missing episodes grouped
- **WHEN** a held season lacks four parts of one story and the first part of the next, the four are
  grouped as a serial, all five are chosen, the season's stop and then the serial's are confirmed, and
  the walk is stored
- **THEN** the serial is created beneath the season holding the four as episode containers, the
  season's edit names it where the first part would have gone, and the next story's part, a container
  of its own, follows it

#### Scenario: a group of missing episodes as a new stop
- **WHEN** a held season's missing parts of one story are grouped as a serial and chosen, the season's
  stop is confirmed, a special is placed as an extra of the serial at its stop, that stop is confirmed,
  and the walk is stored
- **THEN** the serial is a new stop beneath the season, created holding the parts with the special as
  its extra, and the season's edit names it where the first part would have gone

#### Scenario: missing parts added to a serial held beneath
- **WHEN** a held season holds a serial beneath it holding the first story's parts, lacks two parts of
  the next story, which are added to that serial, chooses the third part, confirms the serial's
  stop with both of the two chosen there, and every new stop, and the walk is stored
- **THEN** the serial is shown among the season's children before the missing parts, the serial names
  the two parts' containers after its own, and the season's edit names the third part's after the
  serial and neither of the two

#### Scenario: an extra Wikidata does not know
- **WHEN** a container the library holds has an extra that Wikidata's item has nothing for
- **THEN** the extra is shown, and nothing offers to remove it

#### Scenario: a serial with no reference of its own
- **WHEN** a serial with no Wikidata reference, beneath a season that has one, holds an episode whose
  IMDb id Wikidata holds and the serial's sidecar lacks
- **THEN** the serial's differences list that IMDb id against the episode's entry

#### Scenario: episodes regrouped into serials
- **WHEN** a season holds every one of Wikidata's episodes for it within serials beneath it
- **THEN** no episode is listed as missing, and no order difference is listed

#### Scenario: specials placed elsewhere or declined
- **WHEN** a series refers to one special's home in another library and to another special's entry in
  a breakout, and its sidecar declines a third
- **THEN** none of the three is listed as unassigned, and the third is listed among the declined

#### Scenario: a special Wikidata has gained
- **WHEN** Wikidata files beneath a series the library holds, in none of its seasons, an episode
  nothing covers
- **THEN** the special is listed as unassigned, with a suggestion, and not as a missing episode

#### Scenario: a breakout read through the series that refers to it
- **WHEN** a breakout with no Wikidata reference holds entries carrying Wikidata's ids for a series'
  specials, and Wikidata holds an IMDb id for one of them that the breakout's entry lacks
- **THEN** the breakout's differences list that IMDb id against the entry, read through the Wikidata
  items its entries carry

#### Scenario: a container read through nothing
- **WHEN** a container carries no Wikidata id, nothing above it carries one, and none of its items does
- **THEN** its stop says it cannot be read for that reason, and lists no difference

#### Scenario: an entry matched by its other ids
- **WHEN** a held serial's parts carry TheTVDB's ids that Wikidata holds for its parts, and not
  Wikidata's
- **THEN** each part is matched, none is listed as missing or as held only, and each is offered
  Wikidata's id

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aHeldContainersDifferencesFromWikidataAreTakenOrLeft`, `aComparisonSaysWhyItCannotReadAContainer`,
`aSeasonCarryingNoWikidataIdMatchesNothingUntilSaid`, `aHeldStopsEntriesMovedAreStoredInTheirNewOrder`,
`aHeldStopsChildrenAreListedInTheOrderStoringLeavesThem`, `aSeriesSeasonsAreMovedAmongItsChildren`, `aContainerAddedBeneathAStopIsMadeBeneathIt`,
`aHeldSeasonsMissingEpisodesGroupedAreMadeAContainerBeneathIt`,
`aHeldSeasonsMissingEpisodesAreAddedToAContainerHeldBeneathIt`,
`aHeldSeasonsGroupsAreNewStopsBeneathItOnceConfirmed`). The list and its choosing are pinned by nothing
yet, as the rest of the shell is.

### Requirement: A reading against Wikidata and TMDb says each step as it goes, and shows what it has found
While SiloAdmin reads a held container against Wikidata and TMDb, the console SHALL show the step the reading is
on and, for a step that asks a question of each of several items, how many of them are answered. The
differences found so far SHALL be shown as they are found, and a series' uncovered specials SHALL be
listed as unassigned while their suggestions are read; no difference SHALL be taken until the reading
is over. A reading that fails SHALL say why, with what it found before it stopped. Closing a
container's differences SHALL stop its reading. While a draft's specials' suggestions are read, the
console SHALL show how many are read. SiloAdmin SHALL ask a step's questions of Wikidata, TMDb and
the silo several at once, and no more than six at once. When TMDb answers that too many are being asked, the
request SHALL be asked again after the wait TMDb names, at most three times, before the console says
what TMDb answered.

#### Scenario: a series whose specials are being suggested
- **WHEN** a held series, two of whose seasons and all of whose specials nothing covers, is read
  against Wikidata and TMDb
- **THEN** each step is said as it goes, each counted step counting from none to all of its items, and
  the specials are listed as unassigned while their suggestions are read

#### Scenario: TMDb asked too much at once
- **WHEN** TMDb answers a request twice that too many are being asked, naming a wait of no time,
  and then answers it
- **THEN** the request is asked three times and its answer read; a request TMDb refuses so four times
  is said to have been answered 429

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aComparisonSaysEachStepAsItGoesWithWhatItHasFound`);
`Tests/SiloAdminKitTests/TMDbClientTests.swift` (`tooManyAtOnceIsAskedAgainAfterTMDbsWait`). How
many questions are asked at once, and the sheets' showing it, are pinned by nothing yet.

### Requirement: A held container's tree is reviewed against Wikidata and TMDb as a walk, a container at a time
Opening a held container's differences SHALL start a walk rooted at it, whose first stop is the
container. Confirming a stop SHALL be the operator saying it is as it should be, so that the walk need not come
back to it before it is stored: it SHALL keep its chosen differences as the container's pending change, and
SHALL add as pending stops beneath it each container the library holds beneath it, and each new one,
in the order its children list them, whatever their ids: a series' seasons in Wikidata's order, a held
container's other children each at its place among its missing episodes, and a new container's in
its draft's order; a stop never read SHALL add them in the order its sequences hold them. A stop confirmed with nothing chosen and nothing placed in it SHALL be confirmed and unchanged. Pending stops
SHALL be opened in the tree's order, depth first; open on the first of them, the operator SHALL be
able to confirm it and open the next in one step, and Return SHALL go on to the next stop as that
step or Next does, but while a text field is being edited. Closing the walk SHALL say that it saves
the walk on this Mac. The walk SHALL take the console's window while it lasts, in place of what the
window shows, and closing it SHALL give the window back as it was. The console SHALL show the walk's tree as far as the
walk has found it, each stop with its state, which SHALL say what storing the walk would do: pending, not confirmed; or
confirmed, and then that storing creates its container, creates it only once a stop above it named
there is confirmed, edits it, or leaves it unchanged, as the store would find it. The operator SHALL
be able to open any stop of the walk, and a confirmed stop SHALL open with its choices and placements
as they were left. Any change to a confirmed stop's choices, a difference ticked or unticked, its
missing episodes grouped, ungrouped, titled or put into a container held beneath it, a special placed
in it or taken from it, an alternative drafted for it changed, or its draft shaped, SHALL make it pending again with its choices kept, and so
SHALL unconfirming it; a change to the missing episodes put into a held container SHALL make that
container's stop pending too. Confirming a stop again SHALL replace its pending change. When the walk's root is a
series, or is beneath one, the series' unassigned specials SHALL be shown beside every stop with their
suggestions. A special suggested for the open stop SHALL be marked as suggested there only on
something that ties it there: its title naming the stop, an entry of it, the story Wikidata titles an
entry a part of, or a container beneath it; or smddb filing it there. A series' own title, which any
of its specials may carry, SHALL tie nothing. A special SHALL be
placeable in the open stop, as an entry in a sequence of it at a position or as one of its extras, and
anywhere a draft's specials may be placed. A special SHALL be draggable onto the open stop's alternatives: onto
their heading, to draft an alternative playing it alone; onto an entry of a drafted alternative, to
play in its place; or between two of its entries, to be added there. Each of the stop's sequences, the first from
its children's heading, and each drafted alternative SHALL offer to be cloned into a drafted
alternative, a drafted alternative's entries SHALL be reordered by
dragging them, and a special SHALL be draggable onto the stop's extras by kind, and among its children, placed in
its primary sequence before the child it is dropped on or past the last: in a held stop listed there
and moved there as the operator would move it, one placed there already moved, and in a new stop at
that entry's position in its draft, listed there among its children. The operator SHALL be able to rename a stop's primary
sequence, the name kept as a sequence id and refused when another of its sequences has it; the
alternatives naming it and the specials placed in it SHALL be renamed with it, a new stop's draft
SHALL be shaped with it, and a held stop's SHALL be renamed by its edit when the walk is stored. When
the operator says, the primary sequence of each container beneath the stop the walk knows, those its
container lists and the stops beneath it at any depth, SHALL be renamed too, a held one not yet read
when its edit is made, and each SHALL refuse the name alone when another of its sequences has it. A placed special SHALL leave the unassigned specials and
become part of the pending change of the container it was placed in, and removing it from that change
SHALL return it. A stop SHALL show, pending or confirmed, the alternatives storing the walk would
leave its container with: those it holds or its draft has, then those the specials placed in it make,
each with its title and what it plays, in order, by title. What it shows SHALL be what storing creates. A stop never opened or left pending, and a special never placed, SHALL change nothing.

Nothing SHALL be stored until the operator stores the walk. Before storing, the console SHALL list
every creation, edit and artwork put the walk makes, in the order it will make them: the companion
series it makes at the top of the library; the edits that specials placed elsewhere make of containers
outside the walk, so that what the walk's edits refer to is there; each changed container's edit, in
the tree's order, each followed by the creation of the containers it names beneath it, since a
container is created beneath a parent only once the parent names it; and the artwork. An edit a
placement makes of a container that is a confirmed stop SHALL be part of that stop's edit. Storing
SHALL make them in that order and stop at the first refusal, saying what was stored and what was not,
and the walk SHALL keep what was not.

#### Scenario: a series confirmed with nothing chosen
- **WHEN** a held series holding three seasons, each holding serials, is confirmed with nothing chosen
- **THEN** the series is confirmed and unchanged, its three seasons are pending in Wikidata's order, and
  confirming the first season makes its serials pending ahead of the second season

#### Scenario: a special placed where it belongs
- **WHEN** one of a series' unassigned specials is placed as an entry of a season while the season's
  stop is open, and the walk is stored
- **THEN** the season's edit adds an entry carrying the special's references, and the special is no
  longer unassigned

#### Scenario: a special suggested where it aired
- **WHEN** a special is suggested for a season for when it aired alone, and another, titled as the
  making of a serial beneath the season, is suggested for the season too
- **THEN** only the second is marked as suggested there

#### Scenario: a stop opened again
- **WHEN** a confirmed season is opened again from the walk's tree, one more difference is chosen, and
  the season is confirmed again
- **THEN** its earlier choices are shown as they were left, and its pending change holds both
  differences

#### Scenario: a walk stored before its end
- **WHEN** a walk is stored with stops it never opened
- **THEN** only the confirmed stops' changes are stored

#### Scenario: a refusal part of the way through
- **WHEN** the silo refuses the second of a walk's three edits
- **THEN** the first is stored, the second and third are not, and the walk keeps the second and third

#### Scenario: a held series' seasons in Wikidata's order
- **WHEN** a held series' sequence holds its seasons out of Wikidata's order, and its stop is confirmed
- **THEN** its seasons are queued beneath it in Wikidata's order

#### Scenario: a confirmed stop changed
- **WHEN** a confirmed season's stop has a special placed in it
- **THEN** the stop is pending again with the special placed, and storing the walk stores nothing of
  it until it is confirmed again

#### Scenario: alternatives a placed special makes
- **WHEN** a serial's stop holding one alternative has one special placed as another version of its
  first episode and another as another version of the serial, before the stop is confirmed
- **THEN** the stop shows the alternative it holds, then one playing the first special in place of the
  first episode followed by the serial's other episodes, then one playing the second special alone,
  each marked as made by a placed special, and storing the walk makes those alternatives

#### Scenario: a primary sequence renamed
- **WHEN** a held serial's primary sequence, which a special is placed in, is renamed, and the walk is
  stored
- **THEN** the serial's edit renames the sequence, and the special's entry is in it

#### Scenario: a special dropped among a held stop's children
- **WHEN** a special is dropped on the third of a held serial's four parts at its stop, and another
  past the last
- **THEN** the first is listed among the serial's children before the third part, and the other last

#### Scenario: a ticked difference ticked again
- **WHEN** a difference a confirmed stop has ticked is ticked again
- **THEN** the stop stays confirmed

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`confirmingAStopQueuesTheContainersBeneathItInTheTreesOrder`,
`aStopsChildrenAreInTheOrderItsChildrenListThem`, `anyChangeToAConfirmedStopMakesItPendingAgain`,
`aSpecialPlacedAtAStopIsStoredInThatContainersEdit`, `aConfirmedStopOpenedAgainKeepsWhatWasChosen`,
`aWalkStoresOnlyWhatWasConfirmed`, `aWalksStoreStopsAtTheFirstRefusal`,
`anEditOfAConfirmedStopIsPartOfThatStopsEdit`, `aSpecialIsSuggestedHereOnlyWhenItsTitleTiesItThere`,
`aStopShowsTheAlternativesItsPlacedSpecialsMake`,
`aHeldStopsSequencesAreRenamedWhenStored`, `aNewStopsSequenceIsRenamedInItsDraft`,
`aStopsPrimarySequenceIsRenamedBeneathItAndGivenToItsGroups`,
`aRegroupedContainersPrimarySequenceIsItsParentsAndRenamedBeneathIt`,
`aNewStopShowsTheAlternativesItsPlacedSpecialsMake`,
`aSpecialDroppedAmongAStopsChildrenIsPlacedBeforeTheChild`). The walk's view is pinned by nothing yet, as the rest
of the shell is, but for what its alternatives read from a drop: `Tests/SiloAdminTests/AlternativesEditorTests.swift`
(`aDragIsReadBackFromItsText`).

### Requirement: A missing child chosen in a walk is a new container drafted from Wikidata, created when the walk is stored
A missing child chosen at a stop of a walk SHALL join the walk, when the stop is confirmed, as a new
stop beneath it: a draft from Wikidata, read as a draft from Wikidata reads it, with ids from smddb's
client, its content read from TMDb through the series above it.
It SHALL be drafted once, however many times the stop is confirmed, and the console SHALL take no
second confirm of a stop while one is under way. The walk's tree SHALL show it as new. Its fields and
references, and any artwork TMDb offers for it, SHALL be chosen to begin with, but those this Mac's
settings leave unticked. It SHALL be shaped as a
draft from Wikidata is shaped, its entries moved as a draft's are, each special the walk places among them
keeping after the entry it followed, and each container the shaping makes beneath it SHALL be a new stop; one
the shaping ungroups, or unticks, SHALL leave the walk, and the specials placed in it SHALL be
unassigned again; one ticked again SHALL be a new stop once the stop above it is confirmed again.
Specials SHALL be placeable in a new stop as in a held one, and a new stop SHALL show the specials
placed in it as a held stop does, each with how it was placed and a way to unassign it. A new stop
SHALL be made only once it, and every new stop above it, is confirmed; one beneath a pending new stop
SHALL be said to be waiting on it, and one not confirmed SHALL be left out of what is made above it.
Once made, storing the walk SHALL name it in its parent before the first child listed after it there that
the parent names, or last when none is, and SHALL create it through the create route,
with the containers beneath it in one creation, right after the edit of its parent that names it, since
the create route makes a container beneath a parent only once the parent names it. Unchoosing a missing
child and confirming its parent's stop again SHALL remove its new stop and every stop beneath it from
the walk, after the console says which, and the specials placed in them SHALL be unassigned again.

#### Scenario: a new stop's entry moved
- **WHEN** a new season's first episode is moved last, with a special placed after it, and the walk is
  stored
- **THEN** the season is made with the episode last and the special after it

#### Scenario: a season Wikidata has that the library lacks
- **WHEN** a missing season is chosen at a held series' stop, and the stop is confirmed
- **THEN** the season is a new stop beneath the series, titled as Wikidata titles it, with Wikidata's
  year and references chosen

#### Scenario: a stop confirmed twice at once
- **WHEN** a missing season is chosen at a held series' stop, and the stop is confirmed twice before
  either confirm has finished
- **THEN** the season is one new stop beneath the series

#### Scenario: a special placed in a new season
- **WHEN** a special is placed as an entry of a new season, and the walk is stored
- **THEN** the season is created holding the entry, after the series' edit that names the season

#### Scenario: a special placed as an extra of a new serial
- **WHEN** a special is placed as an extra of a serial a new season's episodes were grouped into, while
  the serial's stop is open
- **THEN** the serial's stop shows the special among those placed there, as an extra of the serial, and
  unassigning it there returns it to the unassigned specials

#### Scenario: a new season regrouped
- **WHEN** a new season's episodes are regrouped into two serials
- **THEN** each serial is a new stop beneath the season

#### Scenario: a new season's serial ungrouped
- **WHEN** a serial a new season's episodes were grouped into, with a special placed in it, is
  ungrouped
- **THEN** the serial's stop leaves the walk, and the special is unassigned again

#### Scenario: a new season's serial unticked
- **WHEN** a serial a new season's episodes were grouped into, with a special placed in it, is
  unticked, and later ticked again and the season confirmed again
- **THEN** the serial's stop leaves the walk and the special is unassigned again, and once ticked again
  the serial is a stop beneath the season once more

#### Scenario: a new season unchosen
- **WHEN** a missing season chosen earlier is unchosen, and the series' stop is confirmed again
- **THEN** the season's stop and its serials' stops leave the walk, and a special placed in one of them
  is unassigned again

#### Scenario: a season Wikidata puts between two the library holds
- **WHEN** a held series holds Wikidata's first and third seasons, the second is chosen, its stop and the
  series' are confirmed, and the walk is stored
- **THEN** the second season is queued between the two, and the series' edit names it between them

#### Scenario: a new season's serial not confirmed
- **WHEN** a new season's episodes are regrouped into two serials, the season and one serial are
  confirmed, and the walk is stored
- **THEN** the season is made with the confirmed serial and without the other

#### Scenario: a new season not confirmed
- **WHEN** a new season's serial is confirmed and the season is not
- **THEN** the serial's stop says it is created once the season is confirmed

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`aMissingSeasonChosenInAWalkIsANewStop`,
`aStopConfirmedTwiceAtOnceDraftsItsSeasonsOnce`, `aSpecialPlacedInANewSeasonIsCreatedWithIt`,
`aNewSeasonsSerialsAreStopsBeneathIt`, `aGroupUngroupedInANewStopLeavesTheWalk`,
`aGroupLeftOutOfANewStopLeavesTheWalkUntilTickedAgain`,
`unchoosingAMissingSeasonRemovesItsStops`, `aStopsChildrenAreInTheOrderItsChildrenListThem`,
`aNewStopsEntryMovedIsStoredWhereItWasMovedWithWhatFollowedIt`). The walk's view is pinned by nothing
yet, as the rest of the shell is, but for what a moved child reads from a drop:
`Tests/SiloAdminTests/GroupingSuggestionTests.swift` (`aChildDraggedIsReadBackFromItsText`).

### Requirement: A held season carrying no Wikidata id matches nothing until the operator says which it is
A season beneath a series that carries a `wikidata` reference, and that carries none itself, SHALL
match nothing at Wikidata: its stop SHALL say so, and SHALL list the series' seasons at Wikidata for
the operator to say which it is, the one suggested chosen to begin with. The season SHALL be suggested
to be the one Wikidata labels as its title is, else the one whose number its title gives, as
`Season 13` or `Series 13` gives 13. Until the operator says which,
nothing SHALL be read against the season, and a container beneath it SHALL be read through nothing and
say why. Once the operator says which, the season, and every stop beneath it, SHALL be read again as
that season, its stop pending again, and the season's Wikidata id SHALL be offered and chosen. The operator
SHALL be able to say it is unmatched again. A series' stop SHALL list, among its children, each of
Wikidata's seasons the library holds beneath it, by its `wikidata` reference or as the season suggested for a
held season carrying none, saying which; such a season SHALL be a stop of the walk whatever is chosen,
SHALL NOT be choosable, and SHALL NOT be offered as missing. An item carrying no `wikidata` reference
SHALL be matched to the episode for which Wikidata holds one of its other ids, and SHALL NOT be listed
as held only or its episode as missing; it SHALL be offered Wikidata's id. Once the operator says
which season a held one is, the series' stop SHALL list that season as held by it, as they said, and
a season it was only suggested to be, when they said another, SHALL be listed as missing again, without
the series being read again; a season said to be held SHALL NOT be drafted.

#### Scenario: a season imported without Wikidata's id
- **WHEN** a series holds a season titled with its number and no Wikidata id, holding one of
  Wikidata's two serials for that season
- **THEN** the series' stop lists Wikidata's season as perhaps the held one, offering it as missing
  nowhere, and the season's stop says it matches nothing at Wikidata, suggesting Wikidata's season of
  that number

#### Scenario: the operator says it is another season
- **WHEN** the operator says the season is Wikidata's next season, not the one suggested
- **THEN** the series' stop lists the next season as held by it, and the one suggested as missing

#### Scenario: the operator says which season it is
- **WHEN** the operator says the season is Wikidata's season of that number
- **THEN** the season's stop offers Wikidata's id for it, chosen, and lists the other serial's episodes
  as missing, and the serial's stop offers Wikidata's ids for the parts that carry only TheTVDB's, and
  TheTVDB's ids for the parts that carry only Wikidata's

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aSeasonCarryingNoWikidataIdMatchesNothingUntilSaid`, `anUnmatchedSeasonIsSuggestedByItsTitleOrItsNumber`).
The stop's list of Wikidata's seasons is pinned by nothing yet, as the rest of the shell is.

### Requirement: Content kept longer than its provider's terms allow is offered to be read again, or removed
A held container's outline or artwork kind attributed to a provider whose terms limit how long its
content is kept, as TMDb's six months do, SHALL, once its attribution's `read` is older than that,
be listed among the container's differences whether or not the provider words it otherwise now: the
outline as the provider's overview read again, the same or changed, and the artwork kind as the image
the provider offers first for it now, each to be taken or left as any difference is. Taken, the
outline SHALL be stored with its attribution read today, and the image SHALL be put again with its
attribution read today. When the provider has no overview, or no image for the kind, now, the
difference SHALL say so, and taken it SHALL remove the outline with its attribution, or the kind's
artwork with its attribution, the walk's plan saying which it removes. Left, nothing SHALL change.

#### Scenario: an outline and a poster read again
- **WHEN** a held film's outline and poster were read from TMDb longer ago than TMDb's terms allow,
  TMDb still has both, and the operator takes both and stores the walk
- **THEN** the film's outline is TMDb's overview, and both attributions say they were read today

#### Scenario: an outline and a poster TMDb no longer has
- **WHEN** a held film's outline and poster were read from TMDb longer ago than TMDb's terms allow,
  TMDb now has neither, and the operator takes both and stores the walk
- **THEN** the plan says it removes the film's poster, which TMDb no longer has, and the film is left
  with no outline, no poster, and no attribution

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`contentKeptLongerThanTMDbsTermsAllowIsReadAgainOrRemoved`). The stop's rows for it are pinned by
nothing yet, as the rest of the shell is.

### Requirement: A walk drafts each episode as a container, a stop of its own
Wikidata's reading of a season or a serial SHALL draft each episode it holds as a container of type
`episode` beneath it, in Wikidata's order, holding one sequence `main` of one leaf `episode` of type
`episode`. The episode's container SHALL carry its label as its title, its publication date as its
`premiered`, its cast members as its cast, each person once with the characters they play, its
directors and then its screenwriters as its crew, each person once with the roles `Director` and
`Writer`, one who did both holding `Director` and then `Writer`, a `wikidata` reference and
each provider's id Wikidata holds for it, and for each participant a `wikidata` reference and the
other ids Wikidata holds for them. Its outline SHALL be TMDb's overview of the episode in the TMDb
season it is read through, matched by the TMDb episode id Wikidata holds, and attributed to `tmdb`
with that id and the day it was read; a reading SHALL go on without it when TMDb does not answer, the
episode has no TMDb id, or TMDb gives it no overview. Each episode SHALL be a stop of the walk, queued
when its parent is confirmed as every child is. A new episode's stop SHALL offer its outline, first
date, cast, crew and references, each chosen to begin with unless this Mac's settings leave it
unticked, and the episode SHALL be made with its
title whatever is left out. A missing episode chosen at a held stop SHALL be drafted so, its outline
read with the stop, titled with the operator's own title for it when it has one, and SHALL join the
walk as a new stop beneath the stop once the stop is confirmed; storing the walk SHALL name it in the
held container's edit after the episode Wikidata puts it after, once its own stop is confirmed, and
make it right after that edit. An episode container the library holds beneath a season or a serial
SHALL be matched by the ids it carries: neither missing nor out of order there, and offered its
references at its own stop. A held episode SHALL be read against Wikidata's item of its `wikidata`
reference, or, carrying none, as the episode of what it is beneath that carries another id it carries,
and then offered Wikidata's id. Its differences SHALL list each of its title, outline, first date, cast,
and directors and writers that its provider has a value for and its container lacks or holds
differently, its crew compared by the roles `Director` and `Writer` alone; a crew member's other jobs
SHALL NOT be offered for removal. Storing the walk SHALL edit a held
episode with each field chosen replaced by its provider's, its directors and writers replaced and each
crew member's other jobs kept, beside Wikidata's credit for that person when the two share a reference
and otherwise after Wikidata's crew, a member holding no role kept as they were, and the rest as the
library held them; an outline chosen SHALL be
attributed to the episode's TMDb id with the day it was read. With no TMDb token, every fact SHALL
still be offered. Renaming the primary sequences beneath a stop SHALL leave an episode's own sequence
as it is.

#### Scenario: a season's episodes drafted as containers
- **WHEN** a season Wikidata holds with three episodes is drafted, TMDb's season giving an overview of
  the first alone
- **THEN** the draft holds the season with three episode containers beneath it in Wikidata's order,
  each holding its episode and carrying its title, first date and references, and only the first an
  outline, TMDb's, attributed to the episode's TMDb id

#### Scenario: an episode's crew
- **WHEN** an episode Wikidata lists one director and one screenwriter for is drafted
- **THEN** its crew holds the director and then the screenwriter, with the roles `Director` and
  `Writer`, each carrying their Wikidata id

#### Scenario: a person who directed and wrote
- **WHEN** an episode Wikidata lists one person as both a director and a screenwriter for, and one actor
  as two characters, is drafted
- **THEN** its crew holds that person once, with the roles `Director` and then `Writer`, and its cast
  holds the actor once with both characters

#### Scenario: a held writer who also produced
- **WHEN** a held episode's crew holds a producer, and a writer who also produced carrying the Wikidata id
  of Wikidata's screenwriter, and its crew is taken
- **THEN** storing the walk gives it Wikidata's director, the writer with the roles `Writer` and then
  `Producer`, and the producer after them, and the episode compared again offers no crew

#### Scenario: a new episode with its fields left out
- **WHEN** a new episode's stop is confirmed with its outline, first date and cast unticked, and the
  walk is stored
- **THEN** the episode is made with its title and crew, and no outline, first date or cast

#### Scenario: a held episode's fields
- **WHEN** a held episode titled otherwise, with no first date and a producer in its crew, is walked,
  and every difference but its cast is taken
- **THEN** storing the walk gives it Wikidata's title and first date, Wikidata's directors and writers
  with the producer after them, and TMDb's outline attributed to the episode's TMDb id, and no cast

#### Scenario: a held episode carrying no Wikidata id
- **WHEN** a held episode carries only the TMDb id Wikidata holds for one of its season's episodes
- **THEN** it is read as that episode, and offered its Wikidata id

#### Scenario: a held season's episodes as stops
- **WHEN** a held season names episode containers for the first and third of Wikidata's episodes,
  lacks the second, which is chosen, and the season's stop and the second's are confirmed and the walk
  stored
- **THEN** nothing of the two is listed at the season, both are stops beneath it with the new one
  between them, and the season names the second's container between them, made with TMDb's outline
  of it

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`aSeasonsEpisodesAreDraftedAsContainers`,
`aPersonIsDraftedOnceWithEachOfTheirRoles`, `aHeldEpisodeIsOfferedEachFieldItsProviderHas`, `aHeldSeasonsEpisodesAreStopsBeneathIt`,
`aStopsPrimarySequenceIsRenamedBeneathItAndGivenToItsGroups`);
`Tests/SiloAdminKitTests/WikidataClientTests.swift` (`aSeasonIsReadAsItsEpisodesInOrder`).

### Requirement: A stop is confirmed with everything beneath it in one action
Every stop of a walk SHALL offer *Confirm and everything beneath* in the menu of its *Confirm* button, whose
own action is *Confirm*, or *Unconfirm* once the stop is confirmed. It SHALL confirm the
stop with its ticks, then read each stop beneath it, with the progress a reading shows, and confirm each
with the ticks it holds: those the operator set at the stop, and otherwise
the defaults, nothing at a held stop and at a new one everything but what this Mac's settings leave
unticked. A missing child SHALL be drafted
beneath a stop only when it is ticked, so the stops confirmed are those its ticks reach. It SHALL place
no special. A stop it confirmed without the operator opening it SHALL be marked *confirmed from above* in
the sidebar until the operator opens it. A stop beneath that cannot be read SHALL be left pending with
its reason, and the rest confirmed. Storing the walk SHALL list everything the action took, as it lists
everything else, before storing any of it.

#### Scenario: a new season and its episodes
- **WHEN** a missing season is chosen at a held series' stop, and the season's new stop is confirmed with
  everything beneath
- **THEN** each of its episodes is confirmed and marked *confirmed from above*, and storing the walk
  makes the season, then each episode with its title, first date, cast and crew, and its outline
  attributed to the episode's TMDb id with the date it was read

#### Scenario: a held season with nothing ticked
- **WHEN** a held season with nothing ticked, at it or at any of its episodes, is confirmed with
  everything beneath
- **THEN** each of its episodes is confirmed with nothing taken, and storing the walk stores nothing for
  them

#### Scenario: an episode opened first keeps its own ticks
- **WHEN** one of a held season's episodes has its premiered ticked at its own stop, and the season is
  confirmed with everything beneath
- **THEN** storing the walk sets that episode's first date, and leaves every other episode's as the
  library held it

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`aNewSeasonConfirmedWithEverythingBeneath`,
`aHeldSeasonConfirmedWithNothingTickedStoresNothing`, `anEpisodesOwnTicksStandBeneathItsSeason`).
The sidebar's *confirmed from above* is pinned by nothing yet, as the rest of the shell is.

### Requirement: A special placed among a season's episodes is an episode container
A special placed in the run of a season or serial whose episodes are containers SHALL be an episode
container of its own where it was placed, holding its one episode, with its title, first date, cast,
crew and references Wikidata's, made after the edit of the container it was placed in. A season or
serial holding an episode as an entry of its own SHALL take a special placed in it as an entry of its
own. A special placed as a version of an episode SHALL be an alternative of that episode's container,
in a sequence of the container's own, whether it was placed at the episode's stop or at its season's.

#### Scenario: a special among a season's episodes
- **WHEN** a special is placed between a held season's first and second episode containers, and the
  season's stop confirmed
- **THEN** storing the walk names a new episode container there in the season's edit, and makes it,
  with the special's title, first date, cast and references, holding its episode

#### Scenario: a special as a version of one episode
- **WHEN** a special is placed at an episode's stop as a version of the episode, and the stop confirmed
- **THEN** storing the walk adds to the episode's container a sequence holding the special and an
  alternative naming it, and the season's sequences are unchanged

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aSpecialAmongASeasonsEpisodesIsAnEpisodeContainer`, `aSpecialAsAVersionIsAnAlternativeOfTheEpisode`).

### Requirement: This Mac's settings say what a new container is ticked with to begin with
SiloAdmin's Settings window SHALL list the fields a new container in a walk may be offered, Wikidata's
year, first date, cast, directors and writers, and references to providers other than Wikidata, and
TMDb's outline and each kind of its artwork, each ticked to begin with, and SHALL let the operator
untick any of them. The settings SHALL be kept on this Mac for every silo. A new stop SHALL be ticked
with every field it is offered but those the settings leave unticked, whenever it joins a walk, a walk
kept on this Mac included; a stop made before the settings changed SHALL keep its ticks. A new
container's Wikidata reference, which the library knows the item by, SHALL be ticked whatever the
settings say, and a held stop SHALL be ticked with nothing to begin with, as before. A field left
unticked SHALL still be offered at each stop, to be ticked there.

#### Scenario: a film's outline left unticked
- **WHEN** the settings leave the outline and other providers' references unticked, and a film whose
  item holds a TMDb id is drafted
- **THEN** the film's stop offers its outline and its TMDb reference, neither ticked, and its Wikidata
  reference ticked

#### Scenario: the settings changed during a walk
- **WHEN** the settings come to leave references unticked during the walk of a drafted series, and the
  series' stop is then confirmed
- **THEN** each season's new stop offers its TMDb reference unticked, and its Wikidata reference ticked

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`aNewStopIsTickedAsThisMacsDefaultsSay`).
The Settings window is pinned by nothing yet, as the rest of the shell is.

### Requirement: A walk's store is handed to the silo whole, under a key kept with the walk
Storing a walk SHALL send the silo one store of the steps the walk's list says, in its order, under a
key the console chooses and keeps with the walk before the store is sent, after putting each image the
store puts that the silo does not already hold. Each edit SHALL be a document on the base its stop, or
the list, read: a placement's edit of a container that is not a stop, the refs declined in a series and
a drafted record's naming in the collection holding it SHALL be read when the list is made, and every
edit the walk makes of one container SHALL be one step. A walk with a key SHALL ask after its store,
and SHALL NOT send it again, until the silo says the store is made or refused: a store made SHALL mark
every step of the walk stored, and a store refused SHALL mark the steps before the one refused stored,
keep the rest, and free the key, so that the walk's next store is sent under a new one. An edit of a
container an earlier step of the store makes SHALL be sent with an empty base, to be made on what that
step made.

#### Scenario: a store whose answer never arrived
- **WHEN** a walk's store is sent and its answer is lost, and the operator stores the walk again
- **THEN** the console asks after the walk's key rather than sending the store again, and each step is
  made once

#### Scenario: a placement in a container that is not a stop
- **WHEN** a special is placed in a container the walk does not visit, and the walk is stored
- **THEN** the store edits that container with the special placed, on the base the list read

#### Scenario: a store refused part of the way through, stored again
- **WHEN** a walk's store of three steps is refused at its second, and the operator stores the walk
  again once the refusal is answered
- **THEN** the second store is sent under a new key with the second and third steps alone

#### Scenario: specials declined in a series the walk makes
- **WHEN** a walk makes a series and declines one of its specials, and the walk is stored
- **THEN** the store makes the series, and then edits it with an empty base to decline the special

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`aStoreWhoseAnswerNeverArrivedIsAskedAfter`,
`aSpecialIsPlacedInACompanionSeriesTheLibraryHolds`, `aWalksStoreStopsAtTheFirstRefusal`,
`aRecordTheLibraryLacksIsWalkedFromADraft`).

### Requirement: Only a container with children is disclosed in the tree
In a library's tree the console SHALL offer to disclose a container only when it has children: as the
container's own reading says once it has been read, and as its summary's `hasChildren` says before. A
container whose silo does not say SHALL be offered until it is read.

#### Scenario: an episode not yet read
- **WHEN** the operator discloses a season whose episodes' summaries say they have no children
- **THEN** each episode is shown with nothing to disclose, before any of them is read

Pinned by: nothing yet.

### Requirement: A container made of a placed special is a stop of the walk
A special placed as an entry of a season, a serial, or a series that has no season, held or Wikidata's,
SHALL be made as an episode container of its own there, unless that container holds an episode as an
entry of its own already. A series of the operator's own SHALL hold it as an entry.

Confirming a stop SHALL add each container the specials placed in it make beneath it, an episode's or one
the operator placed as a container of its own, to the walk as a new stop, in the order the stop's
children list them, offered and shaped as any new stop is. Storing the walk SHALL make it as its stop
leaves it, and name it in the container it is beneath, only once its stop is confirmed. One whose special
is no longer placed there SHALL leave the walk once the stop it was beneath is confirmed again, the
specials placed in it unassigned. Specials placed in one new container SHALL be stored in the order its
children list them.

An episode container so added SHALL be drafted with the outline and the stills TMDb holds for the episode
TMDb's id for the special names, found in whichever season of the series TMDb lists it, attributed to
TMDb. One TMDb does not list, or cannot be asked of, SHALL be added with Wikidata's facts alone.

A walk kept with a stop confirmed before such containers were stops SHALL be read with that stop pending
again, so that confirming it adds them, unless a store of it was sent or made in part.

#### Scenario: a series with no season
- **WHEN** four specials of a drafted series with no season are placed in it, the series is confirmed, and
  one special is then taken back and the series confirmed again
- **THEN** each placed special's container is a pending stop beneath the series, and the one taken back has
  left the walk

#### Scenario: one left pending
- **WHEN** two of three such stops are confirmed, one with its first date left out, and the walk is stored
- **THEN** the series holds those two as episode containers, the one without its date, and the third is not
  made

#### Scenario: an episode TMDb lists
- **WHEN** a season-less series' specials are placed in it and confirmed, TMDb listing one among its
  specials, one with a still in its first season, and one in neither
- **THEN** the first two are offered TMDb's outline, the second its still too, and the third neither

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aSeasonlessSeriesSpecialsPlacedInItAreStopsOfTheWalk`,
`aSpecialAmongASeasonsEpisodesIsAnEpisodeContainer`, `aHeldSeriesSpecialsAreTakenIntoEveryPlacement`,
`aPlacedSpecialsEpisodeHasTmdbsOutlineAndStills`, `aSpecialPlacedBeneathTheSeriesIsReadThroughIt`,
`aPlacedSpecialMovedTakesItsStopWithIt`).

### Requirement: The tree shows a container as it was last read
A library's tree SHALL show each container, beneath its parent or at the library's top, as its latest
reading says it, whether that was its own or its list's. The console SHALL read a container again once an
edit of it is stored, and the containers of a library it has read already once a walk of that library is
stored.

#### Scenario: an episode renamed
- **WHEN** an episode beneath an open season is stored under a new title
- **THEN** the tree shows the new title beneath the season without waiting for the console to refresh

Pinned by: `Tests/SiloAdminTests/ConsoleModelTests.swift` (`aStoredNameIsShownInTheTreeAtOnce`).
The reading again after a walk's store is pinned by nothing yet.

### Requirement: The console lists a silo's nodes, and approves and revokes them
A with-access silo's detail SHALL have a Nodes section listing every node the silo knows, those
waiting on the operator first and then by name, each with its name, its platform, its state, what it
is granted, what it asks for beyond that, and when it was last seen. A node SHALL be waiting on the
operator when it is pending, or approved and asking for a permission it is not granted. A waiting
node, and a revoked one, SHALL be offered Approve, which grants what it asks for. A pending node
SHALL be offered Turn Down and an approved one Revoke, each of which revokes the node, so a request
turned down is one the node cannot use until the operator approves it. Both SHALL be asked with the passkey this Mac holds, and the list SHALL be read again after each, and
at the console's cadence while the silo is selected, so that a node that registers elsewhere arrives
without the operator asking. The section's title SHALL count the nodes waiting on the operator as
last read, so a request is noticed without opening the section.

#### Scenario: a producer's request is granted
- **WHEN** a silo knows a pending node asking for `ingest` and an approved node granted `encode`, and
  the operator approves the pending node
- **THEN** the pending node is listed first, waiting, asking for `ingest`, and the section's title
  counts one; the approval is sent for that node with the held passkey, and once the list is read
  again it is granted `ingest` and nothing is waiting

#### Scenario: a request turned down
- **WHEN** the operator turns down a pending node's request
- **THEN** the revoke is sent for that node with the held passkey, and once the list is read again
  the node is revoked, no longer waiting, and offered Approve

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`aSilosNodesAreListedAndDecidedFromTheConsole`).

### Requirement: The form offers an output's default audio
The draft's form SHALL offer, on each output, whether its default audio track is the source's or the best one,
writing `defaultAudio="best"` for the second and no attribute for the first. The change SHALL be spliced into the
draft's text as the form's other changes are.

#### Scenario: the best track chosen
- **WHEN** the operator chooses the best track on the output `<output container="mkv"/>`
- **THEN** the document's output reads `<output container="mkv" defaultAudio="best"/>`, and nothing else differs

Pinned by: `Tests/SiloKitTests/RulesetTextTests.swift` (`anOutputsDefaultAudioIsSplicedIn`), for the splice;
the form itself is pinned by nothing.
