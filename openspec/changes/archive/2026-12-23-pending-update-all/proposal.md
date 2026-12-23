<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# Pending Actions settles a section's entries together

## Why
Pending Actions settles one entry at a time, so an operator who has pulled smddb and wants its
corrections opens, reviews and stores a draft for each container that differs.
Proposal: [0025-attention](../../../Proposals/Attention.md).

## What Changes
- The smddb section offers *Update All…*, which takes smddb's record for every container that differs,
  once the operator confirms, and says what each came to.
- The disk section offers *Update All…* while a folder is not named as the layout names it, which opens
  laying the library out again. Forgetting a missing container stays one group at a time.
- The rules section offers none: making presentations again is a proposal of its own.

## Impact
- Modified: the console's Pending Actions section lists what each library needs.
