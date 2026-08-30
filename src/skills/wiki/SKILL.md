---
name: wikify
description: Traverses every repository in an organization and builds or refreshes a centralized markdown wiki at two altitudes - per-project engineering docs with every claim cited to a line of code, down to every field that crosses each interface and what every page shows, and product docs derived from them: what the organization offers, who for, what a person can do today, and what the code shows being built next. Use when the user wants to document a whole organization or portfolio, build a company knowledge base, understand what a portfolio actually offers as products, map inter- and intra-project architecture, generate product context for other agents, audit which projects implement which capabilities, find broken or undocumented integrations between services, check whether a product change is feasible with the data and surfaces that already exist, or resync a generated wiki after code changes. Trigger on "document all our repos", "org-wide architecture docs", "what does our portfolio actually do", "build a wiki from our GitHub org", "map our portfolio", or on GitHub, GitLab or Azure DevOps mentioned with documentation. Do not use to write a single README or release notes.
compatibility: Requires git 2.27+ and jq 1.6+, plus a provider CLI per scope - gh, glab, or az with the azure-devops extension - each authenticated read-only. Installs missing CLIs only after asking.
---

# Wikify

Build a markdown wiki from every repository in an organization.

`projects/` describes each repository — how it is built and what it does, down to every field that
crosses every interface and everything each page shows — with every claim pointing at a file in a
clone at a pinned commit. `products/` and `portfolio.md` describe what the
organization *offers*: who each product is for, what a person can accomplish with it today, and what
the code shows is being built next. They are derived from the project documents and cite them.
`map.json` is the meta model that ties every file to every other one.

The two altitudes are two different jobs, not two levels of detail. A wiki that only does the first
one is a call graph with prose around it — accurate, and no help to anyone deciding what this
organization sells. The product altitude is written in the words the product's own users would
recognize, and `scripts/validate.sh` fails the run when it is not.

Everything it writes lives under `<repo-root>/wiki/`, so generated documentation never mixes with
the host repository's own files. Re-runs are incremental: each one takes a fresh snapshot of every
repository, diffs it against the snapshot the wiki already describes, and edits only what moved.

The snapshot comes from one of two places, and the rest of the run cannot tell them apart. Either an
organization on GitHub, GitLab or Azure DevOps, cloned by `clone-next.sh`; or **one local folder the
user points at**, whose root-level folders are copied by `copy-local.sh` and sealed into a commit.
Only the folders at the root of that path are projects — everything below one is that project's own
content, however deep and whatever it resembles.

The wiki is read by **other agents that will never see this skill**, so it carries its own
entrypoint: `wiki/README.md` explains how to read it, and `wiki/map.json` is machine-readable.

## Read these

| To | Read |
|---|---|
| Know what to write, where, and in what shape | [references/expected-output.md](references/expected-output.md) |
| Run the traversal | [references/workflow.md](references/workflow.md) |
| Check the result | [references/scripts.md](references/scripts.md) |

## The rule that matters most

**No sub-agent writes shared state, and no wave releases until every agent in it has returned.**
An agent writes its own documents and one return file; `map.json`, `open-questions.md` and every root
file belong to the orchestrator, alone, always. Ten agents run at once, in waves with a hard barrier
between them.

Both halves earn their place, and both are failures this skill has already seen:

- Two agents that read `map.json` and write it back lose each other's work, and the loss is silent:
  the file is valid JSON, it just has one agent's edits in it. That is not managed here, it is
  removed. With no contended path left there is nothing to lock.
- An agent still cannot resolve its outbound calls against interface documents that do not exist yet.
  A barrier says so directly. The ordering it replaces only said it by accident, and said it wrongly
  whenever two services called each other — which no providers-before-consumers sort can satisfy.

Disjoint writes and a single merge point buy what sequencing used to: no ledger, no digests, no
content-addressed ids, no cross-repository join to debug. The merge is a concatenation with one
dedupe rule, and the ledger is the returns directory, which is `ls`.

## The plan

```
- [ ] 1  Preflight   where am I, what is installed, what am I authorized to see
- [ ] 2  Discovery   enumerate, snapshot both, diff them, map the architecture and the product signal
- [ ] 3  Taxonomy    group projects into products, and name what each one offers
- [ ] 4a Interfaces  every project at once, ten agents at a time - interfaces.md and nothing else
- [ ] 4b Documents   barrier, the join, then every project again - overview, architecture, product
- [ ] 5  Products    only once every project is done. Every product at once
- [ ] 6  Root        portfolio.md, architecture.md, open-questions.md, README.md
- [ ] 7  Record      validate, record the hashes, verify them, commit
- [ ] 8  Review      a fresh agent reviews adversarially; then the PR
```

