<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# Encoding

## Purpose

The encoding capability runs a recipe: `ffprobe` and `ffmpeg` located and driven as processes, the
recipe compiled to one argument list, progress reported as the encode runs, and the finished
output probed and checked against the layout the recipe promised — plus `silo-ctl encode`, which
drives one file through the whole loop with no server at all. This spec covers `Sources/Encoder`
and the `encode` command of `Sources/silo-ctl`; the recipe is specified in
[recipes](../recipes/spec.md), and the rules it comes from in [rulesets](../rulesets/spec.md).

Rationale: [Silo proposal — Encoding rules](../../../Proposals/Silo.md) — with an `ffmpeg` driver
and a command that encodes one file from one ruleset, the rules are useful before a server
exists.
Documentation: [README](../../../README.md).

## Requirements

### Requirement: ffmpeg and ffprobe are found in a fixed order and run as processes

Each tool SHALL be located by first consulting its environment variable — `FFMPEG_PATH` for
ffmpeg, `FFPROBE_PATH` for ffprobe — which must name an executable file; then the directories of
`PATH` in order; then `/opt/homebrew/bin`, `/usr/local/bin` and `/usr/bin`, so a launchd or GUI
process with the system's `PATH` still finds them. A tool found nowhere SHALL fail with
"`ffmpeg` was not found; set FFMPEG_PATH or put it on PATH" (likewise for `ffprobe`). Both tools
run as child processes whose standard output streams back a line at a time; neither is linked or
wrapped in-process.

#### Scenario: no ffmpeg anywhere
- **WHEN** `FFMPEG_PATH` is unset, no `PATH` entry holds an `ffmpeg`, and none of the three fallback folders does either
- **THEN** constructing the driver throws "ffmpeg was not found; set FFMPEG_PATH or put it on PATH"

Pinned by: nothing yet.

### Requirement: A recipe compiles to one ffmpeg argument list

`Recipe.ffmpegArguments(input:output:)` SHALL be a pure function giving the whole invocation. It
starts `-y -nostdin -hide_banner -loglevel error -progress pipe:1 -nostats -i <input>`, then
emits one `-map 0:<sourceAbsoluteIndex>` per layout stream in layout order, so the output's
stream order is the layout's. Every kept stream's options SHALL be addressed to it by its place
among output streams of its kind — `-c:a:1` is the output's second audio stream, whatever its
source was — using the specifier `v`, `a` or `s` and the zero-based output index. A copied stream
takes `-c:<specifier> copy`; a dropped stream contributes nothing; an encoded stream takes
`-c:<specifier> <codec>` plus `-preset`, `-crf`, `-b`, `-ac` and `-pix_fmt` options for the
settings that are set, its filters joined with commas into one `-filter:<specifier>` argument,
and each free option sorted by name as `-<name>:<specifier> <value>`. Filters SHALL be spelled
`yadif=deint=interlaced` for automatic deinterlacing, `yadif` for always, `scale=<w>:<h>` with
`-2` for an omitted dimension, and a custom filter as its own text. The list SHALL end
`-map_metadata 0 -map_chapters 0 -f matroska <output>`, or, given a chapters file, SHALL take it as
its second input, `-f ffmetadata -i <chapters>`, and end
`-map_metadata 0 -map_chapters 1 -f matroska <output>`. Only the `mkv`/`matroska` container is
exercised.

#### Scenario: the recipe is the argument list
- **WHEN** a recipe copies the video and subtitle, encodes audio 1 to flac with option `compression_level=8`, encodes audio 2 to aac at 160k stereo, and drops a DTS core
- **THEN** the list maps `0:0 0:1 0:3 0:4`, runs `-c:v:0 copy`, `-c:a:0 flac -compression_level:a:0 8`, `-c:a:1 aac -b:a:1 160k -ac:a:1 2` and `-c:s:0 copy`, and ends `-map_metadata 0 -map_chapters 0 -f matroska <output>`

#### Scenario: a re-encoded video carries its filters
- **WHEN** the small-extras rule encodes a 352x288 interlaced featurette
- **THEN** the video's arguments include `-preset:v:0 slow -crf:v:0 22 -pix_fmt:v:0 yuv420p -filter:v:0 yadif=deint=interlaced`

#### Scenario: chapters of its own
- **WHEN** a recipe runs with a chapters file
- **THEN** the file is the second input, every stream is still mapped from input 0, and the list ends
  `-map_metadata 0 -map_chapters 1 -f matroska <output>`

