<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# A video encode may take two passes

## Why
A rule can aim a video at a bitrate but not measure it first, as HandBrake's multi-pass presets do, and the
options that look as if they would are ignored by `ffmpeg` for `libx265`. Proposal:
[0028-two-pass](../../../Proposals/TwoPass.md).

## What Changes
- A video's `<encode>` takes `passes="2"`, with a bitrate and `libx264` or `libx265`, and is refused otherwise.
- The recipe gives two argument lists, and the worker and `silo-ctl encode` run them in order as one encode.
- A job of two passes requires `two-pass`, which a node that can run them offers.
- The console's form offers two passes on an encode that can take them.

## Impact
- Modified: jobs, worker, silo-admin. Added to: rulesets, encoding, worker.
