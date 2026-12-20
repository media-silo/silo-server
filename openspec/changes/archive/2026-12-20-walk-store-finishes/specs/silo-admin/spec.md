<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## MODIFIED Requirements

### Requirement: A walk is kept on this Mac until it is stored or discarded
A walk SHALL be kept on this Mac, with its stops, their states, choices and placements, and the series'
unassigned specials, until it is stored whole or the operator discards it. Opening the differences of a
container that roots a kept walk SHALL offer to resume the walk or start again. The silo SHALL hold
nothing of a walk but the record of its store. An edit whose sidecar has changed since its stop, or the
list, read it SHALL refuse the store before any of it is made, the console SHALL say so, and the stop
SHALL be read again and be pending, its choices kept, until the operator confirms it again.

Once the walk is stored with nothing confirmed left to store, the console SHALL keep it on this Mac no
longer, whatever of it is looked at, and SHALL offer, as the walk's default, to be done with it, which
closes it and leaves no copy on this Mac. It SHALL NOT then offer to discard the walk. While stops of it
are pending, it SHALL offer beside that to keep the walk for them.

#### Scenario: a walk resumed
- **WHEN** a walk with two confirmed stops and one placed special is kept, and the console is opened
  again
- **THEN** resuming the walk shows the same stops, states, choices and placement

#### Scenario: a walk discarded
- **WHEN** a kept walk is discarded
- **THEN** opening its root's differences starts a new walk

#### Scenario: a sidecar changed behind the walk
- **WHEN** a stop's sidecar changes in the library after the stop was read, and the walk is stored
- **THEN** the store is refused before any of it is made and says that stop's edit was, and the stop is
  read again

#### Scenario: a walk stored whole
- **WHEN** a walk is stored, a stop of it is looked at, and the operator is done with it
- **THEN** the walk closes, and this Mac keeps no walk of the tree

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`aWalkIsKeptOnThisMacAndResumed`,
`aDiscardedWalkIsGone`, `aStopWhoseSidecarChangedIsReadAgain`),
`Tests/SiloAdminTests/ConsoleModelTests.swift` (`aStoredWalkIsClosedAndNotKept`). The offer to resume is pinned by
nothing yet, as the rest of the shell is.

### Requirement: A walk's store says each step as it goes
While SiloAdmin stores a walk, the console SHALL first say that it is sending the images, and then the
step of the plan being made, as the plan describes it, as the store's record at the silo says it, asked
after every second. With each it SHALL say how many are done of the images and the steps together, one
count that never goes back, and once the last step is made, that all of them are. A store the silo refuses SHALL say
no step past the one refused. While the store is under way, the console SHALL take neither a second
store nor the operator putting the store off.

#### Scenario: a store refused part of the way through
- **WHEN** a walk of three edits is stored, and the silo refuses the second
- **THEN** the first edit is said as begun with none of three made, the second with one of three made,
  and the third is never said

#### Scenario: a walk opened while its store is under way
- **WHEN** the console quits while a walk's store is under way at the silo, and the walk is opened again
- **THEN** the store's step is said as the silo's record says it, and the store is not sent again

#### Scenario: a store that sends an image
- **WHEN** a walk whose store sends one image and makes two steps is stored
- **THEN** none, one, two and then three of three are said done

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`aWalksStoreStopsAtTheFirstRefusal`,
`aWalkKeptWhileItsStoreIsUnderWayAsksAfterIt`, `contentKeptLongerThanTMDbsTermsAllowIsReadAgainOrRemoved`). The sheet's showing it is pinned by nothing yet, as the
rest of the shell is.
