<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# Rulesets

## Purpose

A ruleset is how a household writes down, once, the encoding decisions a person would otherwise
make for every file it takes in: which streams of a source are kept, which are copied as they
are, and which are re-encoded, and with what. It is one XML document, written and read by a
person, that holds two things — an ordered list of rules, and the outputs the ruleset makes, each a
container in a profile.
Each rule is about one kind of stream, tests facts about the file and the stream, and says what to
do with a stream it matches. For each stream the first
matching rule of its kind decides, and a stream no rule decides is an error, never a silent copy.

A silo holds rulesets by name, and every store of one is a new version the silo numbers and never
rewrites, so that a recipe can say which version of which ruleset made it.

**Ingestion** is taking a source in and preparing it for the library. A **source** is a file as it
physically is, registered with the input spec its producer describes it by
([sources](../sources/spec.md), [input-specs](../input-specs/spec.md)); a **binding** says which
entry of the library is made from which segments of which sources ([bindings](../bindings/spec.md));
applying a ruleset to a binding makes a recipe for each of the ruleset's outputs
([recipes](../recipes/spec.md)). A ruleset is written for sources from anywhere — a disc, a
download, a recording, a file already on hand; some facts speak only to what a producer observed,
and are absent where it observed nothing of the kind. What a source keeps is its producer's to
decide: a producer that can leave streams out reads the ruleset for the streams every output drops,
through the resolver's dry run, rather than keeping a policy of its own.

A container's rules, kept as versioned files beside its `.smd`, are written in the same language
and stacked ahead of the ruleset applied, nearest first; the first rule that matches anywhere in the
stack decides. This spec is the whole of what a ruleset can say and how it is kept: the document, every element
and attribute, every fact a rule may test and the values it takes, every operator and action, how
rules are chosen between, what is refused, and how a silo stores rulesets. How facts are
derived, and what applying a ruleset produces, are [recipes](../recipes/spec.md);
how a recipe becomes an `ffmpeg` invocation is [encoding](../encoding/spec.md); the routes that
read and store rulesets are [read-api](../read-api/spec.md). This spec covers the ruleset parts of
`Sources/SiloKit` and `Sources/SiloStore/RulesetStore.swift`.

Rationale: [Silo proposal — Encoding rules](../../../Proposals/Silo.md) — facts are discovered;
rules are written; a ruleset is immutable once named; no "or", no nesting, order is the only
precedence.
Documentation: [README](../../../README.md).

## Requirements

### Requirement: A ruleset is one XML document of rules and outputs
A ruleset SHALL be a UTF-8 XML document whose root element is `<ruleset>`. The root's children
SHALL be, in any order: any number of rule elements —
`<video>`, `<audio>` and `<subtitle>` — and any number of `<output>` elements. Comments and
whitespace MAY appear anywhere and mean nothing. The document order of the rule elements is
significant, since it decides which rule wins, and so is the order of the `<output>` elements,
which is the order a binding's recipes come in; the placement of either among the rules is not. A ruleset with no rules is a valid document, though one that decides no
stream.

A complete ruleset reads:

```xml
<ruleset format="1" name="household">
  <!-- A lossless main mix keeps everything, smaller. -->
  <audio id="lossless-main">
    <when fact="audio.lossless" is="true"/>
    <when fact="audio.role" ne="commentary"/>
    <encode codec="flac"/>
  </audio>

  <!-- Everything else, as it came. Written last, deliberately. -->
  <video><copy/></video>
  <audio><copy/></audio>
  <subtitle><copy/></subtitle>

  <output container="mkv"/>
  <output profile="mobile" container="mkv"/>
</ruleset>
```

#### Scenario: the order of the rules is kept
- **WHEN** a document holds an `<output>` element, then an `<audio>` rule named `a`, then a comment,
  then an `<audio>` rule named `b`
- **THEN** it reads as a ruleset whose rules are `a` then `b`, with that output

#### Scenario: a ruleset with nothing in it
- **WHEN** the document is `<ruleset format="1" name="t"/>`
- **THEN** it reads as a ruleset with no rules and one unqualified `mkv` output

Pinned by: `Tests/SiloKitTests/RulesetFileTests.swift` (`anEmptyRulesetHasTheToolsDefaults`,
`aRulesetSurvivesTheFile`, `aRulesetMakesEachOutputItDeclares`).

### Requirement: The root names the format and the ruleset
The `<ruleset>` element SHALL carry `format`, an integer, and `name`, both required, and MAY
carry `version`, an integer. `format` is the version of this document's shape; this reader reads
format `1`, and a document of a higher format SHALL be refused, as SHALL a format below `1`. `name` and `version` are what the
person who wrote the document calls it: a silo SHALL know a stored ruleset by the name and version
it was stored under, whatever the document's own attributes say, and SHALL NOT rewrite them.

#### Scenario: a newer format is refused
- **WHEN** the document is `<ruleset format="2" name="t"/>`
- **THEN** it is refused because format 2 is newer than this reader

#### Scenario: a format below 1 is refused
- **WHEN** the document is `<ruleset format="0" name="t"/>`
- **THEN** it is refused with `<ruleset format="0"> is not a value this reader accepts`

#### Scenario: the store's name wins
- **WHEN** a document whose root says `name="draft" version="9"` is stored as `household` and
  becomes its version 1
- **THEN** reading `household` at version 1 gives a ruleset named `household` at version 1, and
  the stored document still says `name="draft" version="9"`

Pinned by: `Tests/SiloKitTests/RulesetFileTests.swift` (`aDocumentThatIsNotARulesetIsRefused`,
`aValueFfmpegWouldFailOnIsRefusedWhenRead`); the store's name winning is pinned by nothing yet.

