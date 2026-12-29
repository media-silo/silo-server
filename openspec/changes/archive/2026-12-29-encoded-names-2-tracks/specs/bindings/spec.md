<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## MODIFIED Requirements

### Requirement: A binding says what one entry is made from, segment by segment
`POST /v1/bindings`, behind the [ingest gate](../node-discovery/spec.md), SHALL take a binding: the
library, the item's container lineage as repository documents, the item, and its optional alternative; the feature map,
mapping the last container's features to streams by kind and index from one among streams of the
kind; the chapter names the presentation will carry; names for its tracks, each an audio or subtitle stream by
kind and index counted the same way; optionally the language its title was made in; and one or more segments, each a source's id and optionally a span of its chapters,
`from` and `to` inclusive. A binding SHALL name no ruleset: applying one is its own operation, as
[recipes](../recipes/spec.md) describes, and making a binding SHALL resolve nothing. The silo SHALL
mint the binding's id, a lowercased UUID that is also the binding's id in the shared store should it
be contributed, keep the binding as one JSON file under its state directory, answer 201 with it, and
never change a binding once made. A binding that says what a binding the silo holds says — its
library; its item, as the id of the item's container and the item's id; its alternative; its segments,
in order, each a source and a span; its feature map; its chapter names; its track names; and its original language — SHALL be that binding,
answered 200 with nothing stored, whatever copies of its lineage's documents it carries, since the
silo reads the lineage from the library whenever it resolves or checks the binding. What the sidecar
records of where a presentation came from is derived from the binding — its id and its segments'
sources' natural keys — and never given beside it.

#### Scenario: an episode out of a play-all title
- **WHEN** the operator binds part two of a serial to chapter 2 of a source whose chapters are its
  four episodes
- **THEN** the binding is made with one segment, that source spanning chapters 2 to 2

#### Scenario: a film across two discs
- **WHEN** the operator binds a film to two sources, each a whole disc title with the same streams
- **THEN** the binding is made with two segments, in that order

#### Scenario: a binding sent again
- **WHEN** a binding is made, and the same request is sent again
- **THEN** the first answer is 201 and the second 200 with the same binding, and the silo holds one
  binding of the entry

#### Scenario: another span of the same source
- **WHEN** part two of a serial is bound to chapter 2 of a source, and part three to chapter 3 of it
- **THEN** each is a binding of its own

#### Scenario: a binding sent with a newer copy of its container
- **WHEN** a binding is made, its container's document is edited in the library, and the binding is
  sent again carrying the edited document
- **THEN** the answer is 200 with the binding made first, and the silo holds one binding of the entry

#### Scenario: a track named otherwise
- **WHEN** a binding is made, and sent again with another name for audio 4
- **THEN** each is a binding of its own

Pinned by: `Tests/SiloKitTests/BindingTests.swift` (`anEpisodeOutOfAPlayAllTitleIsItsChapterSpan`, `aFilmAcrossTwoDiscsIsBothWhole`, `aBindingMadeBeforeTracksWereNamedNamesNone`), `Tests/SiloTests/ServerTests.swift` (`entriesAreBoundAndRulesetsAppliedToThem`), `Tests/SiloStoreTests/RecipeStoreTests.swift` (`bindingsAndRecipesSurviveARestart`), `Tests/SiloTests/RepeatTests.swift` (`aBindingSentAgainIsTheBindingThereIs`).

### Requirement: A binding that cannot be made is refused whole
A binding SHALL be refused with 400, naming why, and nothing stored, when its library is unknown to
the silo; a container document cannot be read; the item is not in the last container; the
alternative is not one of that container's; the feature map names a feature the container does not
have, or a stream the joined media does not have; a segment names a source the silo does not have; a
span names a chapter its source does not have, or its `to` comes before its `from`; the segments
cannot be joined; or a chapter is named that the joined media does not have, is named twice, or is given
an empty name; or a track name is for a stream the joined media does not have, is the second for its
stream, or is empty.

#### Scenario: a span past the end
- **WHEN** a binding's segment spans chapters 3 to 5 of a source with four chapters
- **THEN** the binding is refused with 400, naming chapter 5, and nothing is stored

#### Scenario: a chapter that is not there
- **WHEN** a binding of a source with four chapters names chapter 5
- **THEN** the binding is refused with 400, naming chapter 5, and nothing is stored

Pinned by: `Tests/SiloTests/ServerTests.swift` (`aBindingOrAnApplicationThatCannotBeMadeKeepsNothing`), `Tests/SiloKitTests/BindingTests.swift` (`segmentsThatCannotBeJoinedAreRefused`, `chaptersAreNamedByTheirNumberInTheJoinedMedia`, `tracksAreNamedByTheirPlaceAmongTheirKind`).
