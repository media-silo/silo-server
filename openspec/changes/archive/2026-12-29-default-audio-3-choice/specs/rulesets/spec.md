<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## MODIFIED Requirements

### Requirement: A container's rules are a layer written in the ruleset language
The version files a container's `<rules>` names, as [library](../library/spec.md) describes, SHALL
each hold one root `<rules>` element of rule elements — `<video>`, `<audio>` and `<subtitle>` — read
exactly as the rules of a ruleset are read, and at most one `<default>` element, and nothing else: an
`<output>` or any
other element SHALL be refused as not an element of a container's rules. A version is refused whole,
as a ruleset is, and its unnamed rules are named `#n` by their position among its rules. A version
file once written SHALL NOT be edited by the silo: a change is the next version. A container's layer
SHALL stand ahead of the layers of the containers above it.

#### Scenario: a container's rules read as a ruleset's
- **WHEN** a container's version in force holds `<video id="keep"><when fact="kind" ne="episode"/><copy/></video>`
- **THEN** it reads as one video rule named `keep`

#### Scenario: no outputs in a container's rules
- **WHEN** a container's version in force holds an `<output container="mp4"/>` element
- **THEN** it is refused, saying `<output>` is not an element of a container's rules

Pinned by: `Tests/SiloKitTests/LayerTests.swift` (`aLayersRulesAreReadAsARulesetsAndNothingElse`), `Tests/SiloTests/StackTests.swift` (`anApplicationResolvesThroughTheLineagesRulesInForce`).
`Tests/SiloKitTests/LayerTests.swift` (`aLayerMayNameOneDefaultAudioStream`), for a `<default>` element.

## ADDED Requirements

### Requirement: An entry's rules may name its default audio stream
A container's or a binding's rules MAY hold one `<default audio="n"/>`, `n` an audio stream of the source counted
from one as `audio.index` is. The `<default>` of the nearest layer that has one SHALL be the recipe's
`defaultAudio` for every output, whatever its role, language and score, and whether or not the output asks for its
best audio track. When the recipe drops that stream, or the source has no such stream, the recipe SHALL carry a
warning, `audio <n> is named the default, which this recipe drops` or `audio <n> is named the default, which the
source does not have`, and its default SHALL be chosen as if no layer named one. A second `<default>` SHALL be
refused with `the default audio is named twice`, an `audio` that is not a whole number of at least one as a value
the reader does not accept, and a `<default>` in a ruleset as not an element of a ruleset.

#### Scenario: a disc whose best mix is not its largest
- **WHEN** an output asks for its best audio track, which is audio 2, and the binding's rules hold
  `<default audio="1"/>`
- **THEN** the recipe's `defaultAudio` is 1

#### Scenario: the nearer layer wins
- **WHEN** a season's rules hold `<default audio="2"/>` and an episode's binding's `<default audio="1"/>`
- **THEN** the episode's recipe has the `defaultAudio` 1, and another episode's 2

#### Scenario: a stream the recipe drops
- **WHEN** a binding's rules name audio 3 the default, and the recipe for the `mobile` output drops audio 3
- **THEN** that recipe warns `audio 3 is named the default, which this recipe drops`, and its default is chosen as
  the output asks

#### Scenario: a ruleset cannot name one
- **WHEN** a ruleset's root holds `<default audio="1"/>`
- **THEN** it is refused with `<default> is not an element of a ruleset`

Pinned by: `Tests/SiloKitTests/LayerTests.swift` (`aLayerMayNameOneDefaultAudioStream`, `theNearestLayersDefaultIsTheRecipes`),
`Tests/SiloTests/StackTests.swift` (`aBindingsDefaultAudioIsAheadOfItsContainers`,
`aDefaultAudioNamedLaterLeavesThePresentationOutOfDate`).
