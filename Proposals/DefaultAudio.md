<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# Proposals: 0029-default-audio

Modified: 2026-12-29

# The default audio track is the best one in the original language

This proposes that a binding say what language its title was made in, that rules may test whether an audio
stream is in it, and that a ruleset's output may ask for its default audio track to be the best of the main
ones in that language. A binding's own rules may name the track where the choice is wrong.

## The problem

**The default track is the disc's.** A player that is told nothing plays the track flagged `default`. The
encode carries the source's flags over, and a disc's are often on its first track: a stereo mix, with the
5.1 or Atmos mix after it. A rule cannot move the flag. An `<option>` can set a disposition on a stream that
is encoded, but a stream that is copied takes no options, and an Atmos track worth being the default is
copied.

**The best track is something the silo can work out.** A household that makes these files by hand chooses by
the same rule each time: the more capable codec, then the more channels, then the earlier track. The recipe
knows every stream the output will have, with its codec and channels.

**Nothing says which language is the original.** The best track of a Japanese series may be an English dub.
Stream languages are known, but not which of them the title was made in, so a rule that keeps the original
lossless and makes dubs small has to be written again for each language.

## What this is

### The original language, on the binding

A binding gains `originalLanguage`, a BCP 47 tag in canonical form such as `en` or `ja`. It is optional.
The operator chooses it in the ingestion app when the binding is made. The app offers English unless told
otherwise, which is right for most titles, and always sends what it shows.

**English is the app's default and not the silo's.** A binding without the field has no known original
language, and the silo assumes none. That is every binding already made.

It is part of what a binding says, as its chapter names are, so a corrected language is another binding.

### A fact a rule can test

`audio.original` is `true` when the stream's language is the title's original, `false` when it is another,
and absent when either is unknown. Only the primary language is compared: `en-GB` is `en`. One pair of
rules then serves every title:

```xml
<!-- A dub is kept small. -->
<audio id="dub">
  <when fact="audio.role" is="main"/>
  <when fact="audio.original" is="false"/>
  <encode codec="aac" bitrate="160k" channels="2"/>
</audio>
<!-- The original, and a stream that may be it, keeps everything. -->
<audio id="lossless-main">
  <when fact="audio.role" is="main"/>
  <when fact="audio.lossless" is="true"/>
  <encode codec="flac"/>
</audio>
```

The dub's rule comes first so that a stream with no language, which it does not match, is kept whole.

### The default track, on the output

`<output container="mkv" defaultAudio="best"/>` asks for the best track to be the default. The resolver
chooses it from the streams the recipe keeps:

1. the streams whose role is `main`; when there are none, nothing is chosen;
2. of those, the ones in the original language; when there are none, all of them;
3. of those, the one with the highest score;
4. of equals, the earliest.

The score is the sum of two numbers, taken from the stream **as the output will have it**:

| Codec | Score | | Channels | Score |
|---|---|---|---|---|
| TrueHD | 200 | | 8 or more | 100 |
| another lossless codec | 100 | | 7 | 75 |
| a lossy codec | 0 | | 6 | 50 |
| | | | fewer | 0 |

Scoring the output and not the source matters twice. A PCM or DTS-HD MA track that becomes FLAC is scored as
FLAC, like the others beside it. And a household that copies its Atmos tracks, and makes the rest FLAC, has
the Atmos track score highest without the silo having to know what Atmos is.

Only `main` streams are considered because a lossless 5.1 isolated score would otherwise beat a stereo main
mix. This relies on such streams being mapped to their features, or marked by the producer: a stream
nothing speaks for is `main`.

The choice is recorded in the recipe, so it can be read before anything is encoded. The encode sets `default`
on that audio stream and clears it on the others, leaving every other flag. Measured with ffmpeg 8.0,
`-disposition:a:1 +default` and `-disposition:a:0 -default` do this on copied and encoded streams alike, and a
`comment` flag survives.

Without `defaultAudio`, the flags are the source's, as now.

### A person's choice

A binding's or a container's rules may hold `<default audio="3"/>`, naming a source audio stream. The nearest
layer with one decides, ahead of the output's own choice and whether or not the output makes one. When the
recipe drops that stream, or the source has no such stream, the recipe carries a warning and the choice is
made as if the element were not there.

## Principles

1. **A fact about the title is the binding's, and a preference is the ruleset's.** The language a film was
   made in does not depend on the household. Which track its players should start with does.
2. **An unknown is not a guess.** With no original language, no stream is called a dub.
3. **A wrong flag never costs an encode.** The sidecar does not depend on the flag, so an output without the
   default it was to have is reported and not failed, as a name is ([0027-encoded-names](EncodedNames.md)).

## What this asks of an implementation

Three steps, each a pull request carrying its spec change, in `openspec/changes/`. The ingestion app's
language picker follows the first, in its own repository.

### 1. The original language

`default-audio-1-language`. `Binding` and `NewBinding` gain `originalLanguage`; `AudioFacts` gains `original`
and `FactKey` `audio.original`; the dry run takes `originalLanguage`, and `silo-ctl encode`
`--original-language`.

Tests: the fact for a match, another language, a region that differs, and each unknown; a tag that is not
canonical refused; a binding that differs only in its language is another binding; an old binding record read.

### 2. The default track

`default-audio-2-track`. `OutputPolicy` and `Recipe` gain `defaultAudio`, the recipe's being the source stream
chosen; the argument list sets the flags; the result says whether the output has them; the console's form
offers the choice on an output; and the background check compares the stream chosen.

Tests: each of the four steps of the choice, in order; a copied TrueHD stream chosen over a FLAC one with as
many channels; a source's lossless stream made lossy scored as lossy; the arguments, and an encode of a sample whose
probe has the flag moved and a `comment` flag kept.

### 3. A person's choice

`default-audio-3-choice`. A layer's document may hold one `<default audio="n"/>`.

Tests: the nearer layer's choice; one for a dropped stream, warned about; two in one document refused, and one in a
ruleset.

### Nodes of another version

A node older than step 2 ignores the choice and encodes as today. Its result does not say whether the default
matched, which is how the job says that it was not written.

### Presentations already placed

Once a ruleset's output asks for `best`, every presentation it placed before has no recorded choice, and the
background check reports it out of date. The silo does not know which track such a file starts with. Nothing
is made again unless the operator asks.

## Non-goals

- **The default subtitle.** Its flag stays the source's.
- **A language of the listener's.** A household that wants dubs first wants a different choice, which would be
  another value of `defaultAudio`.
- **Scores a household can write.** The table is fixed until someone needs another.
- **Reordering tracks.** The output's streams stay in the source's order.
- **An Atmos fact.** The choice does not need one. A rule that copies Atmos and re-encodes plain TrueHD would.

## Open questions

- **Should the original language be the container's?** It is a fact about a work, and a series has one for all
  its episodes. SmdKit's container has no field for it, and adding one changes a shared format. The binding
  has it now, and the app could be filled in from a container later.
- **Which language is Cantonese?** A disc may tag a Cantonese track `zh`, which is not `yue`, so the title's
  original language would match nothing and every main stream would be considered. The operator can choose the
  tag the disc uses. A producer that corrects the tag is the better answer.
- **Titles made in two languages.** One tag is held, and the operator picks.
