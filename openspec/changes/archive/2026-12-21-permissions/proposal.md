<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# A node asks for what it may do

## Why
A producer on another machine needs the operator's passkey to register sources, make bindings and
jobs, and place them, and the passkey can do everything. A node already asks to be let in and is
given a token the operator can revoke; this lets it ask for the producer's routes too. Proposal:
[0024-permissions](../../../Proposals/Permissions.md).

## What Changes
- A registration names the permissions the node asks for, `encode` and `ingest`; none asks for `encode`.
- A node record carries `requested` and `granted`; approval grants what was requested.
- The node gate admits a node granted `encode`.
- A new ingest gate, admitting the operator and a node granted `ingest`, takes over registering
  sources and their copies, making bindings, applying rulesets, and making, cancelling, retrying and
  placing jobs.
- A node's token acts only on copies the node holds, and makes no trial job.
- `silo-ctl nodes list` shows what each node is granted and asks for.

## Impact
- Added: node-discovery's permissions and the ingest gate.
- Modified: node registration, the node gate and `silo-ctl nodes`; source registration and copies;
  making a binding; applying a ruleset; the job routes' gates and making a job.
