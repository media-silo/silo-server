<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## MODIFIED Requirements

### Requirement: A container made of a placed special is a stop of the walk
A special placed as an entry of a season, a serial, or a series that has no season, held or Wikidata's,
SHALL be made as an episode container of its own there, unless that container holds an episode as an
entry of its own already. A series of the operator's own SHALL hold it as an entry.

Confirming a stop SHALL add each container the specials placed in it make beneath it, an episode's or one
the operator placed as a container of its own, to the walk as a new stop, in the order the stop's
children list them, offered and shaped as any new stop is. Storing the walk SHALL make it as its stop
leaves it, and name it in the container it is beneath, only once its stop is confirmed. One whose special
is no longer placed there SHALL leave the walk once the stop it was beneath is confirmed again, the
specials placed in it unassigned. Specials placed in one new container SHALL be stored in the order its
children list them.

An episode container so added SHALL be drafted with the outline and the stills TMDb holds for the episode
TMDb's id for the special names, found in whichever season of the series TMDb lists it, attributed to
TMDb. One TMDb does not list, or cannot be asked of, SHALL be added with Wikidata's facts alone.

A walk kept with a stop confirmed before such containers were stops SHALL be read with that stop pending
again, so that confirming it adds them, unless a store of it was sent or made in part.

#### Scenario: a series with no season
- **WHEN** four specials of a drafted series with no season are placed in it, the series is confirmed, and
  one special is then taken back and the series confirmed again
- **THEN** each placed special's container is a pending stop beneath the series, and the one taken back has
  left the walk

#### Scenario: one left pending
- **WHEN** two of three such stops are confirmed, one with its first date left out, and the walk is stored
- **THEN** the series holds those two as episode containers, the one without its date, and the third is not
  made

#### Scenario: an episode TMDb lists
- **WHEN** a season-less series' specials are placed in it and confirmed, TMDb listing one among its
  specials, one with a still in its first season, and one in neither
- **THEN** the first two are offered TMDb's outline, the second its still too, and the third neither

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift`
(`aSeasonlessSeriesSpecialsPlacedInItAreStopsOfTheWalk`,
`aSpecialAmongASeasonsEpisodesIsAnEpisodeContainer`, `aHeldSeriesSpecialsAreTakenIntoEveryPlacement`,
`aPlacedSpecialsEpisodeHasTmdbsOutlineAndStills`, `aSpecialPlacedBeneathTheSeriesIsReadThroughIt`,
`aPlacedSpecialMovedTakesItsStopWithIt`).
