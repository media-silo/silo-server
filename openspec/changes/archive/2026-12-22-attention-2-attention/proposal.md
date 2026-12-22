<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# What a library needs is counted and paged, and its containers are digested

## Why
The console can list what a library needs only by reading its last walk whole, and can compare a
library with smddb only by reading every container. Proposal:
[0025-attention](../../../Proposals/Attention.md). Tracking issue: silo-server#260.

## What Changes
- `GET /v1/libraries/{library}/attention` answers the count of each kind of entry the silo knows —
  missing containers, findings by kind, out-of-date presentations and those still to be checked —
  and the missing containers and findings a page at a time, each grouped by the highest container
  it is under.
- `GET /v1/libraries/{library}/digests` answers each container the library holds with the digest of
  its own document as SmdKit writes it, less the fields smddb never takes, which it names, a page at
  a time.

## Impact
- Added: a library's attention is counted and paged; a library's containers are digested.
