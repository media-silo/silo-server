<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: A binding may say its title's original language
A binding MAY carry `originalLanguage`, the language its title was made in, as a BCP 47 tag in canonical form,
as an input spec's languages are. A tag that is not well formed or not canonical SHALL be refused with 400,
naming it, and nothing stored. The language SHALL be part of what the binding says, so that two bindings
differing only in it are two bindings. The silo SHALL assume no language for a binding that carries none,
as a binding made before the field was carries none.

#### Scenario: a Japanese series
- **WHEN** an episode is bound with `originalLanguage` `ja`
- **THEN** the binding is made, and is read back with `ja`

#### Scenario: a language corrected
- **WHEN** a binding is made with `originalLanguage` `en`, and sent again with `ja`
- **THEN** each is a binding of its own

#### Scenario: a tag that is not canonical
- **WHEN** a binding is sent with `originalLanguage` `jpn`
- **THEN** it is refused with 400, naming `jpn`, and nothing is stored

Pinned by: nothing yet.