### Requirement: The outputs name what is made of every entry
Each `<output>` element SHALL name one presentation the ruleset makes of every entry it is applied
to: an optional `profile`, absent for the unqualified presentation, and an optional `container`
naming the output file's container format, absent meaning `mkv`. Applying the ruleset to a binding SHALL resolve
it once for each output the application makes, with the `profile` fact set to the output's profile,
as [recipes](../recipes/spec.md) describes. A ruleset with no `<output>`
SHALL make one unqualified `mkv` output. Two outputs with the same profile, or two without one,
SHALL be refused. `mkv` and `matroska` SHALL both mean `ffmpeg`'s `matroska` format with the
extension `.mkv`, and they are the only containers: any other SHALL be refused when the ruleset is
read, since Matroska is the only container known to hold every layout a recipe makes.

#### Scenario: the default container
- **WHEN** a ruleset has no `<output>` element
- **THEN** it makes one unqualified output, written as `matroska`, with the extension `.mkv`

#### Scenario: a full and a mobile presentation
- **WHEN** a ruleset holds `<output container="mkv"/>` then `<output profile="mobile" container="matroska"/>`
- **THEN** it makes two outputs, the unqualified one first and the `mobile` one second, both
  written as `matroska` with the extension `.mkv`

#### Scenario: a container other than Matroska
- **WHEN** a ruleset holds `<output container="mp4"/>`
- **THEN** it is refused with `<output container="mp4"> is not a value this reader accepts`, rather
  than failing when a node runs `ffmpeg`

#### Scenario: one profile twice
- **WHEN** a ruleset holds two `<output profile="mobile"/>` elements
- **THEN** it is refused, saying the profile `mobile` is made twice

#### Scenario: each output is resolved with its profile
- **WHEN** a ruleset whose outputs are an unqualified one and a `mobile` one is applied to a
  binding
- **THEN** the binding is resolved twice: once with no `profile`, to a recipe whose output is the
  unqualified one, and once with `profile` `mobile`, to a recipe whose output is the `mobile` one

Pinned by: `Tests/SiloKitTests/RulesetFileTests.swift` (`anEmptyRulesetHasTheToolsDefaults`,
`aRulesetMakesEachOutputItDeclares`, `anOutputMadeTwiceIsRefused`, `theContainersAreMatroska`,
`aValueFfmpegWouldFailOnIsRefusedWhenRead`),
`Tests/SiloKitTests/ResolverTests.swift` (`aResolutionMakesTheOutputItsProfileNames`),
`Tests/SiloTests/ServerTests.swift` (`entriesAreBoundAndRulesetsAppliedToThem`).

### Requirement: A rule is a scope, a list of conditions and one action
A rule SHALL be an element named for the kind of stream it decides — `<video>`, `<audio>` or
`<subtitle>`, its scope — with an optional `id` attribute, any number of `<when>` children, its
conditions, and exactly one action child: `<copy/>`, `<drop/>` or `<encode>`. The rule matches a
stream when every one of its conditions holds; a rule with no conditions matches every stream of
its scope. There SHALL be no "or" and no nesting: a rule that wants either of two things is written
as two rules. A rule SHALL be named, wherever a silo reports which rule decided a stream, by its
`id`, or by `#n` for its 1-based position among all the rules of the document when it has no `id`.
So an `id` SHALL name one rule of the document, whatever its scope, and SHALL NOT be `#` followed
by digits: a document in which two rules share an `id`, or an `id` is spelled as a position, SHALL
be refused, naming the `id`.

#### Scenario: a rule with no conditions
- **WHEN** a ruleset holds `<subtitle><copy/></subtitle>`
- **THEN** that rule matches every subtitle stream that reaches it

#### Scenario: an unnamed rule is named by its position
- **WHEN** the third rule of a document, counting every scope, has no `id` and decides a stream
- **THEN** the stream is reported as decided by `#3`

#### Scenario: a rule with no action, or two
- **WHEN** a rule's only child is `<when fact="audio.codec" is="ac3"/>`, or it carries both
  `<copy/>` and `<drop/>`
- **THEN** the ruleset is refused, saying the rule has no action, or more than one

#### Scenario: two rules of one id
- **WHEN** an `<audio id="commentary">` rule and a `<subtitle id="commentary">` rule are in one
  ruleset
- **THEN** the ruleset is refused with `two rules are called commentary`

#### Scenario: an id spelled as a position
- **WHEN** a rule carries `id="#3"`
- **THEN** the ruleset is refused, saying `#3` is how an unnamed rule is named by its position

Pinned by: `Tests/SiloKitTests/RulesetFileTests.swift` (`aRuleThatCannotBeReadIsRefused`,
`aRuleIDNamesOneRule`), `Tests/SiloKitTests/ResolverTests.swift` (`theThreeRulesDecideAnEpisode`).

### Requirement: A rule tests only the facts of a closed vocabulary
A `<when>` SHALL name its fact with the `fact` attribute, and the fact SHALL be one of the
following, and no other. A fact is **text**, a **number** or a **flag** (`true` or `false`). The
file facts are visible to a rule of every scope; a stream fact is visible only to rules of its own
scope, where it describes the stream being decided.

