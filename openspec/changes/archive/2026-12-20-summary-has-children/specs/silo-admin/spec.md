<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: Only a container with children is disclosed in the tree
In a library's tree the console SHALL offer to disclose a container only when it has children: as the
container's own reading says once it has been read, and as its summary's `hasChildren` says before. A
container whose silo does not say SHALL be offered until it is read.

#### Scenario: an episode not yet read
- **WHEN** the operator discloses a season whose episodes' summaries say they have no children
- **THEN** each episode is shown with nothing to disclose, before any of them is read

Pinned by: nothing yet.
