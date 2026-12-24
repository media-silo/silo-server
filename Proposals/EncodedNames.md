<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# Proposals: 0027-encoded-names

Modified: 2026-12-23

# An encoded file carries the names its binding gives

This proposes that the encode write names into the file it makes: the binding's chapter names on the
output's chapters, and a name on each audio and subtitle track. A binding already carries chapter
names, which placement records in the sidecar and the encode ignores. It gains names for tracks. It
also proposes that an output cut from a source, or joined from several, have chapters, which today it
does not.

## The problem

**The file says what the rip said.** The encode ends `-map_metadata 0 -map_chapters 0`, so the output's
chapters and track titles are copies of the source's. A disc ripped by MakeMKV has chapters called
`Chapter 01` and tracks called `Stereo` and `Surround 5.1`. A binding that names chapter 1 *Back from
the Future* gives a sidecar that says so beside a file that says `Chapter 01`, and a player that opens
the file reads only the file.

**A track has nowhere to be named.** A binding maps a feature to a stream, so the silo knows audio 4 is
the container's `commentary1`. It has no field for a name, so a track that is not a feature, such as
*English SDH*, cannot be named at all, and one that is a feature is still `Stereo` in a player's menu.

**A cut or joined output has no chapters.** `ffmpeg`'s concat demuxer does not pass its files' chapters
on. Measured with ffmpeg 8.0 and the argument list the recipe spells: a ten-second file with three
chapters, encoded whole, keeps three; a span of one of its chapters gives a file with none; the file
joined to itself gives a file with none, where six were wanted. An episode out of a play-all title and
a film across two discs are the cases the segments were made for, and both lose their chapters.

**A copied title can be false.** Measured the same way: a track titled `Surround 5.1`, encoded to two
channels, is a stereo track titled `Surround 5.1`.

## What this is

**The encode writes the names, and the rip is left alone.** The names could be written into the rip
before it is registered. They are not, for three reasons. When a disc is ripped its names are at best
somebody's labels; they are accepted when the file is bound. A name corrected later would need the rip
rewritten or made again. And titles are part of an input spec, so the same title ripped twice with
different names is one natural key described in two ways, which the silo refuses. The encode comes after
the binding and writes a new file anyway.

**The output's chapters are the joined media's.** They are worked out from the binding's segments and
their sources' input specs. Each segment gives its source's chapters that lie in its span, moved to
where the segment falls in the output, and they are numbered from one across the whole. For one whole
source they are the source's chapters. For chapters 5 to 8 of a play-all title they are four, numbered
1 to 4, the first at zero.

**A binding's chapter names are by that number.** This is what the sidecar's are already read as, since
they describe the placed file. A chapter the binding does not name keeps its source's title. A name for
a chapter the joined media does not have, two for one chapter, and an empty one are refused when the
binding is made: a wrong number means the names are all probably out of place.

**A binding names tracks.** It gains `names`, each an audio or subtitle stream of the joined media,
counted from one among its kind as the feature map counts, and a name:

```json
"tracks": [{ "feature": "commentary1", "audio": 4 }],
"names": [
  { "kind": "audio", "index": 4, "name": "Q&A Commentary" },
  { "kind": "subtitle", "index": 2, "name": "English SDH" }
]
```

It is a list of its own and not a field of the feature map, because most tracks worth a name are not
features.

**Every track's title is decided, in this order:**

1. the binding's name for it;
2. the title of the feature mapped to it, when the feature has one, as the container in the library
   gives it when the job is claimed;
3. the source's title, when the stream is copied;
4. none, when the stream is encoded, since a title that describes the source's channels may be false of
   the output's.

**Names go with the claim, not the recipe.** A recipe says how each stream is treated, and no name
changes that. The silo works the names out when a node claims the job, renumbers the tracks through the
recipe's layout as it does the feature map, and hands them over beside the segments. So a trial has the
names too, and no recipe already resolved is out of date because of this.

**Names are part of what a binding says.** Chapter names already are. A binding is never changed, so a
corrected name is a new binding and another encode.

## Principles

1. **A name comes from the binding or the container.** The silo asks nobody else for names and guesses
   none. A producer may be told names by another service; which of them to use is settled by whoever
   makes the binding.
2. **A name never costs an encode.** A layout that does not match fails the job, because the sidecar
   would point at the wrong tracks. Names that did not arrive are reported on the job and fail nothing:
   the file is good.
3. **A number means the same everywhere.** The chapter a binding names is the chapter of that number in
   the file and in the sidecar.

## What this asks of an implementation

Two steps, each a pull request carrying its spec change, in `openspec/changes/`:
`encoded-names-1-chapters` and `encoded-names-2-tracks`.

### 1. Chapters

`JoinedMedia` gives the joined chapters. A binding is refused as above. `Claim` gains `chapters`, each
with its start, end and title, present when the binding names any chapter or is not one whole source;
absent, the encode copies the source's as now. The worker writes them to `<job id>.chapters` in the work
folder in `ffmpeg`'s metadata format, given as a second input with `-map_chapters 1`. `=`, `;`, `#`, `\`
and a newline are escaped, and an end is always written, since `ffmpeg` complains of a chapter without
one. `EncodeResult` gains `namesMatched`, from the probe the worker already makes.

Where a segment's end is not known, because its source has no duration, nothing after it can be placed.
The output then has the chapters up to there.

Tests: the chapters of one whole source, a span, two joined sources, and a segment of unknown length;
each refusal; the metadata file with every escaped character; an encode of a span whose output is probed
and has its chapters, named; a name that does not arrive reported and the job encoded.

### 2. Tracks

`Binding` and `NewBinding` gain `names`, a record without them having none. `Claim` gains `titles`, one
for each audio and subtitle stream of the output, and the argument list gains
`-metadata:s:<specifier> title=<title>` for each, empty to remove one.

Tests: each of the four sources of a title, in order; a name renumbered past a dropped stream; a name for
a dropped stream left out; each refusal; a binding that differs only in a name is another binding; an old
binding record read.

### Nodes of another version

A node older than the silo ignores the fields it does not know, and encodes as today. Its result has no
`namesMatched`, which is how the job says that the names were not written. A silo older than the node
sends neither field, and the node copies as today.

## Non-goals

- **Files already placed.** They keep the names they have until they are encoded again.
- **Track names in the sidecar.** The sidecar has a place for chapter names and none for track names. The
  file carries them; adding them to the format is a change to SmdKit.
- **MP4.** Only `mkv` is exercised. Measured, an MP4 keeps chapter names and drops a track's `title`; its
  `handler_name` survives. Which players show that has not been looked at.
- **`silo-ctl encode`.** It encodes a file with no binding, so it has no names to write.
- **The file's own title.** It is copied from the rip, as now.

## Open questions

- **Should an encoded stream lose the source's title?** Rule 4 removes `Stereo` from a stereo track that
  is still stereo, along with the false `Surround 5.1`. Keeping it when the channel count does not change
  is the alternative. Removing it is proposed because players describe the channels themselves.
- **Should an unnamed chapter of a cut or joined output keep its source's title?** The first chapter of
  an episode may then be called `Chapter 05`. Dropping it would also drop titles worth keeping, and the
  silo cannot tell them apart. Keeping it is proposed; a producer that knows its titles are only numbers
  can leave them out of the input spec.
