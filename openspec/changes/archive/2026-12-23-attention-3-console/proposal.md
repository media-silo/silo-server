<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# The console lists what each library needs, and labels a missing container

## Why
The console says a library's out-of-date presentations in one place, its standing against smddb only
on each container, and its walk's findings only on the container they are about. Proposal:
[0025-attention](../../../Proposals/Attention.md). Tracking issue: silo-server#260.

## What Changes
- The Out of Date section becomes Pending Actions, and lists, for each library, three sections:
  rules, smddb and disk, each entry grouped by container and with the action that settles it.
- The console compares a library with smddb by digest, and reads in full only the containers whose
  digests differ; a field smddb never takes is no difference.

## Impact
- Renamed and modified: the console shows a library's out-of-date presentations.
- Modified: the console reads smddb from a clone; a library's containers are digested, each with its
  title and parent. The label of a missing container went ahead in
  attention-3-missing-label.