Seven scripts do the parts that must not be improvised — `clone-next.sh`, `clone-last.sh`,
`copy-local.sh`, `diff-snapshots.sh`, `record-hashes.sh`, `verify-hashes.sh`, `validate.sh`. Run
them; a commit hash or a coverage number you type instead is well-formed and wrong.

Steps 1 and 2 are the ones that decide whether the run is worth anything, and
[references/workflow.md](references/workflow.md) expands both. In short: stop rather than proceed on
partial access or a missing tool, ask for what you cannot derive, get `.buildersos/` into
`.gitignore` before cloning or copying anything, and finish discovery with a complete `wiki/map.json` skeleton
and a diff per project before writing a single document.

Step 3 is the cheapest step and the one that decides whether the output is product documentation at
all: before any project agent runs, write the one-sentence offer of each product — who it is for and
what it does for them — and confirm it with the user. Code shows what was built; it never shows what
it was for. Every agent after this point is describing part of something, and this is where they are
told what that something is.

## What the output looks like

```
<repo-root>/wiki/
├── map.json            the meta model: every file, its id, and what it links to
├── README.md           entrypoint for readers
├── portfolio.md        what the organization offers, and where it is heading
├── architecture.md     which project calls which, across the organization
├── open-questions.md   what could not be derived, and what was searched
├── products/<slug>/    overview.md  capability-map.md  gaps.md
└── projects/<slug>/    overview.md  architecture.md  interfaces.md  product.md
```

A fixed set of files, three frontmatter fields on each — `id`, `summary`, `sources`. The snapshots
live at `.buildersos/wikify/clones/{last,next}/<slug>` and are gitignored, so the commit each document
was generated from is recorded in `<repo-root>/scripts/last-clones-hashes.sh`. That record and one
`.gitignore` line are the only things this skill **commits** outside `wiki/`. The run's own working
state lives beside the clones and is thrown away with them: `diff/` per project, `returns/<wave>/`
where each agent leaves what the orchestrator merges, and `delegation-plan.md`, the roster and the
revision log for the waves.
[expected-output.md](references/expected-output.md) has the meta model of every one of them.

## Gotchas

Each of these is a failure that has already happened in tools of this kind.

- **A product document written in the code's words is the failure this skill fails at most quietly.**
  Every sentence is true, every citation resolves, and the product is gone. One real run had a
  repository's own `README.md` open — "gives SaaS and platform teams an embedded agent-building
  layer for their products" — and wrote "an org/project/customer/environment management platform"
  into the product overview. No check at the time could tell the difference; `validate.sh` `V16`
  now catches the literal form of it, and it is only a floor.

- **A stub is evidence of intent, not just an absence.** A dressed surface serving fixtures, a
  reserved namespace, a declared-but-unwired dependency: each is the clearest record a clone holds
  of what the team decided to build. Record it twice — as a limit on what works today, and as
  direction. The same run found five fixture-only surfaces and a dead socket layer, filed all of it
  correctly under "what it is not", and so described a product's roadmap as a list of things that
  do not work.

- **"Manage \<noun\>" is not a capability.** It is a resource and a verb, and a table of them is the
  data model with a product label on it. The capability is what a person was trying to get done, in
  the words that product's own copy uses for it.

- **A field table of restated identifiers is a contract nobody wrote down.** `interfaces.md`
  records every field that crosses every interface, and the column that carries the value is
  `what it means`. "`currency` — the currency" is the identifier again with a citation on it, and a
  table of those reads to everything downstream exactly like a documented contract. It is the
  "Manage \<noun\>" failure one altitude down, and nothing mechanical catches either.

- **Never write a source line the tooling did not produce.** A `path:lines` entry comes from a real
  search hit, never from memory. A recalled line number is a plausible integer pointing at nothing,
  and it is indistinguishable from a real one.

- **A partially-read manifest contributes zero dependency facts.** Not a partial list — zero, plus
  an open question. A dependency list built from half a `package.json` looks exactly like a
  complete one.

