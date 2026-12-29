<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# An entry's rules may name its default audio track

## Why
The best track is worked out from codecs and channels, and on some discs that is the wrong one. A person's
decision about an entry is made in its rules, which cannot say this. Proposal:
[0029-default-audio](../../../Proposals/DefaultAudio.md).

## What Changes
- A binding's or a container's rules may hold one `<default audio="n"/>`.
- The nearest layer's choice decides, ahead of the output's own.

## Impact
- Modified: rulesets. Added to: rulesets.