| Fact | Scope | Shape | Values | Comes from |
|---|---|---|---|---|
| `kind` | file | text | what the item is: `episode`, `movie`, or, for an extra, one of the types SmdKit names for extras — `featurette`, `behindTheScenes`, `deletedScene`, `interview`, `trailer`, `scene`, `short`, `clip`, `themeSong`, `themeVideo` — or another type the container gives | the binding's item |
| `extra` | file | flag | whether the item is an extra: held in its container's extras rather than in a sequence, whatever its `kind` | the binding's item's place in its container |
| `profile` | file | text | the profile of the output being made, such as `mobile`; absent for the unqualified output | the output being resolved |
| `format` | file | text | the physical medium the source came from: `dvd`, `bluray` or `uhd`; absent for one that came from none | the first segment's input spec's `medium` |
| `duration` | file | number | seconds | the binding's joined spans |
| `video.codec` | video | text | the codec as `ffmpeg` names it: `h264`, `hevc`, `mpeg2video`, … | the input spec |
| `video.width` | video | number | pixels | the input spec |
| `video.height` | video | number | pixels | the input spec |
| `video.frameRate` | video | number | frames a second, such as `23.976` or `25` | the input spec |
| `video.interlaced` | video | flag | whether the stream is interlaced | the input spec |
| `video.hdr` | video | text | `hdr10` or `hlg`; absent for SDR video | derived from the input spec's transfer characteristic |
| `video.bitDepth` | video | number | bits per sample, such as `8` or `10` | the input spec |
| `audio.index` | audio | number | the stream's place from one among the joined media's audio streams, as `<track>` and the feature map count it | the input spec's order |
| `audio.codec` | audio | text | the codec as `ffmpeg` names it: `truehd`, `dts`, `ac3`, `eac3`, `aac`, `flac`, `pcm_s24le`, … | the input spec |
| `audio.lossless` | audio | flag | whether the stream is lossless: TrueHD, MLP, FLAC, ALAC, WavPack, TTA, APE, any PCM, and DTS-HD Master Audio | derived from the codec and its profile |
| `audio.channels` | audio | number | channel count, such as `2` or `6` | the input spec |
| `audio.language` | audio | text | the language, as the shortest ISO 639 code for it: `en`, `fr`, `es`, `yue` | the primary language subtag of the input spec's language tag |
| `audio.script` | audio | text | the script, in title case, such as `Latn` or `Hant`; absent when the tag names none | the script subtag of the input spec's language tag |
| `audio.region` | audio | text | the region, such as `GB`, `BR` or `419`; absent when the tag names none | the region subtag of the input spec's language tag |
| `audio.role` | audio | text | what the stream is for: `main`, `commentary`, `isolatedMusic`, `descriptive` or `other` | derived from the binding's feature map, then the input spec's marks |
| `audio.core` | audio | flag | whether the stream is the lossy core extracted from inside a lossless track | derived from the input spec's `coreOf` |
| `audio.original` | audio | flag | whether the stream is in the language its title was made in; absent when either language is unknown | derived from the input spec's language tag and the binding's original language |
| `subtitle.index` | subtitle | number | as `audio.index`, among the subtitle streams | as `audio.index` |
| `subtitle.codec` | subtitle | text | the codec as `ffmpeg` names it: `hdmv_pgs_subtitle`, `dvd_subtitle`, `subrip`, … | the input spec |
| `subtitle.language` | subtitle | text | as `audio.language` | as `audio.language` |
| `subtitle.script` | subtitle | text | as `audio.script` | as `audio.script` |
| `subtitle.region` | subtitle | text | as `audio.region` | as `audio.region` |
| `subtitle.forced` | subtitle | flag | whether the stream carries only forced subtitles | derived from the input spec's `forced` mark |

A fact the source does not have — no `kind` where nothing names one, no `video.hdr` on SDR video,
no language tag — is **absent**. What an input spec holds is specified in
[input-specs](../input-specs/spec.md), and how each fact is derived from it in
[recipes](../recipes/spec.md).

#### Scenario: a file fact in a stream's rule
- **WHEN** a `<video>` rule carries `<when fact="profile" is="mobile"/>`
- **THEN** the ruleset reads, and the condition tests the profile the file is being made into

#### Scenario: a fact the vocabulary does not have
- **WHEN** a rule carries `<when fact="audio.bitrate" is="1"/>`
- **THEN** the ruleset is refused, saying `audio.bitrate` is not a fact a rule can test

#### Scenario: a stream fact in another scope's rule
- **WHEN** an `<audio>` rule carries `<when fact="video.width" lt="1000"/>`
- **THEN** the ruleset is refused, saying `video.width` cannot be tested in an `<audio>` rule

#### Scenario: one Spanish dub of two
- **WHEN** an `<audio>` rule carries `<when fact="audio.language" is="es"/>` and
  `<when fact="audio.region" is="419"/>`, and a source has audio tagged `es-419` and `es-ES`
- **THEN** the rule holds for the first stream and not the second

#### Scenario: an extra by where it is filed
- **WHEN** a `<video>` rule carries `<when fact="extra" is="true"/>`, and one binding's item is held in
  its container's extras with the type `movie`, and another's in a sequence with the type `movie`
- **THEN** the rule holds for the first item's video and not the second's

#### Scenario: one stream by its index
- **WHEN** an `<audio>` rule carries `<when fact="audio.index" is="2"/>`, and an entry has three audio
  streams
- **THEN** the rule holds for the second audio stream and for no other

