<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# Taking smddb's record keeps what smddb never takes

## Why
Taking smddb's record of a container replaced its outline even where the library's sidecar attributes
it to TMDb, whose content smddb never holds, so correcting a year lost the outline.
Proposal: [0025-attention](../../../Proposals/Attention.md). Tracking issue: silo-server#271.

## What Changes
- Taking smddb's record keeps each field attributed to a provider whose content is not CC0, with its
  attribution.
- The Libraries browser compares a container with smddb by digest, as Pending Actions does, so that
  such a field is no difference in either.

## Impact
- Modified: the console reads smddb from a clone; a container is imported from smddb; the console's
  Pending Actions section lists what each library needs.
