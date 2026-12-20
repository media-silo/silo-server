<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# A stored walk is finished with

## Why
A walk's store counted its images and its steps apart, so its progress filled and went back to nothing,
and never said the last step was made. Once stored, the walk still offered to be closed and saved, which
kept again a walk the silo had stored, or to be discarded. Proposal:
[Stores](../../../Proposals/Stores.md).

## What Changes
- A store's images and steps are one count, which ends full.
- A stored walk offers Done, which closes it and leaves no copy on this Mac; with stops still pending, it
  offers to keep the walk for them too.

## Impact
- Modified: a walk is kept on this Mac until it is stored or discarded; a walk's store says each step as
  it goes.
