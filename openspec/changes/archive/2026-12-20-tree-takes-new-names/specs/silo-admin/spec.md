<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: The tree shows a container as it was last read
A library's tree SHALL show each container, beneath its parent or at the library's top, as its latest
reading says it, whether that was its own or its list's. The console SHALL read a container again once an
edit of it is stored, and the containers of a library it has read already once a walk of that library is
stored.

#### Scenario: an episode renamed
- **WHEN** an episode beneath an open season is stored under a new title
- **THEN** the tree shows the new title beneath the season without waiting for the console to refresh

Pinned by: `Tests/SiloAdminTests/ConsoleModelTests.swift` (`aStoredNameIsShownInTheTreeAtOnce`).
The reading again after a walk's store is pinned by nothing yet.
