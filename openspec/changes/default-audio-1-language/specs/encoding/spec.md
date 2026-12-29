<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: silo-ctl encode takes the original language
`silo-ctl encode` SHALL take an optional `--original-language`, a tag in the form a binding's is, and derive
each audio stream's `original` from it. A tag that is not canonical SHALL be refused before the input is read.

#### Scenario: a dub at the command line
- **WHEN** the command runs with `--original-language ja` on a file with audio tagged `ja` and `en`
- **THEN** the first stream's `original` is true and the second's false

Pinned by: nothing yet.
