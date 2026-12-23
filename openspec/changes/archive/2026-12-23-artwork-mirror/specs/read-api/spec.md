<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: Artwork is served from the silo's own copy of it
The artwork route SHALL serve, in place of the library's file, a copy of it the silo keeps under
`<state>/artwork`, so that a library on drives that have spun down answers without waiting for
them. A copy SHALL be named for what the library's file is, its size, its modification time and
its file number, and SHALL be served only for the file it was made from as that file is when the
request arrives, so that no copy answers for a file changed since, whatever changed it. When there
is no such copy, the route SHALL make one from the library's file and serve it, and SHALL serve the
library's file itself when no copy can be made. A copy SHALL carry the file's modification time, so
its entity tag is the file's. A background pass, at start and every five minutes, SHALL copy every
kind of every indexed container's artwork that has no copy of the file as it is, and SHALL remove
the copies of files changed or gone, of containers the index no longer holds, and of libraries the
silo no longer serves; a library that is unavailable SHALL be passed over with its copies kept.

#### Scenario: a file replaced since its copy was made
- **WHEN** a container's poster has been served, and its `poster.jpg` is then replaced by a
  `poster.png`
- **THEN** getting the poster answers the PNG, from a new copy

#### Scenario: artwork copied before it is asked for
- **WHEN** the silo runs, and a container's folder holds a poster and a thumb
- **THEN** both have copies before any request asks for them

#### Scenario: a file gone
- **WHEN** a container's thumb is removed from its folder
- **THEN** the pass removes its copy, and getting the thumb is 404

#### Scenario: a library unavailable
- **WHEN** a library's folder is missing at a pass
- **THEN** its copies are kept

Pinned by: `Tests/SiloTests/ArtworkMirrorTests.swift` (`aRequestIsServedACopyOfTheFileAsItIsNow`,
`thePassCopiesAheadAndRemovesWhatIsGone`, `aCopyThatCannotBeMadeServesTheLibrarysFile`,
`aCopyIsOfTheFileAsItWasWhenItsStampWasRead`, `aPassRemovesACopyAbandonedPartWay`).