Pinned by: `Tests/EncoderTests/ArgumentsTests.swift` (`theRecipeIsTheArgumentList`, `aReencodedVideoCarriesItsFilters`, `chaptersOfItsOwnAreASecondInput`).

### Requirement: Progress is reported a block at a time as the encode runs

`ffmpeg` is invoked with `-progress pipe:1`, which writes blocks of `key=value` lines ending in a
`progress` line; one `EncodeProgress` SHALL be reported per block, carrying the block's `frame`,
`fps`, output time in seconds (`out_time_us` or `out_time_ms`, microseconds divided by a
million), `speed` as a plain number with its `x` stripped (a non-numeric speed such as `N/A`
reads as none), and `finished` true exactly when the block ends `progress=end`. Incoming bytes
SHALL be split into lines on both `\n` and `\r` across read boundaries, holding a partial last
line until it completes; the final partial line is delivered when the stream closes.

#### Scenario: one block becomes one report
- **WHEN** the lines `frame=10`, `fps=25.0`, `out_time_us=400000`, `speed=1.5x`, `progress=continue` arrive
- **THEN** one report comes back: frame 10, 25 fps, 0.4 seconds of output, speed 1.5, not finished

#### Scenario: the end of the encode
- **WHEN** a block ends `progress=end`
- **THEN** the report has `finished` true

Pinned by: `Tests/EncoderTests/ArgumentsTests.swift` (`progressBlocksBecomeReports`, `linesAreSplitAcrossChunks`), `Tests/EncoderTests/IntegrationTests.swift` (`aSampleIsEncodedToTheLayoutTheRecipePromised`).

### Requirement: A failing tool carries the tail of what it said

A tool exiting with a non-zero status SHALL throw `ToolError.failed` carrying the tool's name,
its exit status and the tail of what it wrote to standard error — the last 8 KB, kept so a long
run's failure message is its relevant end. Cancelling the awaiting task SHALL terminate the
child process, so a cancelled encode does not run on. A task already cancelled when the tool would
start SHALL throw `CancellationError` without starting it, and a cancel that lands while the
process is being started SHALL terminate it once it has started.

#### Scenario: ffmpeg fails on a missing input
- **WHEN** ffmpeg is run against `/nonexistent/file.mkv`
- **THEN** it throws a `ToolError.failed` naming ffmpeg and its exit status, with ffmpeg's own error in the message

#### Scenario: a tool cancelled before it starts is never started
- **WHEN** a tool that would sleep for thirty seconds is run from a task that is already cancelled
- **THEN** the run throws `CancellationError` at once and the tool never runs

#### Scenario: cancelling a running tool terminates it
- **WHEN** the task awaiting a tool that sleeps for thirty seconds is cancelled while the tool runs
- **THEN** the tool is terminated and the run returns at once with a non-zero status

Pinned by: `Tests/EncoderTests/IntegrationTests.swift` (`aFailureCarriesWhatFFmpegSaid`),
`Tests/EncoderTests/ProcessRunnerTests.swift` (`aRunFromACancelledTaskStartsNothing`,
`cancellingARunTerminatesTheTool`).

### Requirement: ffprobe's JSON is reduced to a probed source

`ffprobe` SHALL be run as `-v error -print_format json -show_format -show_streams -show_chapters <file>` and its
output reduced to a `ProbedSource` by a pure function, so the reduction is testable on a captured
document with no `ffprobe` present. `codec_type` maps to the stream kinds video, audio, subtitle,
data and attachment, anything else to `other`; `disposition` entries with a non-zero value become
the stream's set of dispositions; `language` and `title` come from the stream's tags in either
letter-case; the frame rate comes from `avg_frame_rate` then `r_frame_rate`, kept as the fraction
`ffprobe` reports — `30000/1001` stays `30000/1001` — with `0/0` read as no rate at all; each
chapter's start comes from its `start_time` and its title from its tags, in the order `ffprobe`
lists them; the duration comes from the format object.
Output that does not decode SHALL throw `ToolError.unreadableOutput` naming `ffprobe`.

#### Scenario: the document is reduced to what facts need
- **WHEN** a probe document holds an h264 progressive stream tagged `language=eng`, a DTS-HD MA track, an AC-3 track tagged `LANGUAGE=eng` and `TITLE=Commentary` with disposition `comment=1`, a forced PGS subtitle and a ttf attachment
- **THEN** the probed source has five streams with the right kinds and dispositions, reads the upper-case tags, keeps the `DTS-HD MA` profile, and takes the duration 1500.32 from the format