Pinned by: `Tests/SiloKitTests/RulesetFileTests.swift` (`aRuleThatCannotBeReadIsRefused`,
`aRulesetSurvivesTheFile`), `Tests/SiloKitTests/FactsTests.swift`
(`losslessIsAFunctionOfCodecAndProfile`), `Tests/SiloKitTests/BindingTests.swift` (`factsAreDerivedFromWhatWasObserved`), `Tests/SiloKitTests/LayerTests.swift` (`aRulePicksOneStreamByItsIndex`),
`Tests/SiloTests/BindingRulesTests.swift` (`anExtraIsWhereItsContainerFilesItWhateverItsKind`).
`Tests/SiloKitTests/BindingTests.swift` (`aStreamIsOriginalInTheLanguageItsTitleWasMadeIn`), for `audio.original`.

### Requirement: A condition applies exactly one of seven operators
A `<when>` SHALL carry exactly one operator attribute besides `fact`:

| Operator | Holds when the fact | Facts |
|---|---|---|
| `is="v"` | equals `v` | any |
| `ne="v"` | does not equal `v`, or is absent | any |
| `in="a,b,c"` | equals one of the comma-separated values, each trimmed of spaces | any |
| `lt="n"`, `le="n"`, `gt="n"`, `ge="n"` | is less than, at most, greater than, at least the number `n` | numbers only |

Equality SHALL follow the fact's shape: text compares as text, exactly and case-sensitively; a
number compares as a number when the value is one, so `video.width is="1920"` holds for a width
of 1920 and `video.frameRate is="25"` for a rate of 25.0; a flag equals `true` or `false`. An
absent fact SHALL hold for `ne` and for no other operator. When a fact's values are a closed set
(`format`, `video.hdr`, `audio.role`, and the flags, which are `true` or `false`), a value `is`,
`ne` or `in` names SHALL be one of them, and a condition naming a value its fact never takes SHALL
be refused, since it would be read and never hold. A fact whose values are open, such as
`audio.codec`, takes any value.

A `<when>` with no operator or with more than one, an ordering operator on a fact that is not a
number, and an ordering operator whose value is not a number SHALL each be refused.

#### Scenario: an absent fact holds only for ne
- **WHEN** an SDR video stream is tested by `<when fact="video.hdr" is="hdr10"/>` and by
  `<when fact="video.hdr" ne="hdr10"/>`
- **THEN** the first does not hold and the second does

#### Scenario: a number compares as a number
- **WHEN** a stream at 25 frames a second is tested by `<when fact="video.frameRate" ge="29.97"/>`
  and by `<when fact="video.frameRate" is="25"/>`
- **THEN** the first does not hold and the second does

#### Scenario: two operators on one condition
- **WHEN** a rule named `r` carries `<when fact="audio.codec" is="ac3" ne="dts"/>`
- **THEN** the ruleset is refused, saying rule `r`'s condition on `audio.codec` needs exactly one
  operator

#### Scenario: a value its fact never takes
- **WHEN** a rule carries `<when fact="video.hdr" is="hdr"/>`
- **THEN** the ruleset is refused, saying `hdr` is not a value `video.hdr` takes, and naming
  `hdr10` and `hlg`

#### Scenario: an ordering operator on text
- **WHEN** a rule carries `<when fact="audio.codec" lt="1"/>`
- **THEN** the ruleset is refused, saying `audio.codec` is not a number and cannot be compared
  with `lt`

Pinned by: `Tests/SiloKitTests/RulesetFileTests.swift` (`aRuleThatCannotBeReadIsRefused`,
`aValueItsFactNeverTakesIsRefused`, `aValueItsFactCanTakeIsRead`),
`Tests/SiloKitTests/FactsTests.swift` (`anAbsentFactMatchesNothingExceptNotEqual`).

### Requirement: An action copies, drops or re-encodes the stream
A rule's action SHALL be one of three. `<copy/>` keeps the stream in the output exactly as it is
in the source. `<drop/>` leaves the stream out of the output, and every later stream of its kind
moves up one place. `<encode codec="…">` keeps the stream, re-encoded with the encoder `codec`
names as `ffmpeg` names its encoders — `libx264`, `libx265`, `flac`, `aac` — and the settings the
element carries. `codec` SHALL be required. The encoders a ruleset's actions name are what a node's
`ffmpeg` must have to take on a file made by it.

#### Scenario: a dropped stream moves the rest up
- **WHEN** a file's first of three audio streams is decided by a `<drop/>` rule and the other two
  by `<copy/>`
- **THEN** the output has two audio streams, the source's second and third, as its first and
  second

#### Scenario: an encode without a codec
- **WHEN** a rule's action is `<encode/>`
- **THEN** the ruleset is refused, saying `<encode>` is missing its `codec` attribute

Pinned by: `Tests/SiloKitTests/ResolverTests.swift`
(`aDroppedStreamRenumbersWhatFollowsAndWarnsAboutAMappedOne`),
`Tests/SiloKitTests/RulesetFileTests.swift` (`aRuleThatCannotBeReadIsRefused`).

### Requirement: An encode's settings are ffmpeg's, named for what they do
`<encode>` SHALL accept these optional attributes, each applied to the one output stream being
encoded:

| Attribute | Means | Value | `ffmpeg` option |
|---|---|---|---|
| `preset` | the encoder's speed-for-size preset | text, such as `slow` | `-preset` |
| `crf` | constant-quality target, lower is better | integer | `-crf` |
| `bitrate` | target bitrate | as `ffmpeg` takes it, such as `160k` | `-b` |
| `channels` | down- or up-mix to this many channels | integer | `-ac` |
| `pixelFormat` | the output pixel format | such as `yuv420p` | `-pix_fmt` |

and these optional children, applied in document order as one filter chain:

