<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: Whether an audio stream is in the original language is derived from its tag
An audio stream's `original` fact SHALL be whether the primary language of its tag is the primary language of
the binding's `originalLanguage`, and SHALL be absent when the stream has no language or the binding gives
none.

#### Scenario: an original and a dub
- **WHEN** a binding's original language is `ja` and its source has audio tagged `ja` and `en-US`
- **THEN** the first stream's `original` is true and the second's false

#### Scenario: a region that differs
- **WHEN** a binding's original language is `en` and a stream is tagged `en-GB`
- **THEN** the stream's `original` is true

#### Scenario: nothing to compare
- **WHEN** a stream has no language, or its binding no original language
- **THEN** its `original` is absent, and a rule testing `<when fact="audio.original" is="false"/>` does not hold

Pinned by: `Tests/SiloKitTests/BindingTests.swift` (`aStreamIsOriginalInTheLanguageItsTitleWasMadeIn`).
