<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# Compare opens smddb's record, and Pending Actions keeps its sections open

## Why
In Pending Actions, *Compare…* on a container that differs from smddb only showed it in the library,
a click short of the draft that settles it; and every section closed again whenever the pane was
drawn anew, so an operator working down a library's disk section opened it again each time.
Proposal: [0025-attention](../../../Proposals/Attention.md). Tracking issue: silo-server#260.

## What Changes
- *Compare…* opens smddb's record as an edit draft, as the container's *Take smddb's Record* does.
- Each library's sections are open or closed as the operator left them, kept between launches.

## Impact
- Modified: the console's Pending Actions section lists what each library needs.
