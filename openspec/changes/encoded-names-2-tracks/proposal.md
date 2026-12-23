<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# An output's tracks are named

## Why
A binding cannot name a track, so a commentary is `Stereo` in a player's menu, and a title copied from
the source can be false of a track that was encoded. Proposal:
[0027-encoded-names](../../../Proposals/EncodedNames.md).

## What Changes
- A binding names audio and subtitle streams, and the names are part of what it says.
- A claim carries a title for each of the output's tracks: the binding's name, the mapped feature's title,
  or a copied stream's own.
- The encode writes them, and removes the source's title from a stream it encodes that nothing names.

## Impact
- Modified: bindings. Added to: jobs, encoding, worker.
