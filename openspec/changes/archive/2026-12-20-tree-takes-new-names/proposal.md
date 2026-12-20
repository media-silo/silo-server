<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# The tree shows a container's new name once it is stored

## Why
A library's tree names each container as its parent's reading, or the library's list, gave it. Storing a
container read that container alone, so a renamed episode kept its old name in the tree until the console
next refreshed. Proposal: [Containers](../../../Proposals/Containers.md).

## What Changes
- A container read again is shown in the tree as that reading says it.
- The containers of a library already read are read again once a walk of it is stored.

## Impact
- Added: the tree shows a container as it was last read.
