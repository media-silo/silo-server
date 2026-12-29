<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: The form offers an output's default audio
The draft's form SHALL offer, on each output, whether its default audio track is the source's or the best one,
writing `defaultAudio="best"` for the second and no attribute for the first. The change SHALL be spliced into the
draft's text as the form's other changes are.

#### Scenario: the best track chosen
- **WHEN** the operator chooses the best track on the output `<output container="mkv"/>`
- **THEN** the document's output reads `<output container="mkv" defaultAudio="best"/>`, and nothing else differs

Pinned by: `Tests/SiloKitTests/RulesetTextTests.swift` (`anOutputsDefaultAudioIsSplicedIn`), for the splice;
the form itself is pinned by nothing.