#### Scenario: chapters from the probe
- **WHEN** a probe document lists two chapters starting at 0 and 1497.6 seconds, the first titled `Part One`
- **THEN** the probed source has those two chapters, in that order, the first titled `Part One`

#### Scenario: 0/0 is no rate, not a rate of zero
- **WHEN** a stream reports `avg_frame_rate` `0/0`
- **THEN** its frame rate is nil

#### Scenario: something that is not ffprobe's output
- **WHEN** the output is not JSON
- **THEN** `ToolError.unreadableOutput` is thrown

Pinned by: `Tests/EncoderTests/ProbeParsingTests.swift` (`theDocumentIsReducedToWhatFactsNeed`, `aFractionalRateIsAFraction`, `somethingThatIsNotFFprobesOutputIsRefused`).

### Requirement: The encoded output is verified against the recipe's layout

The finished output SHALL be probed and compared against the recipe's layout: the same video,
audio and subtitle streams in the same order (attachments and data streams are ignored), and,
where the expected codec is known, the same codec — the source's own for a copy, the encoder's
output name from a fixed table for an encode (`libx264` and the other h264 encoders read back as
`h264`, the HEVC encoders as `hevc`, `aac` as `aac`, `flac` as `flac`, `dca` as `dts`, and so
on). An encoder the table does not know is not checked — not checked, never counted wrong. Every
disagreement SHALL be a `LayoutMismatch` reading `stream <position>: expected <kind or kind and
codec>, found <what the probe saw or nothing>`, a stream the layout did not expect is a mismatch
that expects nothing, and the comparison SHALL NOT silently pass any extra or missing stream.
Because the sidecar's `<track>` indices are computed from the layout, any mismatch fails the
encode; a file that fails is never treated as the promised presentation.

#### Scenario: the output matches what the recipe promised
- **WHEN** the probed output is h264, flac, aac, PGS in layout order, plus a font attachment
- **THEN** verification finds no mismatches

#### Scenario: the output is renumbered, wrong and long
- **WHEN** the two audio streams come back swapped as aac then flac and an extra AC-3 stream follows
- **THEN** the mismatches are "stream 1: expected audio flac, found audio aac", "stream 2: expected audio aac, found audio flac" and "stream 4: expected nothing, found audio ac3"

#### Scenario: the output is short and the wrong codec
- **WHEN** the probe returns a single hevc video stream
- **THEN** the mismatches are "stream 0: expected video h264, found video hevc" and "found nothing" for each of the three streams that follow

Pinned by: `Tests/EncoderTests/ArgumentsTests.swift` (`theLayoutIsVerifiedAgainstAProbe`), `Tests/EncoderTests/IntegrationTests.swift` (`aSampleIsEncodedToTheLayoutTheRecipePromised`).

### Requirement: The tool's build and encoders are readable

The driver's `version()` SHALL return the first line of `ffmpeg -version` — what a node reports
as the build it runs — and `encoders()` SHALL return the encoder names listed by
`ffmpeg -encoders`, parsed from the lines after the table's header.

#### Scenario: the encoders a node can use
- **WHEN** `encoders()` runs against a real ffmpeg
- **THEN** the set contains at least `flac` and `aac`

Pinned by: `Tests/EncoderTests/IntegrationTests.swift` (`theEncodersAreListed`). `version()` is pinned by nothing yet.

### Requirement: silo-ctl encode resolves, shows, runs and verifies one file

`silo-ctl encode` SHALL encode one file from one ruleset with no server: it takes `--ruleset
<path>` (required), an optional `--input <json file>` holding the input's input spec, an optional
`--profile` naming which of the ruleset's outputs to make — the unqualified one when left out — and
the binding as the command line knows it — `--kind`, `--extra`, which makes the `extra` fact true and
false when left out, `--format dvd|bluray|uhd`, the medium the plain-file producer cannot know, and
repeatable `--commentary`, `--descriptive` and `--music` stream numbers counted from one among
audio, of which commentary and music also map the features `commentary` and `music` — then the
positional input and output paths, the output required unless `--dry-run` is given. Without
`--input` it SHALL describe the input with the plain-file producer. A `--profile` the ruleset has no
output for SHALL be refused, naming the outputs it has. It SHALL then derive the facts,
resolve the recipe and print the decision before anything is encoded: the ruleset's name, one line
per decision as `<kind> <index>  <facts> -> copy|drop|encode <codec> (<rule>)` with the output
placement `=> <kind> <n>` for kept streams, then the feature map as `track <feature> -> audio <n>`
lines with the track indices renumbered to the output — or, with `--json`, the recipe as
pretty-printed JSON. Fact hints SHALL print as `hint:` lines and the recipe's warnings as
`warning:` lines. A stream no rule decides SHALL print the hints and `error: no rule decides …` to
standard error and exit failing. Then — unless `--dry-run` — it SHALL run the encode with a
progress line on standard error, re-probe the output, verify it against the layout and print
`layout verified: <n> streams as the recipe promised`, or print each `layout mismatch:` to standard
error and exit failing.

