---
name: wikify
description: Traverses every repository in an organization and builds or refreshes a centralized markdown wiki at two altitudes - per-project engineering docs with every claim cited to a line of code, and product docs derived from them: what the organization offers, who for, what a person can do today, and what the code shows being built next. Use when the user wants to document a whole organization or portfolio, build a company knowledge base, understand what a portfolio actually offers as products, map inter- and intra-project architecture, generate product context for other agents, audit which projects implement which capabilities, find broken or undocumented integrations between services, or resync a generated wiki after code changes. Trigger on "document all our repos", "org-wide architecture docs", "what does our portfolio actually do", "build a wiki from our GitHub org", "map our portfolio", or on GitHub, GitLab or Azure DevOps mentioned with documentation. Do not use to write a single README or release notes.
compatibility: Requires git 2.27+ and jq 1.6+, plus a provider CLI per scope - gh, glab, or az with the azure-devops extension - each authenticated read-only. Installs missing CLIs only after asking.
---

# Wikify

Build a markdown wiki from every repository in an organization.

`projects/` describes each repository — how it is built and what it does — with every claim pointing
at a file in a clone at a pinned commit. `products/` and `portfolio.md` describe what the
organization *offers*: who each product is for, what a person can accomplish with it today, and what
the code shows is being built next. They are derived from the project documents and cite them.
`map.json` is the meta model that ties every file to every other one.

The two altitudes are two different jobs, not two levels of detail. A wiki that only does the first
one is a call graph with prose around it — accurate, and no help to anyone deciding what this
organization sells. The product altitude is written in the words the product's own users would
recognize, and `scripts/validate.sh` fails the run when it is not.

Everything it writes lives under `<repo-root>/wiki/`, so generated documentation never mixes with
the host repository's own files. Re-runs are incremental: each one re-clones every repository, diffs
it against the snapshot the wiki already describes, and edits only what moved.

The wiki is read by **other agents that will never see this skill**, so it carries its own
entrypoint: `wiki/README.md` explains how to read it, and `wiki/map.json` is machine-readable.

## Read these

| To | Read |
|---|---|
| Know what to write, where, and in what shape | [references/expected-output.md](references/expected-output.md) |
| Run the traversal | [references/workflow.md](references/workflow.md) |
| Check the result | [references/scripts.md](references/scripts.md) |

## The rule that matters most

**Exactly one sub-agent at a time.** Never two projects, never two products, never a project and a
product. Concurrent agents overwrite each other in `map.json` and `open-questions.md`, and — more
importantly — each project's agent resolves its outbound calls by reading the `interfaces.md` files
that earlier projects already wrote. Run them in parallel and every one resolves against an empty
wiki. There is no join step to recover from that.

Sequencing is what this skill trades fan-out for: no ledger, no digests, no content-addressed ids,
no cross-repository join to debug.

## The plan

```
- [ ] 1  Preflight   where am I, what is installed, what am I authorized to see
- [ ] 2  Discovery   enumerate, clone both, diff them, map the architecture and the product signal
- [ ] 3  Taxonomy    group projects into products, and name what each one offers
- [ ] 4  Projects    one sub-agent per project, one at a time, focused by the diff
- [ ] 5  Products    only once every project is done. One sub-agent per product
- [ ] 6  Root        portfolio.md, architecture.md, open-questions.md, README.md
- [ ] 7  Record      validate, record the hashes, verify them, commit
- [ ] 8  Review      a fresh agent reviews adversarially; then the PR
```

Six scripts do the parts that must not be improvised — `clone-next.sh`, `clone-last.sh`,
`diff-snapshots.sh`, `record-hashes.sh`, `verify-hashes.sh`, `validate.sh`. Run them; a commit hash
or a coverage number you type instead is well-formed and wrong.

Steps 1 and 2 are the ones that decide whether the run is worth anything, and
[references/workflow.md](references/workflow.md) expands both. In short: stop rather than proceed on
partial access or a missing tool, ask for what you cannot derive, get `.buildersos/` into
`.gitignore` before cloning anything, and finish discovery with a complete `wiki/map.json` skeleton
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

A fixed set of files, three frontmatter fields on each — `id`, `summary`, `sources`. The clones live
at `.buildersos/wikify/clones/{last,next}/<slug>` and are gitignored, so the commit each document was
generated from is recorded in `<repo-root>/scripts/last-clones-hashes.sh`. That record and one
`.gitignore` line are the only things this skill writes outside `wiki/`.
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

- **Never write a source line the tooling did not produce.** A `path:lines` entry comes from a real
  search hit, never from memory. A recalled line number is a plausible integer pointing at nothing,
  and it is indistinguishable from a real one.

- **A partially-read manifest contributes zero dependency facts.** Not a partial list — zero, plus
  an open question. A dependency list built from half a `package.json` looks exactly like a
  complete one.

- **Never document generated code as intent.** A `*_pb.go` or `.generated.*` file says what a
  generator emitted, not what anyone decided. Cite the generator's config, or raise a question.

- **Do not traverse the wiki itself, or this skill's source repo.** Exclude the host repository,
  anything holding a `wiki/map.json`, and `buildersos-helper-skills`. Without this, the second run
  starts documenting the documentation.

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

`git` 2.27+ (shallow and partial clone), `jq` 1.6+, and one of `gh`, `glab`, or `az` with the
`azure-devops` extension per scope — the provider CLI is for enumeration only; branch discovery and
cloning are plain git. No Python or Node runtime: the scripts are POSIX shell and run under `dash` as
well as `bash`.
