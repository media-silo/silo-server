<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# A container's children are served in its own order

## Why
A container's children were served by title, so a season's episodes were listed alphabetically, in the
console's tree among other places, and not as the season orders them. Proposal:
[Containers](../../../Proposals/Containers.md).

## What Changes
- A container's `children` are in the order its sequences and then its extras name them.

## Impact
- Added: a container's children are served in its own order.
