<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# An outline the operator wrote says so, and is kept

## Why
An outline with no attribution may be the operator's words or smddb's, and nothing tells them apart, so
taking smddb's record replaces what the operator wrote.
Proposal: [0026-authorship](../../../Proposals/Authorship.md).

## What Changes
- An outline the operator writes, or says is their own, is attributed to `operator`.
- Taking smddb's record keeps such an outline, and *Update All…* leaves a container whose taking would
  settle nothing, or lose one.
- Such an outline is still a difference from smddb's record, in the silo's digests and the console, and
  is contributed as it stands.

## Impact
- Modified: a sidecar may attribute a field; a library's containers are digested; a container's own
  fields are edited in a form; the console reads smddb from a clone; a library's container is proposed
  to smddb; the console's Pending Actions section lists what each library needs.
