<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# Library

## Purpose

A library is one folder tree of smd-shaped containers: every container that owns files is a folder
named from its display title, nesting as the container tree nests, with `container.smd` inside and
each presentation's file beside it. This spec fixes that layout and its name rules, the id a
sidecar's container carries, how `<track>` indices count, the walk that finds every sidecar from
the roots down and reports what nothing references, and the validator's checks with their
error/warning severities.

Rationale: [Silo proposal — The library on disk](../../../Proposals/Silo.md) — the layout, the
container id and the track-counting rule, fixed there for the routes and the validator.
Documentation: [README](../../../README.md).

## Requirements

### Requirement: A container that owns files is a folder named from its display title
Every container that owns files SHALL live in a folder inside its parent's folder, and a library's
roots SHALL be its top-level folders. A root's folder SHALL be named for its display title. A
container held as a child SHALL be named for its position among its parent's distinct children,
counted from one in the order the parent's `childContainerIDs` give them, written in decimal and
padded with zeros to two digits or to as many as the parent's count of children needs, followed by
` - ` and its display title (for example `13 - Season 13`). Every such folder SHALL hold one file
named `container.smd`, and a parent's sidecar SHALL record each child as the child's folder followed
by `/container.smd` (for example `13 - Season 13/container.smd`) on the child's
`<item type="container">`. A title becomes a folder or file name sanitised: `/` and `:` replaced by
`-`, NUL dropped, runs of whitespace collapsed to one space, leading dots removed and the result
trimmed. A display title that sanitises to nothing SHALL fall back to the container id's raw value.

#### Scenario: titles are sanitised for the filesystem
- **WHEN** display titles are `Doctor Who: The Movie`, `  Face/Off  `, `..hidden` and a title with runs of spaces and tabs
- **THEN** the names are `Doctor Who- The Movie`, `Face-Off`, `hidden` and the whitespace collapsed to single spaces

#### Scenario: slashes become dashes
- **WHEN** a container's title is `///`
- **THEN** its folder name is `---` — each solidus replaced — not the container id

#### Scenario: a season's serials in their order
- **WHEN** a season whose stories sequence names Terror of the Zygons, Planet of Evil and Pyramids of Mars in that order has each placed into a library
- **THEN** their folders inside the season's are `01 - Terror of the Zygons`, `02 - Planet of Evil` and `03 - Pyramids of Mars`

#### Scenario: a parent with a hundred children
- **WHEN** a series holding 120 episodes as children has its first and last placed
- **THEN** their folders begin `001 - ` and `120 - `

Pinned by: `Tests/SiloLibraryTests/PlacementTests.swift` (`namesAreSanitised`,
`pathsAreCheckedForStayingInside`, `childFoldersAreNumberedInTheirOrder`). The fall-back to the
container id after sanitising to nothing is pinned by nothing yet.

### Requirement: A presentation's file is `{item} - {display name}.mkv` beside its sidecar
The file for a presentation of an item SHALL sit in the item's container's folder, beside
`container.smd`, named `{item} - {display name}.{extension}`, or `{item}.{extension}` when there is
no display name. `{item}` is the item's title, sanitised, or its id when the item has none. The
display name SHALL be the presentation's alternative's title — the alternative's id when it has no
title — or its profile when it has no alternative, and nothing for the unqualified presentation of
the default alternative. An item the container lists as an extra SHALL live at
`extras/{item} - {display name}.{extension}` in `extras/` inside the owning container's folder. A
sidecar SHALL record the path relative to the folder holding the sidecar, and a
`PlacementRequest`'s presentation SHALL have its `file=` ignored: the layout decides the name.

#### Scenario: the unqualified presentation of the default alternative
- **WHEN** `part1` of Pyramids of Mars, titled `Part One`, is placed with no alternative and no profile
- **THEN** the recorded `file=` is `Part One.mkv`

#### Scenario: a profile names the file
- **WHEN** the same item is placed with `profile="mobile"`
- **THEN** the recorded `file=` is `Part One - mobile.mkv`

