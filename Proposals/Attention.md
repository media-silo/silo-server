<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# Proposals: 0025-attention

Modified: 2026-12-22

# What a library needs is said in one place, and nothing is forgotten without the operator

This proposes two things. First, a container the walk no longer reaches is kept and marked
*missing*, rather than removed from the index, and stays so until it is found again or the operator
forgets it. Second, the console's Out of Date section becomes Pending Actions, the one place that
lists what each library needs, in three sections: its rules, its standing against smddb, and its disk. Each entry
names the action that settles it. The silo answers its part as counts and pages, and the console
compares a library with smddb without reading every container, so the list stays cheap for a large
library.

It answers [silo-server#260](https://github.com/media-silo/silo-server/issues/260), and builds on
[#259](https://github.com/media-silo/silo-server/pull/259), which forgets the container a sidecar held
when its id is changed where it stands.

## The problem

**A library needs attention in three ways, and each is said somewhere else.**

- **Rules.** The silo's background check finds the presentations the current rules would make
  differently, and the console's Out of Date section lists them.
- **smddb.** The console compares each container a library holds with its clone of smddb, but says
  so only on the container in the library's tree. To learn which containers differ, the operator has
  to open each one, and the console has to read every container from the silo to compare them.
- **Disk.** A walk's findings, among them an unreadable sidecar, a sidecar nothing references, a
  folder the layout would name otherwise and content kept past its provider's terms, are shown only on
  the container they are about, as text. Nothing counts them, and nothing says what to do about one.

**A container the walk no longer reaches is forgotten with nothing said.** The index spec requires
it: *Containers whose sidecars the walk no longer reaches SHALL be removed*. A folder moved out of the
library, a sidecar deleted by mistake, or a subfolder on a share that is not mounted makes its
containers vanish from the console and from every client at the next walk. The only safeguard is for a
whole library, which is unavailable when its folder is empty. Nothing records what was lost, so the
operator cannot tell that anything was.

**A row nothing backs can also stay for ever.** The walk forgets containers by the paths of their
sidecars. A container row whose path is still reached, but whose sidecar now names another container,
stays, beneath the same parent, with nothing on disk behind it. #259 settles the case as a sidecar is
read. The rows it left before it landed, six episodes of a series in The Legacy that now answers with
twelve, are reached by no walk, and stay until the index is rebuilt.

## What this is

**A container is missing when an applied walk reaches no sidecar naming it.** The judgement is by the
container's id within the library, not by a path. A container is missing for one of two reasons:

- `gone`: no sidecar is at the path it was last read from, and the container above it is not
  missing;
- `unreached`: the container above it is missing too, or its sidecar is there but no container the
  walk reached names it as a child.

A walk that is not applied, as when the library is unavailable, judges nothing missing. A walk that
finds an indexed container's last path holding a sidecar that names another container forgets the
old one, as #259 does when it reads that sidecar. That settles the rows left before #259 at the first
walk.

**A missing container is kept, and says so.** The silo keeps the last reading of each missing
container, with its sidecar's bytes, its path, its parent, its reason and when it was first missed.
That record is kept in the state directory, beside the silo's other stores, and not in the index, so
rebuilding the index, or opening one of another version, forgets nothing that is missing. A missing
container is still read within its library, as the console reads it, and by its id, with `missing`
saying since when, why and where it was. The listings other clients browse, the roots, a container's
children, lookup and search, leave it out unless the client asks for it, since a player has nothing
to play in it. Its presentations' media answer 503, as an unavailable library's do. The containers
it named as children are missing with it, as `unreached`, and are grouped beneath it.

**The clear cases settle themselves.**

- **Moved within a walk.** The walk reaches the same id at a new path in the same library. The index
  follows it, as it does now, and nothing is missing.
- **Found again.** A later walk reaches a missing container. It is no longer missing, and its record
  is dropped.
- **Its id changed where it stands.** The sidecar at its path names another container. The old one is
  forgotten, as #259 forgets it.

**Anything else waits for the operator.** A missing container is forgotten only when the operator
forgets it, and forgetting it forgets the missing containers grouped beneath it. When another library
first reads a sidecar for the container after the container went missing, the entry offers that as a
move for as long as the container stays missing, and still waits for the operator: one container may
rightly be filed in two libraries.

**Each finding says what kind it is.** A walk's finding gains a `kind` from a fixed list, and the
`container` it is about when it is about one, beside its severity, path and text. The console can
then group findings, count them and offer each kind's action, without parsing what the text says.

**The silo answers what it knows as counts and pages.** One route answers a library's attention: the
count of each kind of entry the silo knows, missing containers and findings by kind, with the counts
the out-of-date report has, then the entries themselves a page at a time, each grouped by the
highest container it is under. A second route answers each container the library holds with a digest
of its own document: the container as SmdKit writes it, without what only the library says, such as
its presentations, its attributions and its children's paths, and without the fields smddb never
takes, those its sidecar attributes to a provider whose content is not CC0. It names the fields it
left out.

**The console compares with smddb by digest, and ignores what smddb never takes.** It writes each
container in its clone with SmdKit, leaving out the fields the library's digest left out, and digests
it the same way, then compares the two lists. A field smddb never takes, such as an outline read from
TMDb, is no difference: no proposal could settle it. Only the containers whose digests differ are
read in full, to say how they differ. A container whose id the clone does not hold is one smddb lacks.

**The Pending Actions section lists what each library needs.** It takes the place of Out of Date, and
for each library it shows three sections:

- **Rules:** the out-of-date presentations, as now, grouped by container.
- **smddb:** the containers smddb lacks, to be proposed, and those that differ from smddb's record in
  what smddb takes, to be compared, then taken from smddb or proposed.
- **Disk:** the missing containers, to be forgotten or opened, and the walk's findings by kind, each
  with its action: lay the library out again, read content again, or open the sidecar to be fixed by
  hand.

The library's tree labels a missing container *Missing*, from the same records, so the tree and the
list cannot disagree. The section's own name shows the number of entries across every library.

## Principles

- **The index derives what the disk says, and forgets only what the disk says is gone.** A container
  is forgotten when its sidecar names another container, or when the operator says so.
- **What a library needs is listed with what settles it.** An entry with no action is a report, not a
  task.
- **The silo counts and pages; the console groups and acts.** Nothing the console shows needs every
  container read.
- **Every entry is settled by acting on it.** Nothing is hidden. A kind of finding no action settles
  is a finding to change, or a layout that needs a way to keep a name, not an entry to dismiss.

## Vocabulary

- **Missing:** kept by the index, reached by no applied walk, with a reason: `gone` where its own
  sidecar went, `unreached` where it went with a container above it or nothing names it.
- **Forget:** the operator's removal of a missing container and those grouped beneath it.
- **Attention:** what a library needs, counted by kind and listed by entry.
- **Digest:** the hash of a container as SmdKit writes it, without what only the library says.

## What this looks like to the operator

A season's folder is moved out of the library by hand. At the next walk the season is listed under
Disk as missing, `gone`, with its episodes beneath it as `unreached`, and the season shows *Missing* in
the tree. The folder is put back, and the next walk clears both. Had it not come back, the operator
would forget the season from the list, and its episodes would go with it.

For The Legacy, the six episodes left by an id changed before #259 are forgotten by the first walk,
and Obi-Wan Kenobi answers with six children.

A ruleset is promoted. The library's Rules count rises as the check runs, and the entries are grouped
by series. A series edited in the library since it came from smddb is listed under smddb as
differing, and opening it shows the difference. A film whose outline was read from TMDb is not
listed.

## What this asks of an implementation

The proposal is three steps, with the spec deltas for each in `openspec/changes/attention-1-missing`
through `attention-3-console`:

1. **Missing.** The walk judges missing containers by id and keeps their records in a store of their
   own, in the state directory. The index serves them. The read routes carry `missing`, the media
   route answers 503 for their presentations, and a route forgets one. Findings gain `kind` and
   `container`, and the walk's report counts what it found missing and found again.
2. **Attention.** A route answers a library's attention as counts and pages, and a route answers its
   containers' digests.
3. **Console.** The Pending Actions section lists each library's rules, smddb and disk sections, the
   tree labels a container *Missing*, and the console compares with smddb by digest, leaving out what
   smddb never takes.

Each new behaviour is marked pinned by nothing yet, for the implementing pull request to pin.

## Non-goals

- **Re-making out-of-date presentations from the list.** The section still makes nothing again, and
  each rules entry opens its container. Acting on rules is a proposal of its own.
- **Fetching or merging smddb.** The console still never clones, pulls, commits or pushes.
- **Forgetting by age.** A missing container stays missing however long, until it is found or
  forgotten.
- **Dismissing an entry.** An entry goes when what it says is settled, and not before. A folder named
  by hand on purpose, which the layout would rename, is a reason for the layout to keep a name, which
  is a proposal of its own.

## Decided

- **Other clients do not list a missing container.** The roots, a container's children, lookup and
  search leave it out unless the client asks with `missing=include`. Read by id, it answers with
  `missing`, so a client holding the id learns why it cannot play it. The console reads within the
  library, where it is always listed.
- **The section is called Pending Actions.**
- **A move between libraries is offered while the container stays missing.**
- **A field smddb never takes is no difference.**
- **No entry is dismissed.** Each is settled by its action.
