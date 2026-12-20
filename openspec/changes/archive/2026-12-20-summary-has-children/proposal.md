<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# A summary says whether its container has children

## Why
SiloAdmin draws a library's tree from summaries, and a summary says nothing of what is beneath its
container, so every episode is shown with a disclosure triangle until it is read and found to hold
nothing. Proposal: [Containers](../../../Proposals/Containers.md), which gave a library's containers
their summaries.

## What Changes
- A `ContainerSummary` carries `hasChildren`, wherever one is served.
- The console offers to disclose only a container that has children, or whose silo does not say.

## Impact
- Added: a summary says whether its container has children; only a container with children is
  disclosed in the tree.
