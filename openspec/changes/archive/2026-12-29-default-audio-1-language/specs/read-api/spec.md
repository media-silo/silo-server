<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: The dry run takes the original language
A `ResolveRequest` MAY carry `originalLanguage`, read and refused as a binding's is, from which the dry run
SHALL derive each audio stream's `original` as applying the ruleset to a binding does.

#### Scenario: a dub resolved without a binding
- **WHEN** a spec with audio tagged `ja` and `en` is posted with `originalLanguage` `ja`, against a ruleset with
  a rule on `audio.original` `false`
- **THEN** the rule decides the second stream and not the first, and posted without the language it decides
  neither

Pinned by: `Tests/SiloTests/ServerTests.swift` (`theOriginalLanguageTellsADubFromAnOriginal`).
