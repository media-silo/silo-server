<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# Proposals: 0030-declared-features

Modified: 2026-12-31

# Whoever ingests a disc may declare the features it brings

This proposes that a node granted `ingest` may declare a feature, a commentary or an isolated score, on
a container the library holds. It is the one change to a container a producer may make. It amends
[Permissions](Permissions.md), which kept every change to a container for the operator's token.

## The problem

**What an entry is and what a disc has on it are learnt at different times.** A container is made from
what is known of the title: its name, its year, its episodes. That an episode has a commentary is not
known of the title. It is known of a disc, and the first to know it is whoever has ripped that disc,
played the track, and is saying which entry the file is.

**They cannot say it.** A binding's feature map names features the container already has. Declaring one is
an edit of the container's own fields, which is the operator's. So a person assigning an episode with a
commentary on audio 2 and its captions on subtitle 3 stops, opens the console, finds the episode, adds a
feature, and begins again; or assigns it without, and the library never says the commentary is there.

**A binding cannot carry it either.** It holds a copy of its container's document, and applying a ruleset
reads the features from that copy. But a container the library already holds keeps its own fields when a
file is placed, so a feature only the copy has would be a track mapped to nothing, which refuses the
placement.

## The proposal

**A route that adds a feature.** `POST /v1/libraries/{library}/containers/{id}/features` takes a type,
`commentary` or `isolatedMusic`, and optionally a title. It is behind the ingest gate. The silo gives the
feature its id, the first of `commentary1`, `commentary2` and on that is free, or of `music1` and on, and
answers the feature, whose id the binding's feature map then names.

**It adds, and does nothing else.** It cannot rename a feature, remove one, or touch any other field. The
whole edit stays the operator's, because a document sent whole can say anything.

**Sent again, it is answered as the first was.** A feature of the same type and title is the same feature
([Repeats](Repeats.md)). A second commentary is told from the first by its title, which is also how a
person tells them apart.

## What this is not

- **Permission for a node to edit containers.** Making entries, retitling them and filing them are said
  of the title, and stay where the title is worked on.
- **What a track is for.** An encode's rules test `audio.role`, which a feature is one way to say and the
  source's own marks are another. A feature records in the library that an entry has a commentary; no
  rule needs one for that. A subtitle has no role a rule can test, with a feature or without. Whether it
  should, and whether a source should be able to mark isolated music, are questions about facts and are
  left for a proposal of their own.
- **A difference hidden from smddb.** A feature declared here is a difference from smddb's record as one
  the operator added would be, and the operator may propose it there.

## What this asks of an implementation

One pull request, with the spec change `declared-features`. The write is the container edit's own, made in
one turn of the library with the read it is based on, so that no edit comes between them and two
declarations cannot take one id. The answer is given once the index has it.

Tests: a feature declared with a producer's token and read back; sent again; a second of a type; the
sidecar's other fields and its presentations unchanged; a node granted only `encode`, and nobody, refused;
a type the route does not take; a container the library does not hold; and the container's edit still
refused to a producer.