| Child | Means |
|---|---|
| `<deinterlace mode="auto"/>` | deinterlace the frames the stream marks interlaced; `mode` defaults to `auto` |
| `<deinterlace mode="always"/>` | deinterlace every frame |
| `<scale width="…" height="…"/>` | resize; a dimension left out follows the other, keeping the aspect ratio, and at least one is given |
| `<filter>text</filter>` | an `ffmpeg` filter written out, for one no element names; never empty |

plus any number of `<option name="…" value="…"/>` children, each handed to `ffmpeg` as
`-<name> <value>` for the stream — the way to reach an encoder setting that has no attribute, such
as FLAC's `compression_level`. Two options of one name SHALL keep the last. An integer attribute
whose value is not an integer, a deinterlace mode other than `auto` or `always`, a `<scale/>` with
neither `width` nor `height`, and a `<filter>` with nothing in it SHALL be refused. Text values are not checked when the ruleset is read; `ffmpeg` judges them when it runs.
How the settings become one `ffmpeg` invocation is [encoding](../encoding/spec.md)'s.

#### Scenario: an extra made small
- **WHEN** a `<video>` rule's action is
  `<encode codec="libx264" preset="slow" crf="22" pixelFormat="yuv420p"><deinterlace/></encode>`
  and it decides an interlaced stream
- **THEN** the stream is encoded with `libx264` at preset `slow`, CRF 22 and pixel format
  `yuv420p`, deinterlacing the frames marked interlaced

#### Scenario: an option with no attribute of its own
- **WHEN** an `<audio>` rule's action is
  `<encode codec="flac"><option name="compression_level" value="8"/></encode>`
- **THEN** the stream is encoded as FLAC with `-compression_level 8`

#### Scenario: a deinterlace mode the reader does not know
- **WHEN** an encode carries `<deinterlace mode="sometimes"/>`
- **THEN** the ruleset is refused, naming the `mode` attribute and the value `sometimes`

#### Scenario: a scale with no size
- **WHEN** an encode carries `<scale/>`
- **THEN** the ruleset is refused with `<scale> needs a width, a height or both`

#### Scenario: an empty filter
- **WHEN** an encode carries `<filter></filter>`
- **THEN** the ruleset is refused with `<filter> has no filter in it`

Pinned by: `Tests/SiloKitTests/RulesetFileTests.swift` (`aRulesetSurvivesTheFile`),
`Tests/EncoderTests/ArgumentsTests.swift` (`theRecipeIsTheArgumentList`,
`aReencodedVideoCarriesItsFilters`); the refusals by `Tests/SiloKitTests/RulesetFileTests.swift`
(`aRuleThatCannotBeReadIsRefused`, `aValueFfmpegWouldFailOnIsRefusedWhenRead`).

### Requirement: For each stream, the first matching rule of its scope decides
A ruleset SHALL decide a file's streams one at a time: the video stream, then each audio stream,
then each subtitle stream, each in the file's order. For each, the rules of the stream's scope
SHALL be tried in document order, and the first whose conditions all hold decides; later rules of
the scope are not consulted. Order is the only precedence: a more specific rule written after a
more general one never decides. A rule with no conditions, written last in its scope, is therefore
that scope's catch-all. Only a file's first video stream is decided; a file with more than one
video stream has the others left out of the output, and is told so as a hint.

#### Scenario: order, not specificity
- **WHEN** an audio scope holds a rule matching every lossless stream, encoding it as FLAC,
  followed by a rule matching lossless commentaries, encoding them as AAC, and a lossless
  commentary is decided
- **THEN** it is encoded as FLAC by the first rule, and the second never decides a stream

#### Scenario: the catch-all takes what falls through
- **WHEN** an audio scope holds a commentary rule and then `<audio><copy/></audio>`, and a file
  has a main mix and a commentary
- **THEN** the commentary is decided by the commentary rule and the main mix is copied by the
  catch-all

Pinned by: `Tests/SiloKitTests/ResolverTests.swift` (`theFirstMatchingRuleWins`,
`theThreeRulesDecideAnEpisode`).

### Requirement: A stream no rule decides stops the file
A stream that no rule of its scope decides SHALL fail the whole resolution, never be copied,
dropped or guessed past. The failure SHALL read `no rule decides <kind> <n> (<facts>)`, where
`<n>` is the stream's place from one among streams of its kind and `<facts>` describes it: a video
stream as its codec and size, then `interlaced` and its HDR kind where they apply; an audio stream
as its codec, its profile where it has one, its channel count as `<n>ch`, its language tag or `und`,
its role, then `lossless` and `core` where they apply; a subtitle stream as its codec, its language tag
or `und`, then `forced` where it applies. That is enough to write the rule that would have decided
it.

#### Scenario: a ruleset with no video rule
- **WHEN** a ruleset holds audio and subtitle rules only, and decides a file whose video is H.264
  at 1920 by 1080, progressive and SDR
- **THEN** resolution fails with `no rule decides video 1 (h264 1920x1080)`

#### Scenario: an audio stream that falls through
- **WHEN** a ruleset's only audio rule matches commentaries, and a file's third audio stream is a
  two-channel English AC-3 main mix with no profile
- **THEN** resolution fails with `no rule decides audio 3 (ac3 2ch en main)`

Pinned by: `Tests/SiloKitTests/ResolverTests.swift` (`aStreamNoRuleDecidesIsAnError`).

### Requirement: A document that cannot be read is refused whole
A document SHALL be read whole or refused whole, with the first thing wrong named; no part of a
refused document is used. It SHALL be refused, in these words, when:

