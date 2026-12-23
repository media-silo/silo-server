<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## MODIFIED Requirements

### Requirement: A binding that cannot be made is refused whole
A binding SHALL be refused with 400, naming why, and nothing stored, when its library is unknown to
the silo; a container document cannot be read; the item is not in the last container; the
alternative is not one of that container's; the feature map names a feature the container does not
have, or a stream the joined media does not have; a segment names a source the silo does not have; a
span names a chapter its source does not have, or its `to` comes before its `from`; the segments
cannot be joined; or a chapter is named that the joined media does not have, is named twice, or is given
an empty name.

#### Scenario: a span past the end
- **WHEN** a binding's segment spans chapters 3 to 5 of a source with four chapters
- **THEN** the binding is refused with 400, naming chapter 5, and nothing is stored

#### Scenario: a chapter that is not there
- **WHEN** a binding of a source with four chapters names chapter 5
- **THEN** the binding is refused with 400, naming chapter 5, and nothing is stored

Pinned by: `Tests/SiloTests/ServerTests.swift` (`aBindingOrAnApplicationThatCannotBeMadeKeepsNothing`), `Tests/SiloKitTests/BindingTests.swift` (`segmentsThatCannotBeJoinedAreRefused`, `chaptersAreNamedByTheirNumberInTheJoinedMedia`).

## ADDED Requirements

### Requirement: The joined media has its segments' chapters, numbered from one
The joined media's chapters SHALL be, for each segment in order, its source's chapters that lie in the
segment, each start moved by where the segment falls in the joined media, numbered from one across the
whole and each keeping its source's title. A chapter SHALL end where the next begins, the last where the
joined media ends. After a segment whose end is not known there SHALL be no more chapters, since nothing
after it can be placed. A binding's chapter names SHALL be by these numbers, and a chapter the binding
does not name keeps its source's title.

#### Scenario: an episode out of a play-all title
- **WHEN** a binding spans chapters 5 to 8 of a source, chapter 5 starting at 1497.6 seconds
- **THEN** the joined media has four chapters, numbered 1 to 4, the first starting at 0

#### Scenario: a film across two discs
- **WHEN** a binding joins two whole sources, the first 3600 seconds long with ten chapters and the
  second with eight
- **THEN** the joined media has eighteen chapters, the eleventh starting at 3600 seconds

Pinned by: `Tests/SiloKitTests/BindingTests.swift` (`theJoinedMediaHasItsSegmentsChaptersNumberedFromOne`, `chaptersAreNamedByTheirNumberInTheJoinedMedia`).
