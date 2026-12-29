<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## MODIFIED Requirements

### Requirement: A claim offers the node's encoders, found once
The worker SHALL learn its capabilities — the encoders its `ffmpeg` reports, and `two-pass`, which says that
it runs an encode of two passes — the first time it claims, and SHALL offer that same set with every claim after. Over HTTP the claim SHALL be
`POST /v1/jobs/claim` with the node's id and the capabilities sorted. A claim that answers no job
SHALL mean exactly that: the loop waits and asks again. Which job a claim picks — preferring one
whose source the claimant holds — is the silo's to decide, per [jobs](../jobs/spec.md).

#### Scenario: no work is not an error
- **WHEN** two passes run over a queue that yields one job
- **THEN** the first does the job and the second answers there was none, with the loop still able
  to run a third

Pinned by: `Tests/SiloTests/JobTests.swift` (`theEmbeddedNodeEncodesAndTheSiloPlaces`, for the
true-then-false shape of a pass). The found-once memoisation is pinned by nothing yet.
`Tests/SiloTests/JobTests.swift` (`twoPassesAreOneJobOfANodeThatOffersThem`), for offering `two-pass`.

### Requirement: The recipe becomes one encode in the work folder
A claimed job whose answer carries no recipe SHALL fail at once, with
`job <id> has no recipe to run`. Otherwise the worker SHALL clear any stale output and encode the
job's segments — one whole segment as its file, several or a span as one concat input, as
[encoding](../encoding/spec.md) describes — to `<job id>.<the recipe's output extension>` in the
work folder, run with the argument list the recipe spells for that input and output, or, for an encode of
two passes, with its two in order; ffmpeg's
own progress SHALL become the job's progress, the fraction the seconds done over the recipe's
recorded duration, never above 1.

#### Scenario: the recipe decides the output
- **WHEN** a pending job whose recipe produces an `mkv` is run
- **THEN** the output is `<job id>.mkv` in the work folder, made by the recipe's own arguments

Pinned by: `Tests/SiloTests/JobTests.swift` (`theEmbeddedNodeEncodesAndTheSiloPlaces`, which
asserts the `<job id>.mkv` name; `aSpanOfOneHeldSourceAndAWholeFetchedOneAreEncodedAsOneInput`, for
the concat input; `aClaimWithNoRecipeFailsAtOnce`, for the not-ready arm).
`Tests/SiloTests/JobTests.swift` (`twoPassesAreOneJobOfANodeThatOffersThem`), for two passes.

## ADDED Requirements

### Requirement: Two passes are one encode
A worker running an encode of two passes SHALL keep the statistics in the folder `<job id>.passes` in the work
folder, clearing any there before the first pass and removing the folder when the job ends, whether it is
encoded, fails or is cancelled. The job's progress SHALL count both passes as halves of the encode: its
fraction reaches one half as the first pass ends and does not go back as the second starts, while its seconds
and speed are the running pass's. A cancel, or a first pass that fails, SHALL start no second pass.

#### Scenario: halfway
- **WHEN** the second pass of an encode is half done
- **THEN** the job's progress is three quarters

#### Scenario: cancelled in the first pass
- **WHEN** a job is cancelled while its first pass runs
- **THEN** ffmpeg is terminated, no second pass is started, and the statistics folder is gone

Pinned by: `Tests/SiloTests/JobTests.swift` (`twoPassesAreOneJobOfANodeThatOffersThem`,
`aCancelInTheFirstPassStartsNoSecond`), `Tests/EncoderTests/ArgumentsTests.swift` (`eachPassIsAnEqualPartOfTheEncode`),
`Tests/EncoderTests/IntegrationTests.swift` (`twoPassesMeasureAndThenEncode`, for progress over a real encode).