| Case | Refusal |
|---|---|
| it is not well-formed XML, including a truncated document | `malformed XML: <reason>` |
| its root element is not `<ruleset>` | `the document is not rooted at <ruleset>` |
| its `format` is newer than the reader's | `ruleset format <n> is newer than this reader (1)` |
| a required attribute is missing | `<<element>> is missing its <attribute> attribute` |
| an integer, boolean, deinterlace mode or container is not one, or a format is below 1 | `<<element> <attribute>="<value>"> is not a value this reader accepts` |
| an element appears where the document has no such element | `<<name>> is not an element of a ruleset` |
| a fact is not in the vocabulary | `"<fact>" is not a fact a rule can test` |
| a stream fact is tested in another scope's rule | `"<fact>" cannot be tested in a <<scope>> rule` |
| a condition has no operator, or more than one | `rule <rule>: <when fact="<fact>"> needs exactly one of is, ne, in, lt, le, gt, ge` |
| an ordering operator is applied to a fact that is not a number | `"<fact>" is not a number and cannot be compared with <operator>` |
| a condition names a value its fact never takes | `"<value>" is not a value "<fact>" takes: <values>` |
| a rule has no action | `rule <rule> has no <copy/>, <drop/> or <encode>` |
| a rule has more than one action | `rule <rule> has more than one action` |
| a `<scale/>` has neither width nor height | `<scale> needs a width, a height or both` |
| a `<filter>` is empty | `<filter> has no filter in it` |
| two outputs have the same profile, or neither has one | `the profile <profile> is made twice`, or `the unqualified output is made twice` |
| two rules have the same `id` | `two rules are called <id>` |
| an `id` is `#` followed by digits | `<id> is how an unnamed rule is named by its position, and cannot be an id` |
| an element carries an attribute it does not have | `<attribute> is not an attribute of <<element>>` |

where `<rule>` is the rule's `id`, or `#n` when it has none, `n` its 1-based position among all the
rules of the document, as a recipe names it. An attribute the
reader does not know SHALL be refused, not ignored: a misspelt attribute would otherwise be read as
the default it was meant to change. What a source keeps is not an element of a ruleset: a
producer reads it from the rules, as the streams every output drops.

#### Scenario: an element the document does not have
- **WHEN** a ruleset's root holds a `<rule/>` element
- **THEN** it is refused with `<rule> is not an element of a ruleset`, not skipped

#### Scenario: what a source keeps is said by rules
- **WHEN** a ruleset's root holds an `<extraction subtitles="false"/>` element
- **THEN** it is refused with `<extraction> is not an element of a ruleset`

#### Scenario: a misspelt attribute
- **WHEN** a rule's action is `<encode codec="aac" bitrat="96k"/>`
- **THEN** it is refused with `bitrat is not an attribute of <encode>`, not encoded at the codec's
  default bitrate

#### Scenario: a truncated document
- **WHEN** the document is `<ruleset format="1" name="t"><audio>` and nothing more
- **THEN** it is refused as malformed XML, not read with its tags closed for it

#### Scenario: an unnamed rule is refused by its position
- **WHEN** the fifth rule of a document, counting every scope and not its outputs, has no `id` and
  no action
- **THEN** it is refused with `rule #5 has no <copy/>, <drop/> or <encode>`

Pinned by: `Tests/SiloKitTests/RulesetFileTests.swift` (`aDocumentThatIsNotARulesetIsRefused`,
`aRuleThatCannotBeReadIsRefused`, `anOutputMadeTwiceIsRefused`, `anUnnamedRuleIsRefusedByItsPosition`,
`anAttributeTheReaderDoesNotKnowIsRefused`).

### Requirement: A silo keeps each ruleset as the documents it was given
A silo SHALL keep its rulesets under `rulesets/<name>/<version>.xml` in its state directory — the
name the folder, the version the file's name — and SHALL keep each document's bytes exactly as
they were given, so a comment or a layout a person wrote survives. Reading a ruleset SHALL give the
document at the version asked for, or at the latest version when none is, and a ruleset read from
the store SHALL be named and numbered by where it was found.

#### Scenario: a stored version reads back byte for byte
- **WHEN** a document with a comment in it is stored as `household`, another document is stored
  as `household` after it, and version 1 is read back
- **THEN** the document returned is, byte for byte, the first document stored, comment included

Pinned by: `Tests/SiloTests/ServerTests.swift` (`rulesetsAreVersionedAndTheOperatorGateHolds`).

### Requirement: Every store is a new version the silo numbers, and a version is never rewritten
A store of a document whose bytes are those of the head of the branch it is stored on SHALL make no
version, and SHALL be answered as that head, decided under the lock versions are numbered under; while
a branch has no version of its own, its head is its base. Any other store SHALL be given the next
version of its name — the latest plus one across every branch of
the ruleset, or 1 for a new name — chosen and written under one lock, so no two stores receive the
same number and `name@version` names exactly one document whichever branch it is on. Each version
SHALL record its branch and its parent: the previous version on its branch, or the branch's base
for a branch's first version. A version SHALL NOT be rewritten: a file already on disk under the
number chosen is refused as already there. A document SHALL be read before it is stored, and a
document the reader refuses SHALL NOT be stored. A name that is empty, contains a `/`, or begins
with a `.` SHALL be refused. There is no way to delete, rename or replace a version: a recipe names
the version it was resolved against, and that version must still say what it said.

#### Scenario: two stores are numbered in order
- **WHEN** a document is stored as `household`, and then another
- **THEN** the first store is version 1, the second version 2, and the latest version of
  `household` is 2, both on the standard, and version 2's parent is version 1

#### Scenario: a document that is not a ruleset is not stored
- **WHEN** a document testing `<when fact="nope" is="1"/>` is stored
- **THEN** it is refused with `"nope" is not a fact a rule can test`, and no version is added

