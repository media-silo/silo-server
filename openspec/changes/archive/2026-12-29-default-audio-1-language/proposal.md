<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# A binding says its title's original language

## Why
Stream languages are known, but not which of them a title was made in, so a rule cannot tell an original from
a dub without naming a language. Proposal: [0029-default-audio](../../../Proposals/DefaultAudio.md).

## What Changes
- A binding takes `originalLanguage`, which is part of what it says.
- A rule can test `audio.original`, absent when the stream's language or the title's is unknown.
- The dry run and `silo-ctl encode` take the original language too.

## Impact
- Modified: rulesets, bindings. Added to: bindings, recipes, read-api, encoding.
