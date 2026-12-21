<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# Proposals: 0024-permissions

Modified: 2026-12-21

# A node asks for what it may do

This proposes that a node, when it registers, asks for what it may do on the silo, and that the
operator's approval grants what it asked. There are two permissions: `encode`, which is what an
approved node may do today — claim jobs and report on them — and `ingest`, which is what a producer
does: register sources and the copies it holds, make bindings, apply rulesets to them, and make,
cancel, retry and place the jobs that follow. A producer on another machine then works with a token
of its own, which the operator can revoke, instead of the operator's passkey.

It builds on [Silo](Silo.md)'s *Nodes, discovery and approval*, whose vocabulary already says that
the ingestion tool registers as a node because it holds source files, and on
[Ingestion](Ingestion.md), whose producer routes it opens to such a node.

## The problem

**A producer needs the operator's passkey.** Registering a source, adding or removing its copies,
making a binding, applying a ruleset and making, cancelling, retrying and placing a job are all behind
the operator's token. A producer that runs on a machine other than the console's has to be given the
passkey, which can do everything the console can: change settings, rulesets, libraries and containers,
and approve nodes. A passkey copied to another machine is not revoked without replacing it everywhere.

**A node already asks to be let in, and is let in for one thing.** A node registers itself, waits
pending, and is given a token once the operator approves it. Revoking it is one state change. The
token passes the node gate only, which is the four routes an encoding node speaks. The record a
producer needs, so that the copies it holds have a holder, is the node record, so the producer
registers as a node already.

## The proposal

**A node asks for permissions when it registers.** A registration may name the permissions the node
asks for, `encode`, `ingest` or both. A registration that names none asks for `encode`, which is what
every node asks for today, so a node that knows nothing of permissions registers as before. A node's
record carries what it asked for, `requested`, and what it has been granted, `granted`.

**Approval grants what the node asked.** The operator sees what each node asks for beside it, and
approving the node grants it. A node that registers again asking for more keeps what it was granted
until the operator approves it again; one that asks for less loses at once what it no longer asks
for. A record from before permissions has `encode` for both, granted if it was approved.

**Each gate checks a permission.** The node gate admits the operator's token and the token of an
approved node granted `encode`. A new gate, the ingest gate, admits the operator's token and the token
of an approved node granted `ingest`. The ingest gate takes the producer's routes from the operator's
gate: registering a source, adding and removing its copies, making a binding, applying a ruleset,
and making, cancelling, retrying and placing a job. Everything else that was the operator's stays the
operator's: settings, rulesets and their trials, libraries, containers and artwork, stores, a
binding's own rules, discarding a recipe, and the nodes themselves.

**A node acts on the copies it holds.** A node granted `ingest` registers a source with a copy, adds a
copy and removes one only when the copy's holder is the node itself; a copy on another holder is
refused with 403. The operator's token is not limited.

**A node's jobs are not its own.** A node granted `ingest` may cancel, retry and place any job, not
only those from bindings it made. A household has few producers, and keeping who made each binding
would be bookkeeping for no protection the operator would miss.

## What stays the same

Registration, the approval poll that carries a token until it is used, revocation, and the hashes the
silo stores are as they are. One node has one token whatever it is granted. The read routes stay open.

## What comes next

SiloAdmin lists the silo's nodes with what each asks for and has been granted, and approves and
revokes them, which only `silo-ctl nodes` does today.