#### Scenario: a name a ruleset cannot have
- **WHEN** a document is stored as `.hidden`
- **THEN** it is refused, and nothing is written

#### Scenario: branches share the sequence
- **WHEN** `household` is at version 7 on the standard, a branch is started from version 7 and a
  document is stored on it, and then a document is stored on the standard
- **THEN** the branch's version is 8 with parent 7, and the standard's is 9 with parent 7

#### Scenario: the head's document stored again
- **WHEN** `household` is at version 4 on the standard, and version 4's document is stored on the
  standard again
- **THEN** the store is answered as version 4, and the latest version of `household` is still 4

Pinned by: `Tests/SiloTests/ServerTests.swift` (`rulesetsAreVersionedAndTheOperatorGateHolds`), `Tests/SiloStoreTests/RulesetBranchTests.swift` (`branchesShareTheSequenceAndEachVersionNamesItsParent`, `theHeadsDocumentStoredAgainIsTheHead`).
The name and already-there refusals are pinned by nothing yet.

### Requirement: The example ruleset is the one the design was written with
`Examples/household.xml` SHALL be a working ruleset: a `<video>`
rule `small-extras` that re-encodes the video of an extra, by the `extra` fact, narrower than 576 pixels with `libx264`
at preset `slow`, CRF 22 and `yuv420p`, deinterlacing what is marked interlaced; an `<audio>` rule
`lossless-main` that encodes a lossless stream that is not a commentary as FLAC; an `<audio>` rule
`commentary` that encodes a commentary as two-channel AAC at 160k; a condition-less copy rule for
each scope, last; and output `mkv`.

#### Scenario: the example reads as described
- **WHEN** `Examples/household.xml` is read
- **THEN** it is a ruleset of those six rules in that order, and its three copy rules are named
  `#4`, `#5` and `#6`

Pinned by: `Tests/SiloKitTests/RulesetFileTests.swift` (`theExampleFileIsTheProposalsRules`).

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

### Requirement: An entry's rules are a stack of layers, nearest first
The rules that decide an entry SHALL be a stack of layers: every layer the entry has, nearest first,
as the requirements on each kind of layer place them, and last the ruleset applied, at the version
resolved. A container with no sidecar, or whose sidecar has no `<rules>`, contributes no layer. For
each stream, the rules of the stream's scope SHALL be tried layer by layer, and within a layer in
document order; the first that matches decides, and no later rule in any layer is consulted. Every
output SHALL be resolved through the same stack, with `profile` set to its profile. The outputs SHALL be the applied ruleset's alone.

#### Scenario: a container's rule speaks first
- **WHEN** the ruleset applied encodes every lossless audio stream as FLAC, the item's container has
  one rule copying lossless audio, and the entry has one lossless audio stream and one lossy one
- **THEN** the lossless stream is copied by the container's rule, and the lossy stream falls
  through to the ruleset's rules

#### Scenario: the nearer container wins
- **WHEN** a serial's rules copy commentaries, the series holding it has rules dropping them, and an
  episode of the serial has a commentary
- **THEN** the commentary is copied by the serial's rule

#### Scenario: a condition-less container rule ends its scope
- **WHEN** a container's rules hold `<audio><copy/></audio>`
- **THEN** every audio stream of every item below it is copied, and no audio rule of the ruleset
  applied decides any of them

Pinned by: `Tests/SiloKitTests/LayerTests.swift` (`aContainersRuleSpeaksFirstAndTheRestFallThrough`, `theNearerContainerWins`, `aConditionlessContainerRuleEndsItsScope`).

### Requirement: A binding's own rules are the nearest layer
A binding's rules, versioned as a container's are and read from their version files exactly as a
container's are, SHALL be the nearest layer of the stack of any entry made from the binding, ahead of
every container's. A binding with no rules SHALL contribute no layer. A rule in a binding's rules
SHALL be written as any rule is, and is what a person's decision about that one entry is.

#### Scenario: a binding's rule speaks first
- **WHEN** the item's container has a rule encoding lossless audio as FLAC, and the binding's rules
  hold `<audio><when fact="audio.index" is="1"/><copy/></audio>`
- **THEN** the entry's first audio stream is copied by the binding's rule, and its other lossless
  audio streams are encoded by the container's

Pinned by: `Tests/SiloTests/BindingRulesTests.swift` (`aBindingsRuleSpeaksAheadOfEveryContainers`).

### Requirement: A ruleset has a standard and branches
Every ruleset SHALL have a branch named `standard`, and every version stored without naming a
branch SHALL be on it. A branch SHALL be started from a version of the standard, its base, under a
name unique within the ruleset that is not `standard` and follows a ruleset name's rules; it SHALL
hold versions of its own, and its head is its latest version, or its base while it has none. A
branch SHALL record the standard version it is up to date with, which starts as its base and moves
only when a version stored on the branch declares a later one.

#### Scenario: a store with no branch
- **WHEN** a document is stored as `household` naming no branch
- **THEN** it is the standard's next version

#### Scenario: a new branch before any store
- **WHEN** a branch `trial` is started from `household@7`
- **THEN** its head is `household@7` and it is up to date with version 7

Pinned by: `Tests/SiloStoreTests/RulesetBranchTests.swift` (`branchesShareTheSequenceAndEachVersionNamesItsParent`).

