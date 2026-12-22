<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# A container the walk no longer reaches is kept as missing

## Why
A container the walk no longer reaches is removed from the index with nothing said, and a row whose
path now holds another container's sidecar is never removed. Proposal:
[0025-attention](../../../Proposals/Attention.md). Tracking issue: silo-server#260.

## What Changes
- A walk judges a container missing by its id: `unreached` when the container above it is missing
  or its sidecar is there and nothing names it, and `gone` otherwise. A walk not applied judges
  nothing.
- A missing container's last reading is kept in a store in the state directory, outside the index.
- A container whose last path holds a sidecar naming another container is forgotten by the walk, as
  #259 forgets it at the read.
- A missing container found again is no longer missing.
- A missing container is read within its library and by id, with `missing`; the roots, children,
  lookup and search other clients browse leave it out unless asked with `missing=include`; its
  presentations answer 503.
- `DELETE /v1/libraries/{library}/missing/{id}` forgets a missing container and those missing
  beneath it.
- A walk's report counts `missing` and `found`, and each finding carries a `kind` and its `container`.

## Impact
- Modified: the index is derived state; scans re-parse only the sidecars that changed; the last walk
  of a library is read; a library's containers are read within the library.
- Added: a missing container is kept and read; a missing container is forgotten by the operator.
