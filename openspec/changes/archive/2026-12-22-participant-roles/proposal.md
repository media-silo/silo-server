<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# A participant may have more than one role

## Why
SmdKit's `Participant` now holds `roles`, a list in the order credited, in place of one `role`, and
reads them from `<role>` children of `<participant>`. A person who directed and wrote is one
participant holding both jobs, not two credits repeating the same name and references. The silo
serves participants, drafts them from Wikidata and edits them in the console, so each place follows.
Proposal: SmdKit's [participant-roles](https://github.com/project-smd/SmdKit/tree/main/openspec/changes/archive/2026-12-21-participant-roles),
tracked by [project-smd/SmdKit#42](https://github.com/project-smd/SmdKit/issues/42).

## What Changes
- The served `Participant` carries `roles`, an array, in place of `role`, in the API and in SiloClient.
- A walk drafts each person Wikidata credits once, with each job or character they are credited for, in
  the order credited: a director who also wrote holds `Director` and then `Writer`.
- A held episode's crew is compared with Wikidata's by its directing and writing roles alone. Storing
  Wikidata's crew replaces those roles and keeps each member's other jobs, beside Wikidata's credit for
  that person when the two share a reference.
- The console edits a person's roles as a list, one row each, and a difference shows a person's roles
  together.
