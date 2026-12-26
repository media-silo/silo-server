<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: The names a claim carries are written, and never fail the encode
A worker whose claim carries chapters SHALL write them to `<job id>.chapters` in the work folder and
encode with that file, as [encoding](../encoding/spec.md) describes. From the probe it makes of the
output it SHALL report `namesMatched` in the result: whether the output has the chapters the claim
carried, with their titles. Names that do not match SHALL be logged and reported, and SHALL NOT fail the
job. A claim that carries no names is reported without `namesMatched`, as is every job of a node that
does not know of them.

#### Scenario: an episode has its chapters
- **WHEN** a worker encodes a span of two chapters, the first named `The Tomb`
- **THEN** the output has two chapters, the first titled `The Tomb` and starting at 0, and the result
  says the names matched

#### Scenario: names that did not arrive
- **WHEN** the output's layout is the recipe's and its chapters are not the claim's
- **THEN** the job is `encoded`, and its result says the names did not match

Pinned by: `Tests/SiloTests/JobTests.swift` (`aSpanOfOneHeldSourceAndAWholeFetchedOneAreEncodedAsOneInput`, `namesThatDidNotArriveAreReportedAndFailNothing`, which measures the comparison and the job apart, not a worker whose names went astray).
