<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# Proposals: 0026-authorship

Modified: 2026-12-23

# An outline the operator wrote says so, and is kept

This proposes that a library's sidecar records when an outline is the operator's own words, as it
already records when one is TMDb's, and that taking smddb's record of a container never replaces such
an outline. The record is an attribution to the provider `operator`. The sidecar's format does not
change.

It builds on [Attention](Attention.md), whose smddb section takes smddb's record for many containers
at once, and on the fix for
[silo-server#271](https://github.com/media-silo/silo-server/issues/271), which keeps an outline
attributed to a provider smddb cannot take from.

## The problem

**Taking smddb's record replaces an outline the operator wrote.** With #271 fixed, an outline
attributed to TMDb stays. One with no attribution becomes smddb's, or goes where smddb has none. For a
single container the draft shows it going. *Update All…* shows no difference before it stores, so an
outline somebody wrote is lost under a general warning.

**The console cannot tell whose an outline is.** An outline with no attribution is one of two things:
the operator's words, or smddb's, brought by an import or by taking a record. The first should be kept.
The second should be replaced when smddb corrects it. Both read the same in the sidecar.

**The console asks, and forgets the answer.** *My Own Words…* on an attributed outline has the operator
confirm that the text is their own. It then removes the attribution, which leaves the outline looking
like smddb's.

## What this is

**An outline the operator wrote is attributed to `operator`.** The attribution is
`<attribution subject="outline" provider="operator" value="operator" read="2026-12-23"/>`, its `read`
the day it was written. An alternative's outline is attributed in the same way. A sidecar's provider is
an open name, and the silo's validator checks an attribution's subject and not its provider, so
SmdKit and the validator take it as they are.

**The console makes the attribution where the operator writes.**

- An outline written or changed in the form or the text, when it is attributed to nobody, becomes the
  operator's. An outline of smddb's that they reword is theirs from then on.
- A TMDb outline that they reword stays TMDb's, as now, since a rewording is derived from it.
- *My Own Words…* makes the outline the operator's, rather than nobody's. It is offered on an
  outline with no attribution too, which is how one written before this is marked.
- *Not My Own…* on an outline of the operator's removes the attribution, so that smddb's may replace it.
- An outline removed takes its attribution with it, as now.

**Taking smddb's record keeps it.** The outline and its attribution stay, and every other field becomes
smddb's. *Update All…* leaves a container whole, saying why, in two cases: when the operator's outline is
all that differs, since there is nothing to take, and when smddb's record has dropped an alternative
whose outline is the operator's, since taking it would lose their words.

**It is still smddb's to be offered.** The operator may give their own words to smddb, so an outline
of theirs is contributed as it stands, and is a difference until smddb holds the same. This is where
it parts from TMDb's, which is never contributed and is never a difference. An entry for it in Pending
Actions is settled by proposing it, or by letting it go.

## Principles

- **What a person wrote is not replaced without them.**
- **Whose a text is, and whether smddb may take it, are two questions.** `Provider` answers them
  separately: `releasesContentAsCC0` becomes `mayGoToSmddb`, true of `wikidata` and `operator`; and
  taking a record asks whether the provider is `operator` or may not go to smddb.
- **Nothing is guessed.** An outline already in a library with no attribution stays so until the
  operator says it is theirs.

## What this looks like to the operator

They write an outline for a film. Months later smddb corrects the film's year, and they choose *Update
All…*. The film takes the year and keeps their outline. It is still listed as differing from smddb, by
the outline alone. They propose it, and once smddb has merged it and the clone is pulled, the entry
goes.

## What this asks of an implementation

One step, with its spec deltas in `openspec/changes/own-words`: the provider's two answers in SiloKit,
which the silo's digests and the console share; the attribution made in the form, the text and *My Own
Words…*; and taking a record and *Update All…* keeping it.

## Non-goals

- **Marking what is already there.** The console cannot know which outlines were written by hand, and
  a guess that is wrong stops smddb's corrections arriving.
- **Other fields.** A title or a year is a fact, which the library and smddb should agree on, and taking
  the record is how they come to.
- **Which operator wrote it.** A silo has one operator.

## Open questions

- **A silo older than this omits the outline from its digests,** as it omits any provider's it does not
  know to be CC0. Pending Actions then does not list such an outline as a difference until the silo is
  updated. Nothing is lost by it. This proposes to accept that.
- **Artwork from this Mac** is put with no attribution, which already means it is nobody else's, and
  smddb takes no artwork. This proposes to leave it so.
