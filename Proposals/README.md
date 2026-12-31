<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# Proposals

Designs argued before they are built, in the manner of the
[smddb proposals](https://github.com/project-smd/smd-tools/tree/main/Proposals) this project
grows out of. When a proposal lands, its content becomes the specification and the code, and the
document stays as the record of what was decided and why. The specification the proposals become
lives in [openspec/](../openspec/README.md); a proposal that changes behaviour carries its spec
deltas in `openspec/changes/`, as that README describes.

- [Silo](Silo.md) — a server for one household's library of smd-shaped containers: what it
  serves, how the files it serves are laid out, the rules that decide how a ripped file is
  encoded, the nodes that do the encoding, and how a finished file is placed where the server
  will find it.
- [Onboarding](Onboarding.md) — how a silo with no configuration becomes a working server:
  bootstrap mode and the staged, then confirmed, setup pair it allows, the operator's passkey,
  recovery through the filesystem, and SiloAdmin, the macOS console that finds silos and walks
  a fresh one through its first ten minutes.
- [Refresh](Refresh.md) — SiloAdmin keeps itself current: refresh is the app's job rather than
  a manual control, a silo is called unreachable only after two missed sweeps while contact
  heals at once, and a selected silo that has gone quiet — or stopped accepting this Mac's
  passkey — is announced in words.
- [Configuration](Configuration.md) — where a silo's configuration lives and who may change it:
  `SILO_STATE_DIR` as the one variable, the state directory at a known place on the machine, and
  two files inside it divided by one rule — `silo.json` for what no route changes, read at
  startup, and `settings.json` for what routes change, applied while the silo runs — and a
  default port off 8080.
- [Libraries](Libraries.md) — the operator adds and removes libraries from the console, within
  roots the machine's owner names; the server keeps the index current by itself — at startup,
  after its own changes and on a five-minute walk — so the scan route becomes a read of the last
  walk; and a library whose folder is missing is unavailable rather than fatal.
- [Ingestion](Ingestion.md) — how media enters the silo, as four things kept apart: a source, a
  file as it physically is, described in an input spec no mechanism owns and registered once with
  the copies of it nodes hold; a binding, saying which segments of which sources make one entry;
  the recipes a binding resolves to, one for each output the ruleset declares, which the producer
  may adjust before they are committed; and the job, which only runs a committed recipe.
- [Layered rulesets](LayeredRulesets.md) — the rules that decide an entry come in layers, nearest
  first: a binding's own rules, where a person's decision about one entry lives, then each
  container's, kept as versioned files beside its `.smd`, then the ruleset applied, which is the
  library's standard unless an application names another. A ruleset has branches, applied to the
  bindings the operator chooses and promoted to be the standard. Each placed presentation's `.smd`
  records its binding and every set of rules that made it, and the silo checks in the background
  which placed presentations the current rules would make differently, and whether their bindings'
  sources can be had.
- [Rulesets in the console](Rulesets.md) — the operator reads, changes and tries a silo's rulesets
  from SiloAdmin: versions and branches, each document beside the silo's reading of it, drafts
  edited as text and checked by the silo as they are typed, a draft's impact on placed
  presentations shown before anything is stored, stores that refuse to land on a head the editor
  never saw, branches promoted with their impact beside them, each library's standard, and its
  out-of-date presentations. The first of the proposals that make the console where a library's
  structure is defined.
- [Drafts](Drafts.md) — a draft of a ruleset is the console's working copy: kept on the Mac as it
  is edited, listed under the branch it was based on, and committed to the silo as a store on its
  base, refused and kept when the head has moved. The silo holds versions and never work in progress.
  A change is tried by committing it to a branch and making trial jobs of the branch's recipes, encoded
  like any job and kept apart from the library, before the branch is promoted. The console edits a
  draft in a form built from the rule language that leaves everything it did not touch as written,
  toggled with the raw text, and reads the XML itself with the silo's reader.
- [Extras](Extras.md) — a rule can ask whether the item it decides is an extra, as a fact of its own
  taken from where its container files it, rather than by listing the types an extra might have; and
  the types an extra is classified by are a vocabulary SmdKit names, Emby's `ExtraType`, which the
  console offers when a rule tests an item's kind.
- [Containers](Containers.md) — the operator sees each library's containers in the console, as
  the tree its folders hold and each container as its library's sidecar says it, and edits a
  container's own fields there, onto the sidecar they read and leaving every library fact as it
  stands; one container may be filed in several libraries, each with its own sidecar; and a
  container's artwork is files beside its sidecar, found by name.
- [smddb in the console](Smddb.md) — the operator brings containers into a library from smddb,
  creates ones smddb lacks with an id SmdKit's client issues provisionally, and proposes a library's
  container back to smddb from its sidecar; the client's first implementation is a clone of the data
  repository on the Mac, shaped like the service it will become; and the silo makes containers in a
  library with no file, taking them as documents whoever wrote them.
- [A presentation is named for what it is](PresentationIdentity.md) — a presentation's id is the hash
  of its library, container, item, alternative and profile rather than of its file's path, so a file or
  folder can move without a player, a job or the media route losing it; the walk refuses two
  presentations that would share an id. No silo yet holds a presentation, so nothing is migrated.
- [Folders in their order](FolderOrder.md) — a child's folder in a library begins with its position
  among its parent's children, so a season lists its serials in their order; resting on 0015, the
  silo keeps folders named and numbered as their containers are, moving them when an edit changes a
  title or an order and laying a library out again on request, and placement finds an existing child
  by the path its parent records.
- [TMDb in the console](Tmdb.md) — the console reads a container's shape from TMDb as a draft the
  operator shapes before creating it, and lists how a held container differs from TMDb's record for the
  operator to take or leave; only facts are taken plainly, while an outline or an image is attributed
  to TMDb in the sidecar, left out of what is proposed to smddb, and, for artwork, never contributed;
  and a provider's season 0 is a pool of unassigned specials, each placed, filed as a duplicate of
  another record or in a series of the operator's own, or declined.
- [A held tree reviewed against TMDb](TmdbWalk.md) — a held container's differences from TMDb are
  reviewed as a walk through its tree: a queue of the containers beneath it, each read as it comes up,
  a sidebar showing the tree and each container's state for the operator to go back to, the series'
  unassigned specials beside every container so each is placed where it belongs, and one store at the
  end that lists every edit, creation and put before it makes any.
- [An episode is a container of its own](EpisodeDetails.md) — an episode is held as a container of
  type `episode`, as a film is a `movie`, with its own document, sidecar and folder; its title, first
  date, cast, and directors and writers are its own fields, facts from Wikidata that go to smddb, each
  participant known by its references; its outline is TMDb's, attributed and kept in the library; its
  versions and extras are its own; and the walk offers each field a season's episodes at a time.
- [Facts from Wikidata, content from TMDb](Wikidata.md) — every fact the console takes from a
  provider comes from Wikidata, whose statements are CC0, so no fact's provenance is tracked and any may
  go to smddb; TMDb is read only for outlines and artwork, attributed with the date they were read and
  read again within the six months TMDb's terms allow; an attributed field goes to smddb only when its
  provider is CC0, and artwork never does.
- [Stores](Stores.md) — a walk is stored by handing the silo its whole store in one request under a
  key the console chose, which the silo answers at once, makes in the background with the library to
  itself, records step by step and resumes if it stops; the console asks after the key rather than
  sending again, the images are sent first by their digest, and every write the silo takes can be sent
  twice and is answered as made.
- [Repeats](Repeats.md) — a request sent again is answered as the first was: a route that makes a
  record recognises it by what it is, a source by its natural key, now required, a binding by the entry
  and segments it says, an application by the recipes it would make and a version by its document; a
  route that changes a state answers a repeat with the record when the state asked for is there; and a
  delete answers a repeat as made, since the silo remembers for thirty days what it deleted.
- [Taken](Taken.md) — a slow request is answered when it is taken: placing a job, fetching a trial
  again, laying a library out and adding a library answer 202 with the record of the work, which is
  made in the background and read again until it has ended; a request sent while its work is under way
  is answered with that record and done once, and work under way at a stop is taken up at the start.
- [Permissions](Permissions.md) — a node asks for what it may do when it registers, `encode` or
  `ingest`, and the operator's approval grants it; a node granted `ingest` does a producer's work —
  sources and their copies, bindings, rulesets applied, and jobs made, cancelled, retried and placed —
  with a token of its own, so a producer on another machine never holds the operator's passkey.
- [Attention](Attention.md) — what a library needs is said in one place: a container the walk no
  longer reaches is kept and marked missing, with why and since when, until it is found again or the
  operator forgets it, rather than removed from the index, and other clients do not list it; and the
  console's Pending Actions section, in place of Out of Date, lists each library's rules, its standing
  against smddb in what smddb takes, and its disk, each entry with the action that settles it, from
  counts and pages the silo answers and digests the console compares with smddb.
- [Authorship](Authorship.md) — an outline the operator wrote is attributed to `operator` in the
  library's sidecar, as one of TMDb's is to TMDb, so that taking smddb's record of a container, alone or
  with every other that differs, keeps it; it is still a difference from smddb, and still theirs to
  propose.
- [Encoded names](EncodedNames.md) — an encoded file carries the names its binding gives: the binding's
  chapter names are written on the output's chapters, which an output cut from a source or joined from
  several now has, numbered from one across its segments; a binding also names audio and subtitle tracks,
  each titled by the binding, then by its feature, then by a copied stream's own title; the names go to
  the node with the claim and not in the recipe, the rip is left as it is, and a name never fails a job.
- [Two passes](TwoPass.md) — a video's encode may say `passes="2"`, so that a rule can aim at an average
  bitrate as HandBrake's multi-pass presets do; the silo spells the passes for each encoder it knows, since
  `ffmpeg`'s own option does nothing for `libx265`, refuses the rest when the ruleset is read, and gives the
  job only to a node that can run them.
- [Default audio](DefaultAudio.md) — a binding says the language its title was made in, chosen by the
  operator in the ingestion app; a rule can test whether an audio stream is in it; and a ruleset's output may
  ask for its default audio track to be the best main one in that language, scored by the codec and channels
  the output will have, unless the entry's own rules name another.
- [Declared features](DeclaredFeatures.md) — a node granted `ingest` may declare a commentary or an
  isolated score on a container the library holds, since a disc is what tells that an entry has one; it
  is added with an id the silo gives it, sent again it is the same feature, and every other change to a
  container stays the operator's.
