<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# An output's default audio track is the best one

## Why
The encode carries over the source's `default` flag, which is often on a lesser mix, and no rule can move it
to a stream that is copied. Proposal: [0029-default-audio](../../../Proposals/DefaultAudio.md).

## What Changes
- An output takes `defaultAudio="best"`.
- The resolver chooses among the main streams it keeps, in the original language first, by codec and channels.
- The recipe records the choice, the encode sets the flag, and the result says whether it is there.
- A placed presentation whose default would be another stream is out of date.
- The console's form offers the choice on an output.

## Impact
- Added to: rulesets, recipes, encoding, worker, silo-admin.