- **Never document generated code as intent.** A `*_pb.go` or `.generated.*` file says what a
  generator emitted, not what anyone decided. Cite the generator's config, or raise a question.

- **A lost return is a document nobody indexed.** The agent wrote its files; the orchestrator merged
  the batch it remembered rather than the directory it has, and one return was still landing when the
  glob ran. `map.json` has no entry for it, `README.md` never lists it, and every reader who starts at
  the index follows a path that does not exist. The merge is a fold over the whole returns directory,
  never over a remembered list, and `V03` is the check.

- **A project that fails the first wave poisons everybody else's resolution.** Its `interfaces.md`
  was never written, so every real integration into it resolves to nothing and gets recorded as a
  dangling call — a fabricated finding about working code, in the section readers trust most. A
  project that fails is recorded as not documented, and calls into it say the target is not
  documented, never that it does not exist.

- **The same edge, claimed twice, merged twice.** The caller's agent and the callee's agent both
  return the edge between them. Concatenating instead of deduping puts one integration in
  `architecture.md`'s edge table twice and doubles an arrow in the mermaid graph, where it reads as
  two facts corroborating each other.

- **`jq '...' wiki/map.json > wiki/map.json` truncates the file before `jq` reads it.** One at a time
  that lost one agent's edits. Folding a batch, it loses the entire index. Write `map.json.tmp` and
  `mv` it into place.

- **Three missing documents per project at the first barrier are the design, not a finding.** `V08`
  will report them, because wave 4a writes only `interfaces.md`. An agent that "fixes" that writes
  three empty documents per project, and every one of them passes the other checks if it has the
  headings.

- **Do not traverse the wiki itself, or this skill's source repo.** Exclude the host repository,
  anything holding a `wiki/map.json`, and `buildersos-helper-skills`. Without this, the second run
  starts documenting the documentation.

- **A local snapshot's `repo.sha` is a content hash, not a commit anyone else holds.** A folder
  copied by `copy-local.sh` is sealed into a fresh one-commit repository, which is what lets the
  diff, the record and the verifier work on a source that was never a repository. The sha is stable
  — the same folder seals to the same sha, so an unchanged `repo.sha` really does mean nothing moved
  — but no remote has it, and `git fetch` will never produce it. Say where the snapshot came from in
  `README.md`, and keep `repo.local_path` in `map.json`: that path is the only address it has.

- **A local project's baseline cannot be rebuilt, only kept.** `clone-last.sh` reconstructs a remote
  baseline from the committed record; there is no equivalent for a folder, because the folder only
  ever holds its present state. The baseline is the previous run's snapshot, rotated into place by
  `record-hashes.sh`. Clear `.buildersos/`, or move to another machine, and every local project is
  `baseline-unreachable` and gets a full pass. That is the correct outcome and it is not free —
  a full pass over forty projects is the whole run again.

- **A tie is never resolved by picking the first candidate.** Two plausible providers for one call
  means the answer is unknown: list both and ask. The usual cause is a service and the starter kit
  it was seeded from, which expose byte-identical routes.

- **A dynamic call is a finding, not a gap.** A target that cannot be resolved statically is
  recorded as unresolved and raised as a question. Never guessed, never dropped.

- **A citation into a changed file is stale even when the line number still resolves.** On a refresh,
  every entry in the diff's `stale_sources` is re-derived from the new tree. A line that still parses
  is a coincidence with the right shape, not a verified citation.

- **An empty required section is filled with the absence, not deleted.** "No tests exist, and here
  is where they were looked for" is a finding. A missing section is indistinguishable from a section
  nobody got to.

- **Report every incompleteness as a count, never as silence.** Repositories that failed to clone,
  trees the provider truncated, ties nobody broke. Coverage that was never measured is not coverage.

- **A product document never cites a file.** It cites project documents. `validate.sh` fails on it,
  because a product document stating facts of its own is the failure the two altitudes prevent.

## Dependencies

`git` 2.27+ (shallow and partial clone) and `jq` 1.6+ always. For a remote scope, one of `gh`,
`glab`, or `az` with the `azure-devops` extension per scope — the provider CLI is for enumeration
only; branch discovery and cloning are plain git. **A local-folder run needs no provider CLI, no
authentication and no network at all**; it additionally needs `tar` with `--exclude`, which both
bsdtar and GNU tar have. No Python or Node runtime: the scripts are POSIX shell and run under `dash`
as well as `bash`.
