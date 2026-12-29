<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# Proposals: 0028-two-pass

Modified: 2026-12-29

# A video encode may take two passes

This proposes that an `<encode>` of a video stream may say `passes="2"`: the node then runs `ffmpeg`
twice, the first run measuring the video and the second encoding it to the bitrate the rule names. It is
what a household needs to go on making files with the settings it already makes them with.

## The problem

**An average bitrate can only be aimed at blind.** A rule can say `bitrate="15000k"`, and the worker runs
`ffmpeg` once. The encoder then spends the bits without knowing what is coming. HandBrake's multi-pass
encoding, which many households' presets use, reads the whole video first. A preset of `x265`, `fast`,
15,000 kb/s and two passes has no equivalent in a ruleset.

**The ruleset accepts a way of writing it that does not work.** `<option name="pass" value="2"/>` is read,
since any option is, and the job fails for want of the first pass's log. `<option name="pass" value="1"/>`
is worse: it succeeds, and is an ordinary one-pass encode.

**For `libx265`, `ffmpeg`'s own `-pass` does nothing.** Measured with ffmpeg 8.0 on ten seconds of
1080p test video at 1 Mb/s: `-pass 1` writes an empty log, and the outputs of `-pass 1`, `-pass 2` and no
`-pass` are the same video, bit for bit. Two passes given through `-x265-params` write a log and make a
different video. A person who writes the options by hand is likely to get this wrong and be told nothing.

## What this is

**One attribute.** `passes="2"` on a video's `<encode>`:

```xml
<video id="hd-pillarboxed-interlaced">
  <when fact="video.interlaced" is="true"/>
  <encode codec="libx265" preset="fast" bitrate="11250k" passes="2" pixelFormat="yuv420p">
    <filter>yadif=mode=send_field</filter>
    <filter>crop=1440:1080:240:0</filter>
  </encode>
</video>
```

Left out, an encode takes one pass, as now. `2` is the only value.

**What cannot be done is refused when the ruleset is read.** Two passes are refused on an audio or a
subtitle encode, without a `bitrate`, with a `crf`, and with an encoder the silo does not know how to run
twice. It knows `libx264` and `libx265`. Text values are otherwise left for `ffmpeg` to judge, but here
`ffmpeg` may accept what it then ignores, as it does for `libx265`.

**The silo knows each encoder's way.** The recipe says two passes, and the encoder driver spells them:

| Encoder | First pass | Second pass |
|---|---|---|
| `libx264` | `-pass 1 -passlogfile <log> -fastfirstpass 0` | `-pass 2 -passlogfile <log>` |
| `libx265` | `-x265-params <the rule's own>:slow-firstpass=1:stats=<log>:pass=1` | the same with `pass=2` |

Both passes take the rule's settings and filters. The first is not made faster by coarser settings, which
is what HandBrake does with its turbo first pass off. It maps the video alone and writes no file.

**It is one job.** The worker runs both passes, reports one progress that reaches halfway when the first
ends, and keeps the statistics in a folder of the job's own, removed when the job ends however it ends. A
job taken up again starts from its first pass.

## Principles

1. **A setting does what it says or is refused.** An encode that quietly takes one pass where two were
   asked for is the fault this proposal exists to avoid.
2. **A recipe says what, and the driver says how.** The recipe holds `passes`, not the options that make
   them, so a recipe reads the same whichever encoder it names.

## Nodes of another version

A node older than this would decode the recipe, ignore `passes` and make a one-pass encode that nothing
marks as one. So a job whose recipe takes two passes requires `two-pass` beside its encoders, and a node
that can run them offers it. An older node is never offered the job. If no other node is approved, the job
stays pending until one is updated.

An older silo or console refuses the document, since `passes` is an attribute it does not know. The
document's `format` stays 1, as it did for every attribute added before.

## What this asks of an implementation

One pull request, carrying its spec change `two-pass` in `openspec/changes/`:

- `EncodeSettings` gains `passes`, read and written by `RulesetFile`, with the refusals above, and carried
  by the OpenAPI document. It is absent from every ruleset and recipe already stored.
- `Recipe` gives its argument lists: one, or two when its video takes two passes. `silo-ctl encode` runs
  them as the worker does.
- The worker offers `two-pass`, and a job requires it when its recipe does.
- The console's form offers two passes on an encode that can take them, and drops the attribute when its
  codec or bitrate no longer allows it.

Tests: each refusal; the argument lists of both encoders, with the rule's own `x265-params` kept and a log
path holding a colon; an encode of a sample for each encoder that leaves a statistics file after its first
pass and differs from the one-pass encode; progress that never goes back; a cancel in the first pass, which
starts no second; a claim without `two-pass` offered nothing.

## Non-goals

- **Matching HandBrake bit for bit.** The versions of `x265`, the filters and the defaults differ. The same
  encoder, preset, bitrate and passes is what is meant by the same settings.
- **Elements for cropping and for deinterlacing to double rate.** Both can be written as a `<filter>`, as
  above.
- **More than two passes, and other encoders.** Each is an addition to the table when it is wanted.
- **Refusing `<option name="pass"/>`.** A stored version that holds one is read today, and refusing it
  would make a ruleset in use unreadable.

## Open questions

- **Should the first pass be allowed to be fast?** It would save time, at some cost in quality. It is left
  out because nobody has asked for it.