#### Scenario: dry run shows the recipe and encodes nothing
- **WHEN** `silo-ctl encode --ruleset Examples/household.xml --kind featurette --extra --dry-run in.mkv` runs
- **THEN** the input is described by the plain-file producer, the decision table prints, and no
  output path is required and no encode happens

#### Scenario: the output is required to encode
- **WHEN** the command runs without `--dry-run` and without an output path
- **THEN** it is refused with "an output path is required unless --dry-run is given"

#### Scenario: the layout does not come back as promised
- **WHEN** verification finds a mismatch after the encode
- **THEN** each mismatch prints as a `layout mismatch:` line and the command exits failing

#### Scenario: a spec from another producer
- **WHEN** the command runs with `--input spec.json` naming a spec whose second audio stream is
  marked `commentary`
- **THEN** that stream's role is commentary, and the file is not probed to describe it

Pinned by: nothing yet.

### Requirement: Several segments, or part of one, are one concat input
A recipe run on one whole segment SHALL take that segment's file as its input, as the argument list
describes. A recipe run on several segments, or on a span of one, SHALL take as its one input a
concat list, given as `-f concat -safe 0 -i <list>` in place of `-i <input>`, the list holding a
`file` line for each segment in order and, for a segment with a span, `inpoint` and `outpoint` lines
of its span's start and end in seconds; the rest of the argument list is as for one file, so stream
indices are the joined media's. A stream the recipe copies is cut where the span's points fall on
it, which for a span of chapters is where the source divides itself.

#### Scenario: an episode out of a play-all title
- **WHEN** a recipe runs on one segment spanning 1497.6 to 2995.2 seconds of `title.mkv`
- **THEN** the input is a concat list naming `title.mkv` with `inpoint 1497.6` and `outpoint 2995.2`

#### Scenario: a film across two discs
- **WHEN** a recipe runs on two whole segments, `disc1.mkv` then `disc2.mkv`
- **THEN** the input is a concat list naming `disc1.mkv` then `disc2.mkv`, with no points

Pinned by: `Tests/EncoderTests/ArgumentsTests.swift` (`severalSegmentsOrASpanAreOneConcatInput`), `Tests/SiloTests/JobTests.swift` (`aSpanOfOneHeldSourceAndAWholeFetchedOneAreEncodedAsOneInput`, which encodes a span and a whole source through the list).

### Requirement: Chapters are written in ffmpeg's metadata format
The chapters given for an output SHALL be written as an `ffmetadata` file: `;FFMETADATA1`, then for
each chapter in order a `[CHAPTER]` section with `TIMEBASE=1/1000`, `START` and `END` in whole
milliseconds and, when it has one, its `title`, in which `=`, `;`, `#`, `\` and a newline are escaped
with a backslash. `END` SHALL always be written, the chapter's start standing in for an end that is not
known.

#### Scenario: a title with ffmpeg's own characters
- **WHEN** a chapter titled `A=B; #1 \ C` is written and the encode's output is probed
- **THEN** the output's chapter has that title exactly

Pinned by: `Tests/EncoderTests/ArgumentsTests.swift` (`chaptersOfItsOwnAreASecondInput`), `Tests/SiloTests/JobTests.swift` (`aSpanOfOneHeldSourceAndAWholeFetchedOneAreEncodedAsOneInput`, which probes the title back out of an encode).

### Requirement: An encode of two passes is two argument lists
A recipe whose video takes two passes SHALL give two argument lists, to be run in order, for a statistics
path given with the input and output; any other recipe SHALL give one, as before. The second list SHALL be
the recipe's one list with the second pass's options added to the video's. The first SHALL take the same
input, map the video stream alone, carry the same options for it with the first pass's in place of the
second's, take no chapters file, and end `-f null -`. The options SHALL be, addressed to `v:0`:

