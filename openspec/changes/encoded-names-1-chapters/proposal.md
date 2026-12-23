<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# An output has its binding's chapters, named

## Why
A binding's chapter names reach the sidecar and not the file, and an output cut from a source or joined
from several has no chapters at all. Proposal: [0027-encoded-names](../../../Proposals/EncodedNames.md).

## What Changes
- The joined media has chapters: its segments', moved to where each falls, numbered from one.
- A binding naming a chapter that is not there, twice, or with an empty name is refused.
- A claim carries the output's chapters, and the encode writes them.
- The result says whether the names arrived; names never fail a job.

## Impact
- Modified: encoding, bindings. Added to: jobs, worker.
