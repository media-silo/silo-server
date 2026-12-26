<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## MODIFIED Requirements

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

## ADDED Requirements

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
