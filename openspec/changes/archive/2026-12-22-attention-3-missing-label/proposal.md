<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# The console labels a missing container, and offers to forget it

## Why
Since attention-1-missing a library's walk keeps a container it no longer reaches as missing, and
the library's routes answer it with `missing`. The console showed it as any other, and offered to
edit a sidecar that is no longer there. This is the label from attention-3-console, taken ahead of
the rest of it so the console reads missing containers as soon as a silo keeps them. Proposal:
[0025-attention](../../../Proposals/Attention.md). Tracking issue: silo-server#260.

## What Changes
- The library's tree, and a container's children, label a missing container *Missing*; its detail
  says its reason, since when and its last path.
- A missing container offers to be forgotten, saying what goes with it, and offers no edit: not its
  form, its artwork, smddb's record or a review.

## Impact
- Modified: the console shows each library's containers.