#### Scenario: an alternative's title names the file
- **WHEN** the same item is placed as the `se` alternative, titled `Updated special effects`
- **THEN** the recorded `file=` is `Part One - Updated special effects.mkv`

#### Scenario: an extra lives under `extras/`
- **WHEN** the extra `now-and-then`, titled `Now and Then: Pyramids`, is placed
- **THEN** the recorded `file=` is `extras/Now and Then- Pyramids.mkv` and the `extras/` folder is created inside the serial's folder

#### Scenario: an item without a title names its id
- **WHEN** an item has id `part1` and no title
- **THEN** its file name is `part1.mkv`

Pinned by: `Tests/SiloLibraryTests/PlacementTests.swift` (`theFirstPlacementMakesTheTree`,
`aSecondPlacementUpdatesOnlyWhatChanged`, `pathsAreCheckedForStayingInside`).

### Requirement: A path a sidecar names stays inside its container's folder
Every path a sidecar names — a presentation's `file=` and a child's `smd=` — SHALL be relative to
the folder holding the sidecar and SHALL NOT leave that container's folder: not empty, not
absolute, and with no `..` and no empty component (`LibraryLayout.isInside`). A container's folder
is the unit that is moved, backed up and re-pointed. The validator SHALL flag a presentation's
`file=` that escapes as an error (`"<file>" leaves the container's folder`) and SHALL flag a
`file=` that is not the name the layout would give the presentation as a warning
(`"<file>" is not the name the layout would give it, "<expected>"`); the walk SHALL refuse a child
whose `smd=` is not a sidecar inside the parent's folder, as an error
(`child <id> is at "<path>", which is not a sidecar inside this folder`).

#### Scenario: paths that stay inside and paths that do not
- **WHEN** paths are checked against `isInside`
- **THEN** `Part One.mkv` and `extras/Now.mkv` stay inside, and `../Part One.mkv`, `extras/../../x.mkv`, `/abs.mkv`, `` and `a//b.mkv` do not

#### Scenario: an escaping file is an error beside its warning
- **WHEN** item `part1`'s sidecar records `<presentation file="../Part One.mkv">`
- **THEN** the findings include the error `item part1: "../Part One.mkv" leaves the container's folder` and the warning `item part1: "../Part One.mkv" is not the name the layout would give it, "Part One.mkv"`

Pinned by: `Tests/SiloLibraryTests/PlacementTests.swift` (`pathsAreCheckedForStayingInside`,
`theWalkReportsWhatIsBrokenOrAbandoned`).

### Requirement: A sidecar names its container by the minted `ContainerID`
A library sidecar SHALL carry the container id exactly as the repository file does: the minted
`ContainerID`, sixteen lowercase hexadecimal characters — item, sequence, alternative and feature
ids stay slugs, local to the container. A sidecar whose container id is anything else, a
hand-authored slug included, SHALL fail to parse; the walk SHALL report that sidecar as an
error-severity finding (`unreadable: …`) and drop it from the tree rather than refuse the library —
a slug is reported, not refused. An item id that is not a slug SHALL be an error-severity finding
(`item id <id> is not a slug`), as SHALL an item id used twice (`item id <id> is used twice`).

#### Scenario: a slug for a container id
- **WHEN** a sidecar on disk names its container `pyramids` rather than sixteen hexadecimal characters
- **THEN** the walk reports an error for that `container.smd` and the container is not in the tree, while the rest of the library is still read