### Requirement: Promotion makes a branch's head the standard's next version, and never merges
Promoting a branch SHALL store its head's document as the standard's next version, its parent the
standard's head and recording the branch head it came from, and SHALL close the branch: a closed
branch takes no store and no application. Promoting a branch already closed by its promotion SHALL
store nothing, and SHALL answer the standard version recorded as promoted from the branch's head. Promotion SHALL be refused, naming the versions, when the
standard has versions later than the one the branch is up to date with, and SHALL store nothing;
the branch is brought up to date by storing a version on it that declares the standard's head.

#### Scenario: a promotion over the standard's head
- **WHEN** branch `trial`, started from version 7 and holding version 8, is promoted while the
  standard's head is 7
- **THEN** version 9 is stored on the standard with version 8's document, parent 7, promoted from
  8, and `trial` is closed

#### Scenario: the standard moved on
- **WHEN** the standard gained version 9 after `trial` was started from version 7, and `trial` is
  promoted
- **THEN** the promotion is refused naming version 9, and nothing is stored

#### Scenario: brought up to date
- **WHEN** `trial` is refused for not taking in version 9, a document is stored on it declaring that
  it is up to date with version 9, and `trial` is promoted again
- **THEN** the standard's next version is stored with that document, and `trial` is closed

#### Scenario: promoted again
- **WHEN** `trial`, holding version 8, has been promoted as version 9, and is promoted again
- **THEN** the promotion answers version 9, and nothing is stored

Pinned by: `Tests/SiloStoreTests/RulesetBranchTests.swift` (`promotionIsAFastForwardRefusedOverWhatTheBranchHasNotTakenIn`, `aStraightPromotionOverTheStandardsHead`).

### Requirement: A ruleset's document is edited element by element, and what an edit does not touch stays as written
SiloKit SHALL read a ruleset's document keeping the range in its text of each rule and each output,
with the comments immediately before it, and SHALL edit the document by splicing: adding a rule after
its scope's last rule, or an output after the last output, written in the indentation of its
neighbours; replacing one; moving a rule within its scope, its comments with it; and deleting one, its
comments with it. An edit SHALL change only the
characters of the ranges it touches and the text it puts in their place, and the document SHALL then
read as the ruleset with that change made. An edit SHALL NOT be offered on a document the reader
refuses.

#### Scenario: a move leaves everything else as it was
- **WHEN** a document's commentary rule, with a comment above it, is moved before the lossless rule
- **THEN** the document reads with the two rules swapped, the comment above the commentary rule still,
  and every other character as it was

#### Scenario: an edit beside a comment
- **WHEN** a rule's bitrate is changed in a document with a comment between that rule and the next
- **THEN** the comment, and the blank lines around it, are as they were

Pinned by: `Tests/SiloKitTests/RulesetTextTests.swift` (`everyRuleAndOutputIsFoundWithItsComments`,
`aMoveLeavesEverythingElseAsItWas`, `anEditBesideACommentLeavesTheCommentAsItWas`,
`anAddedRuleTakesItsNeighboursIndentation`, `aDeletionTakesItsCommentsWithIt`,
`aDocumentTheReaderRefusesOffersNoEdit`).

### Requirement: A video encode may take two passes
An `<encode>` MAY carry `passes`, whose only value SHALL be `2`: the video is measured by a first pass and
encoded to its `bitrate` by a second. Without it an encode takes one pass. The document SHALL be refused, in
these words, when:

| Case | Refusal |
|---|---|
| `passes` is anything but `2` | `<encode passes="<value>"> is not a value this reader accepts` |
| the rule is an audio or a subtitle rule | `rule <rule>: only a video encode takes two passes` |
| the encode has a `crf` | `rule <rule>: two passes aim at a bitrate, and take no crf` |
| the encode has no `bitrate` | `rule <rule>: two passes need a bitrate` |
| the codec is neither `libx264` nor `libx265` | `rule <rule>: two passes are made with libx264 or libx265, not <codec>` |

#### Scenario: an average bitrate in two passes
- **WHEN** a `<video>` rule's action is `<encode codec="libx265" preset="fast" bitrate="15000k" passes="2"/>`
- **THEN** the ruleset reads, and a stream the rule decides is encoded in two passes at 15000k

#### Scenario: two passes at a constant quality
- **WHEN** a `<video>` rule named `film` encodes with `crf="20" passes="2"`
- **THEN** the ruleset is refused with `rule film: two passes aim at a bitrate, and take no crf`

#### Scenario: an encoder that is not known to take them
- **WHEN** a `<video>` rule named `film` encodes with `codec="hevc_videotoolbox" bitrate="8000k" passes="2"`
- **THEN** the ruleset is refused with
  `rule film: two passes are made with libx264 or libx265, not hevc_videotoolbox`

Pinned by: `Tests/SiloKitTests/RulesetFileTests.swift` (`aVideoEncodeMayTakeTwoPasses`,
`twoPassesThatCannotBeMadeAreRefused`).

### Requirement: An output may ask for its best audio track to be the default
An `<output>` MAY carry `defaultAudio`, whose only value SHALL be `best`: the output's default audio stream is
chosen as [recipes](../recipes/spec.md) describes. Any other value SHALL be refused as a value the reader does
not accept. Without it, the output's streams keep the source's `default` flags.

#### Scenario: the best track asked for
- **WHEN** a ruleset holds `<output container="mkv" defaultAudio="best"/>`
- **THEN** it reads, and each recipe made for that output has its default audio stream chosen

#### Scenario: a value it does not take
- **WHEN** a ruleset holds `<output defaultAudio="first"/>`
- **THEN** it is refused with `<output defaultAudio="first"> is not a value this reader accepts`

Pinned by: `Tests/SiloKitTests/RulesetFileTests.swift` (`anOutputMayAskForItsBestAudioTrack`).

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
