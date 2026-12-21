<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# The console lists a silo's nodes, and approves and revokes them

## Why
A node, encoding or ingesting, waits pending until the operator approves it, and only `silo-ctl
nodes` can approve it today. A producer on another machine asks for `ingest`, and the operator should
see that request, and decide it, where the rest of the silo is run. Proposal:
[0024-permissions](../../../Proposals/Permissions.md), *What comes next*.

## What Changes
- A with-access silo's detail has a Nodes section listing every node the silo knows, with what each
  is granted and what it asks for beyond that.
- A node waiting on the operator is offered Approve; an approved node is offered Revoke.
- The section's title counts the nodes waiting on the operator.

## Impact
- Added: silo-admin's nodes section.