Pinned by: nothing yet. (The id checks and the walk's unreadable branch are not under test.)

### Requirement: `<track>` indices count from one among streams of their kind
A `<track>` element SHALL number its stream from one among the streams of that kind in the file it
describes — the way a player's audio menu counts, and the way a re-encode that dropped a stream
renumbers — never by the file's absolute stream position: `audio="2"` names the file's second audio
stream. An `audio` or `subtitle` below one SHALL be an error-severity finding
(`audio streams count from one; <feature> is at <n>`), and a `<track>` that names neither SHALL be
an error-severity finding (`a track for <feature> that names no stream`).

#### Scenario: output-numbered tracks validate cleanly
- **WHEN** a serial declares feature `commentary1` and two presentations are placed — the full file with `<track feature="commentary1" audio="3"/>`, the mobile re-encode that dropped the surround mix with `audio="2"`
- **THEN** the validator reports nothing for them

Pinned by: `Tests/SiloLibraryTests/PlacementTests.swift` (`theFirstPlacementMakesTheTree`,
`aSecondPlacementUpdatesOnlyWhatChanged`). The below-one and no-stream findings are pinned by
nothing yet.

### Requirement: The walk finds sidecars from the roots down and reports what nothing references
Walking a library SHALL find its containers from the roots: the roots are the top-level folders
that hold a `container.smd`, hidden entries skipped and folders sorted by name, and each sidecar's
`smd` paths lead to its children, read relative to the folder holding the sidecar, parents before
children. Every node SHALL record the parsed sidecar, its folder, its folder relative to the
library root, and the sidecar file's modification time and size — what an index remembers to know
whether to read it again. The walk SHALL flag as an error a child whose path is not a sidecar
inside the parent's folder, a child sidecar that does not exist
(`child <id> is at "<path>", which does not exist`), a child whose id is not the one the parent's
item names (`describes <id> where its parent expects <id>`), and a sidecar that cannot be parsed
(`unreadable: …`). Every `container.smd` under the library root that no root reached SHALL be a
warning, `a sidecar nothing references` — reachability is what keeps an abandoned draft from
changing what a client renders. Findings SHALL be sorted so a report reads the same on every
platform, and nothing the walk finds SHALL be resolved by the walk.

#### Scenario: a placed library walks to one tree
- **WHEN** `Doctor Who (1963)/01 - Season 13/01 - Pyramids of Mars` was placed with one presentation
- **THEN** the walk yields one root, finds the serial at the relative folder `Doctor Who (1963)/01 - Season 13/01 - Pyramids of Mars`, and reports no findings

#### Scenario: a child sidecar that does not exist is an error
- **WHEN** `Doctor Who (1963)/01 - Season 13/container.smd` was deleted
- **THEN** the walk reports `error: Doctor Who (1963)/container.smd: child 0000000000000002 is at "01 - Season 13/container.smd", which does not exist`

#### Scenario: sidecars nothing references are warnings
- **WHEN** the season's sidecar is gone and a `Draft` folder holds its own `container.smd` that no root names
- **THEN** the walk reports `warning: Doctor Who (1963)/01 - Season 13/01 - Pyramids of Mars/container.smd: a sidecar nothing references` and `warning: Doctor Who (1963)/Draft/container.smd: a sidecar nothing references`, in that order

Pinned by: `Tests/SiloLibraryTests/PlacementTests.swift` (`theFirstPlacementMakesTheTree`,
`theWalkReportsWhatIsBrokenOrAbandoned`). The recorded modification time and size, and the
id-mismatch and unreadable branches, are pinned by nothing yet.

### Requirement: The validator reports findings at two severities and resolves none
Every check a sidecar has to pass SHALL be reported as a finding: a severity — `error`, a fact a
client would be misled by, or `warning`, one a person should know — plus the sidecar or file the
finding is about, relative to the library root, and the text; the validator SHALL never resolve
one. The checks needing nothing but the value SHALL flag as errors: an item id used twice or not a
slug; an alternative playing a sequence that is not there; a default alternative that is not there;
a presentation for an item the container does not have; two presentations of one item for the same
alternative and profile; a presentation naming an alternative that is not there; a `file=` that
leaves the container's folder; a track for a feature that is not there; a track that names no
stream; an audio or subtitle index below one; and a chapter index repeated or below one. The one
warning at this level SHALL be a file not named as the layout would name it. Against the disk, and
only for paths that stay inside, the validator SHALL flag as errors every file a sidecar names that
is not there (`item <id>: "<file>" is not there`) and every child path that is not there
(`child <id> at "<path>" is not there`). Checking a tree SHALL add what the walk itself found.

#### Scenario: a twice-recorded presentation with an escaping file
- **WHEN** item `part1`'s sidecar records `<presentation file="../Part One.mkv">` and then a second unqualified presentation of the default alternative
- **THEN** the value checks yield exactly `item part1: "../Part One.mkv" leaves the container's folder`, `item part1: "../Part One.mkv" is not the name the layout would give it, "Part One.mkv"` and `item part1 has two presentations for the same alternative and profile`

#### Scenario: the disk checks
- **WHEN** `01 - Season 13/container.smd` was deleted under a walked tree
- **THEN** checking the tree appends to the walk's findings `error: Doctor Who (1963)/container.smd: child 0000000000000002 at "01 - Season 13/container.smd" is not there`

Pinned by: `Tests/SiloLibraryTests/PlacementTests.swift` (`theWalkReportsWhatIsBrokenOrAbandoned`,
`whatCannotBePlacedIsRefusedWithReasons`, `theFirstPlacementMakesTheTree`). The duplicate-id,
missing-default-alternative, chapter and no-stream checks are pinned by nothing yet.

### Requirement: A sidecar may name versioned rules for what its container holds
A library sidecar's `<container>` MAY end in one `<rules>` element naming, by `path`, a folder of rule
versions beside the sidecar and, by `activeVersion`, the version in force, version `n` being the file
`<path>/<n>.xml`; the rules apply to every item of the container and of every container below it,
written as [rulesets](../rulesets/spec.md) describes. The rules are a library fact, like the
presentations: a repository file carries none. A placement SHALL keep a sidecar's `<rules>` exactly
as it stands. The walk SHALL report as an error-severity finding on the sidecar a `<rules>` whose
version in force is not there (`rules version <n> is not there`), and one whose version file the
ruleset reader refuses, naming the refusal.

#### Scenario: a placement keeps the reference
- **WHEN** a presentation is placed into a container whose sidecar names version 4 of its rules
- **THEN** the sidecar written back still names version 4

#### Scenario: rules that cannot be read
- **WHEN** a container's rules in force test `<when fact="audio.bitrate" is="1"/>` and the library
  is walked
- **THEN** the walk reports an error on that sidecar saying `audio.bitrate` is not a fact a rule
  can test

#### Scenario: a version that is not there
- **WHEN** a container's sidecar names version 5 of its rules and only versions 1 to 4 are in the
  folder
- **THEN** the walk reports an error on that sidecar, `rules version 5 is not there`

Pinned by: `Tests/SiloLibraryTests/PlacementTests.swift` (`theWalkReportsAContainersRulesThatCannotBeRead`).

### Requirement: An item may name the rules of each binding that has its own
An item in a library sidecar MAY hold, before its presentations, one `<rules>` per binding of the item
that has rules of its own, naming the binding by its id, the folder of the binding's rule versions by
`path` and the version in force by `activeVersion`, as a container's `<rules>` names its own. A
placement SHALL keep an item's `<rules>` as they stand. The walk SHALL report as an error-severity
finding a binding's version in force that is not there, or one the ruleset reader refuses, as it does
a container's; and as a warning an item's `<rules>` for a binding none of the item's presentations
names (`rules for binding <id>, which no presentation of <item> names`), since the rules are a
decision someone made and stay until removed on purpose.

#### Scenario: an item made from two bindings
- **WHEN** an item's broadcast presentation was made from one binding and its updated cut from
  another, and each binding has rules of its own
- **THEN** the item names both bindings' rules, and each presentation's `<source>` names the binding
  whose rules apply to it

#### Scenario: rules for a binding whose files have gone
- **WHEN** an item names a binding's rules and none of its presentations names that binding
- **THEN** the walk reports a warning naming the binding and the item

Pinned by: `Tests/SiloTests/BindingRulesTests.swift` (`theWalkReportsABindingsRulesItCannotUseOrThatNothingUses`, `rulesStoredBeforePlacementMoveIntoTheLibraryWithTheFirstFile`).

### Requirement: A library holds a container once
A library SHALL hold at most one sidecar for a container. When the walk reaches a sidecar naming
a container it has already found in the same library, it SHALL report that sidecar as an
error-severity finding, `container <id> is already at "<path>"`, naming the folder of the one
found first relative to the library root, and SHALL NOT index it. The walk SHALL NOT decide
which of the two is right. The same container in another library is not a second sidecar.

#### Scenario: one container filed twice in a library
- **WHEN** a library's `Alien (1979)` and `Alien` folders each hold a sidecar for one
  container, and the walk reaches `Alien` first
- **THEN** the walk reports an error on `Alien (1979)/container.smd` saying the container is
  already at `Alien`, and the index holds the container as `Alien` alone

Pinned by: `Tests/SiloStoreTests/IndexTests.swift` (`aContainerFiledTwiceInALibraryIsReportedOnce`).

### Requirement: A folder not named as the layout would name it is a warning
The walk SHALL warn of a container's folder whose name is not the one the layout would give the
container from its sidecar now — its display title, sanitised, after its position among its parent's
children for a container held as a child — as
`folder "<name>" is not the name the layout would give it, "<expected>"`, on the container's
sidecar. The walk SHALL NOT rename it.

#### Scenario: a year corrected after the folder was made
- **WHEN** a film's folder is `Alien (1997)` and its sidecar's year is 1979
- **THEN** the walk warns on `Alien (1997)/container.smd` that the folder is not the name the
  layout would give it, `Alien (1979)`, and the folder is where it was

#### Scenario: a season's folder renamed by hand
- **WHEN** a series' folder holds its only season as `Season 13`
- **THEN** the walk warns that the folder is not the name the layout would give it, `01 - Season 13`, and the folder is where it was

Pinned by: `Tests/SiloStoreTests/IndexTests.swift` (`aFolderNotNamedAsTheLayoutWouldNameItIsAWarning`).

### Requirement: A container's artwork is found beside its sidecar by name
A container's artwork SHALL be the files in its folder, beside `container.smd`, named
`<kind>.jpg` or `<kind>.png` for the kinds `poster`, `fanart`, `banner`, `logo` and `thumb`.
The sidecar SHALL list none of it, though it MAY attribute a kind to a provider, and a placement or an edit SHALL leave it as it stands. A kind
held as both a `.jpg` and a `.png` beside one sidecar SHALL be a warning the walk reports on
the sidecar (`<kind> is both <kind>.jpg and <kind>.png`), and the `.jpg` is the one that counts.

#### Scenario: a poster in two formats
- **WHEN** a container's folder holds both `poster.jpg` and `poster.png`
- **THEN** the walk warns on its sidecar that `poster` is both, and the container's poster is
  `poster.jpg`

Pinned by: `Tests/SiloStoreTests/IndexTests.swift` (`artworkInTwoFormatsIsAWarning`).

### Requirement: A sidecar may attribute a field or an artwork kind to a provider
A library sidecar's `<container>` MAY hold `<attribution>` elements, each with a `subject`, a
`provider`, a `value` and `read`, the `yyyy-mm-dd` day the subject was read from the provider. The subject SHALL be `outline`, an alternative's outline as
`alternative/<id>/outline`, or an artwork kind as `artwork/<kind>`, and the provider and value are
the reference the subject came from. An attribution SHALL be a library fact, as a presentation is:
it is not one of the container's own fields, a repository document has no place for it, and the
container read from a sidecar with attributions SHALL be the container read from the same sidecar
without them. A placement SHALL keep a sidecar's attributions, as it keeps every library fact it does
not own. A subject that is none of these, and two attributions of one subject, SHALL be
error-severity findings, and so SHALL an attribution of a field the container does not have
(`<subject> is attributed to <provider> but the container has none`). An attribution of an artwork
kind the container's folder holds no file for SHALL be a warning the walk reports on the sidecar
(`artwork <kind> is attributed to <provider> but the folder has none`). A provider's terms MAY limit how
long content read from it is kept: TMDb's limit it to six months, and the terms of a provider whose
content is CC0, as Wikidata's is, set no limit. The provider `operator` says that the field is the
operator's own words, with the value `operator` and the day they were written, and sets no limit. An attribution read longer ago than its provider's
limit, reckoned as the same day that many months later or that month's last day when it is shorter,
SHALL be a warning the walk reports on the sidecar each time it walks the library, whether or not
the sidecar has changed (`<subject> was read from <provider> on <read>, more than <n> months ago,
longer than its terms let it be kept`).

#### Scenario: an attributed outline kept through a placement
- **WHEN** a container's sidecar attributes its outline to a provider, and a presentation is then
  placed into the container
- **THEN** the sidecar holds the presentation, and the outline's attribution as it was

#### Scenario: an attribution of an outline the container lacks
- **WHEN** a sidecar attributes its container's outline to provider `tmdb`, and the container has no
  outline
- **THEN** the validator reports the error `outline is attributed to tmdb but the container has none`

#### Scenario: an attributed poster that is not there
- **WHEN** a sidecar attributes its container's `poster` to provider `tmdb`, and the folder holds no
  poster
- **THEN** the walk warns on the sidecar `artwork poster is attributed to tmdb but the folder has none`

#### Scenario: an outline kept longer than TMDb's terms allow
- **WHEN** a sidecar attributes its container's outline to provider `tmdb`, read on 5 January 2026, and
  the library is walked on 5 July 2026 and again, unchanged, on 6 July 2026
- **THEN** the first walk reports nothing of the outline's age, and the second warns on the sidecar
  `outline was read from tmdb on 2026-01-05, more than 6 months ago, longer than its terms let it be kept`

#### Scenario: an attribution to a provider whose terms set no limit
- **WHEN** a sidecar attributes an artwork kind to provider `wikidata`, read on 5 January 2026, and the
  library is walked on 6 July 2026
- **THEN** the walk reports nothing of the attribution's age

Pinned by: `Tests/SiloLibraryTests/PlacementTests.swift` (`attributionsAreLibraryFacts`),
`Tests/SiloStoreTests/IndexTests.swift` (`anAttributedKindWithNoFileIsAWarning`,
`anAttributionKeptLongerThanItsTermsIsAWarning`, `aDateMonthsLaterIsTheSameDayOrTheMonthsLast`).

### Requirement: A sidecar may record the refs the operator declined
A library sidecar's `<container>` MAY hold `<declined>` elements, each with a `provider` and a
`value`: a reference a provider lists for the container that the operator chose not to hold, such as a
trailer among a series' specials. A declined ref SHALL be a library fact, as an attribution is: it is
not one of the container's own fields, another library holding the same container may decline
differently, and the container read from a sidecar with declined refs SHALL be the container read from
the same sidecar without them. A placement SHALL keep a sidecar's declined refs. The same ref declined
twice SHALL be an error-severity finding, and so SHALL a declined ref that an entry of the container
carries (`<provider> <value> is declined but item <id> carries it`), since one thing cannot be both
held and declined.

#### Scenario: a declined ref kept through a placement
- **WHEN** a series' sidecar declines a ref of provider `tmdb`, and a presentation is then placed into
  the series
- **THEN** the sidecar holds the presentation, and the declined ref as it was

#### Scenario: a ref both held and declined
- **WHEN** a sidecar declines a ref of provider `tmdb`, and an entry of its container carries the same
  ref
- **THEN** the validator reports an error naming the ref and the entry

Pinned by: `Tests/SiloLibraryTests/PlacementTests.swift` (`declinedRefsAreLibraryFacts`).

### Requirement: A container's first date agrees with its year
A container with both a `year` and a `premiered` whose year is another SHALL be a warning-severity
finding (`premiered <date> is not in <year>`): the two are authored separately, as a series' year may
be the year it began and its first date the day, and one that disagrees is more likely a typo than a
choice.

#### Scenario: a film dated in another year
- **WHEN** a film's sidecar has the year 1979 and the first date 1978-12-01
- **THEN** the validator warns `premiered 1978-12-01 is not in 1979`

Pinned by: `Tests/SiloLibraryTests/PlacementTests.swift` (`aFirstDateInAnotherYearIsAWarning`).