- for `libx264`, `-pass 1 -passlogfile <path> -fastfirstpass 0`, then `-pass 2 -passlogfile <path>`;
- for `libx265`, one `-x265-params` holding the rule's own `x265-params` option, when it has one, followed by
  `slow-firstpass=1`, `stats=<path>` and `pass=1`, then `pass=2`, joined by colons, a backslash, colon or
  quote in the path escaped.

`silo-ctl encode` SHALL run both lists, keeping the statistics in a temporary folder it removes.

#### Scenario: two passes with libx265
- **WHEN** a recipe encodes the video with `libx265`, `bitrate` `15000k`, two passes and the option
  `x265-params` of `aq-mode=3`, and encodes the audio as FLAC
- **THEN** the first list maps only the video, carries
  `-x265-params:v:0 aq-mode=3:slow-firstpass=1:stats=<path>:pass=1` and ends `-f null -`, and the second maps
  both streams, carries the same with `pass=2`, and ends with the output

#### Scenario: a path with a colon
- **WHEN** the statistics path is `/work/a:b/stats.log` and the encoder is `libx265`
- **THEN** the parameters carry `stats=/work/a\:b/stats.log`

#### Scenario: one pass
- **WHEN** a recipe's video is copied, or encoded with no `passes`
- **THEN** it gives one argument list, the same as it gave before

Pinned by: `Tests/EncoderTests/ArgumentsTests.swift` (`twoPassesAreTwoArgumentLists`), `Tests/EncoderTests/IntegrationTests.swift`
(`twoPassesMeasureAndThenEncode`, for what `ffmpeg` makes of them).

### Requirement: silo-ctl encode takes the original language
`silo-ctl encode` SHALL take an optional `--original-language`, a tag in the form a binding's is, and derive
each audio stream's `original` from it. A tag that is not canonical SHALL be refused before the input is read.

#### Scenario: a dub at the command line
- **WHEN** the command runs with `--original-language ja` on a file with audio tagged `ja` and `en`
- **THEN** the first stream's `original` is true and the second's false

Pinned by: nothing yet.

### Requirement: The default audio stream is flagged
For a recipe with a `defaultAudio`, the argument list SHALL carry, directly before `-map_metadata 0` and any
titles, `-disposition:a:<n> +default` for that stream and `-disposition:a:<n> -default` for every other audio
stream of the output, `<n>` its place among them from zero, whether the stream is copied or encoded, so that
each keeps its other flags. For a recipe without one the list SHALL carry none of these. `silo-ctl encode` SHALL
print the choice as `default -> audio <n>`, `<n>` its place in the output from one.

#### Scenario: the flag moved to a copied stream
- **WHEN** a recipe drops audio 1, makes FLAC of audio 2, copies audio 3, and its `defaultAudio` is 3
- **THEN** the list carries `-disposition:a:0 -default` and `-disposition:a:1 +default`

#### Scenario: another flag kept
- **WHEN** the source flags audio 1 `default` and audio 2 `comment`, and the recipe chooses audio 2
- **THEN** the output's audio 1 is not flagged `default`, and its audio 2 is flagged `default` and `comment`

Pinned by: `Tests/EncoderTests/ArgumentsTests.swift` (`theDefaultAudioStreamIsFlagged`),
`Tests/EncoderTests/IntegrationTests.swift` (`theDefaultFlagIsMovedAndTheOthersKept`). What `silo-ctl` prints is
pinned by nothing.

### Requirement: The output's tracks are titled
Given titles for the output's streams, the argument list SHALL carry
`-metadata:s:<specifier> title=<title>` for each, directly before `-map_metadata 0`, the specifier the
stream's kind and place as its other options have it, and the title empty for a stream that is to have
none, which removes the source's. Given no titles, the list SHALL carry none of these, and the source's
titles are copied.

#### Scenario: one title given and one removed
- **WHEN** output audio 1 is to have no title and output audio 2 is titled `Q&A Commentary`
- **THEN** the list carries `-metadata:s:a:0 title=` and `-metadata:s:a:1 title=Q&A Commentary`

Pinned by: `Tests/EncoderTests/ArgumentsTests.swift` (`theOutputsTracksAreTitled`), and `Tests/SiloTests/JobTests.swift`
(`aSpanOfOneHeldSourceAndAWholeFetchedOneAreEncodedAsOneInput`) for what `ffmpeg` makes of them.
