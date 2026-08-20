# Expected output

Everything wikify writes, at three levels: **root**, **products/**, **projects/**. The meta model
of each file sits directly under its line in the tree — one place to look, so a description and a
schema cannot drift apart.

**The wiki root is `<repo-root>/wiki/`.** Every path in this document, and every key in `map.json`
`files`, is relative to that directory. A target repository's own `README.md` is not this skill's to
overwrite, and generated documentation sitting next to a repository's own files is indistinguishable
from it.

Exactly two things are written above the wiki root, both committed, both named here so neither is a
surprise: one `.buildersos/` line in `.gitignore`, and
`<repo-root>/scripts/last-clones-hashes.sh` — the record of which commit each project's
documentation was generated from. The clones are gitignored, so without that file the commits this
wiki cites cannot be obtained by anyone.

Two rules hold everywhere:

- **A fixed set of files.** No file is conditional. A document with nothing to report keeps its
  headings and states the absence plus what was searched. A missing section and a section nobody
  got to must not look the same.
- **Three frontmatter fields, always.** `id`, `summary`, `sources`. Nothing else is required and
  nothing else is read.

```yaml
---
id: prj.payments-api.interfaces
summary: Eleven public HTTP routes behind bearer auth, and three outbound calls to the ledger.
sources: ["internal/http/router.go:48-61", "internal/clients/ledger.go:22-40"]
---
```

Flat scalars and inline arrays only — no nesting, no `>` or `|` blocks. `scripts/validate.sh`
parses this in awk, and a parser that silently mis-reads a value is worse than one that refuses.

| Field | Rule |
|---|---|
| `id` | `wiki.<name>` \| `prd.<product>.<name>` \| `prj.<project>.<name>`. Lowercase, digits and hyphens. Must agree with the file path in both directions |
| `summary` | One line, 160 characters maximum. The only thing that reaches `README.md` and `map.json`, so describe what is *in* the file: "How a charge flows from edge router to ledger write" — not "Dataflow documentation for payments" |
| `sources` | **Project** documents cite repo-relative `path` or `path:lines` inside their own clone, resolved against that project's `repo.sha`. **Product** and **root** documents cite the *ids* of the documents they were derived from, never a file path |

That last row is the whole cohesion rule, and it is mechanically checked: a product document that
cites a source file has started stating facts of its own instead of framing the projects'. Facts
live at the project level, where a clone and a commit back them.

---

## Root

```
<repo-root>/wiki/
│
├── map.json ──────────────────────────────────────────────────────────────────────
│     The meta model. Every file, every id, every relationship. No frontmatter —
│     it is JSON. Full schema at the end of this file. Written by the orchestrator;
│     scripts/validate.sh checks it against what is actually on disk.
│
├── README.md ─────────────────────────────────────────────────────────────────────
│     id       wiki.readme
│     summary  what this wiki covers, and as of when
│     sources  ids of the root documents it summarizes
│     body     ## How to read this wiki   the three levels, and which to start from
│              ## Products                one line per product, from its overview summary
│              ## Projects                one line per project, from its overview summary
│              ## Coverage and limits     repos in scope / documented / skipped, and why
│
├── architecture.md ───────────────────────────────────────────────────────────────
│     id       wiki.architecture
│     summary  how the projects fit together, in one line
│     sources  ids of every prj.<slug>.interfaces this was built from
│     body     ## Landscape               a mermaid graph of the projects and their edges
│              ## Edges                   table: from | to | kind | detail | confidence | evidence
│              ## Unresolved calls        dynamic targets, dangling calls, ties nobody settled
│              ## What this cannot show   external consumers, runtime-only wiring, private repos
│
├── open-questions.md ─────────────────────────────────────────────────────────────
│     id       wiki.open-questions
│     summary  how many facts could not be derived, and where they cluster
│     sources  ids of the documents the questions block
│     body     ## Open questions          table: id | question | blocks | searched | why not derivable
│              ## Answered                the same, plus who answered and when
│
├── products/   one directory per product — see "Products" below
└── projects/   one directory per repository — see "Projects" below
```

`open-questions.md` is one file at the root rather than a sidecar per project, and that is only
safe because **exactly one sub-agent runs at a time**. Concurrent appends to one file lose most of
the writes; see [workflow.md](workflow.md).

Question ids are `Q-<project-slug>-<nnnn>`. `searched` and `why not derivable` are mandatory —
they are what make "I could not find it" auditable instead of the path of least resistance.

---

## Products

Derived from the project level. Cites it, adds framing, states no facts of its own.

```
products/<product-slug>/
│
├── overview.md ───────────────────────────────────────────────────────────────────
│     id       prd.<product-slug>.overview
│     summary  what this product is, in one line
│     sources  ids of the prj.* documents this was written from
│     body     ## What this product is        goal, actors, the impact it is for
│              ## Projects that deliver it    table: project | role | what it contributes
│              ## What it is not              boundaries, and what a reader will look for and not find
│
├── capability-map.md ─────────────────────────────────────────────────────────────
│     id       prd.<product-slug>.capability-map
│     summary  how many capabilities this product exposes, and how many projects carry them
│     sources  ids of every prj.<slug>.product in this product
│     body     ## Capabilities            table: capability | implemented by | also in | evidence
│              ## Reading this table      what "also in" means, and why a name there is not a member
│
├── gaps.md ───────────────────────────────────────────────────────────────────────
│     id       prd.<product-slug>.gaps
│     summary  where this product does not hold together, in one line
│     sources  ids of the prj.* documents and wiki.architecture
│     body     ## Broken or unresolved integrations  calls that resolve to nothing, or to two things
│              ## Conflicting limits                 a caller timing out faster than the callee promises
│              ## Surface nobody calls               provided interfaces with no consumer in scope
│              ## What none of this proves           each row's false-positive mode, per row
```

**Capability naming is the user's, not the code's.** If the code says `chargeCreate` and the UI
says "Pay now", the capability is "Pay now".

**`implemented by` is this product's projects; `also in` is everybody else.** A capability shared
across two products is a real finding, so the map does not hide it — but a project listed under
`also in` is not a member of this product, and the table says so.

**A `low`-confidence relationship may not support a capability claim.** A coincidental tail match
between two path suffixes is not an architecture, and cost matters here: a wrong edge asserted
confidently is worse than an edge reported as unresolved.

---

## Projects

The source of truth. Every claim here resolves to a file in a clone at a pinned commit.

```
projects/<project-slug>/
│
├── overview.md ───────────────────────────────────────────────────────────────────
│     id       prj.<project-slug>.overview
│     summary  what this repository is and what it runs as, in one line
│     sources  paths inside this project's clone
│     body     ## What this is                boundary: one service, a library, a monorepo slice
│              ## Stack                       languages, frameworks, and the manifests read whole
│              ## Entrypoints                 how it starts: binaries, handlers, jobs, CLIs
│              ## Ownership                   CODEOWNERS, maintainers, or "not declared anywhere"
│              ## Where it contradicts itself a UI offering what the config does not serve, and the like
│
├── architecture.md ───────────────────────────────────────────────────────────────
│     id       prj.<project-slug>.architecture
│     summary  the internal shape, in one line
│     sources  paths inside this project's clone
│     body     ## Modules                     internal boundaries and what each is responsible for
│              ## Runtime units               containers, functions, cron jobs, workers
│              ## Data                        what is persisted, who owns it, what is sensitive
│              ## How a request moves through one trace per entrypoint, and where it can fail
│              ## What this cannot show       shallow clone, truncated tree, generated code
│
├── interfaces.md ─────────────────────────────────────────────────────────────────
│     id       prj.<project-slug>.interfaces
│     summary  what crosses this boundary, in and out, in one line
│     sources  paths inside this project's clone
│     body     ## Provided                    table: kind | signature | auth | source
│              ## Consumed                    table: kind | target | resolves to | confidence | source
│              ## Dynamic or unresolved       calls whose target cannot be read statically
│              ## What this means for the graph  which edges in wiki.architecture came from here
│
└── product.md ────────────────────────────────────────────────────────────────────
      id       prj.<project-slug>.product
      summary  what a user can do here, and the limits on it, in one line
      sources  paths inside this project's clone
      body     ## Capabilities                table: capability | actor | surface | interfaces | source
               ## Constraints                 table: kind | subject | value | unit | scope | source
               ## Maturity                    which surfaces are backed by a real call, which are
                                              served from fixtures, which are shipped dark
```

`interfaces.md` is written **before** the other three for a project: the edges it records are what
the next project's agent reads to resolve its own outbound calls, and what `wiki.architecture` is
built from.

`kind` on an interface is `http`, `grpc`, `event`, `queue`, `db` or `pkg`. `kind` on a constraint
is `timeout`, `retry`, `rate-limit`, `page-size`, `payload-size`, `quota`, `validation`,
`concurrency` or `sla`, and `unit` is not optional when the value is a number — one machine and
ten connections are both `concurrency`, and comparing them reports a conflict that does not exist.

`surface` on a capability is `ui`, `api`, `cli`, `batch` or `webhook`. `scope` on a constraint is
`inbound-sla` for a limit this project imposes on callers, `outbound-call` for one it is subject
to; the difference is what lets `gaps.md` spot a caller giving up before the callee promises to
answer.

**Never write a source line the tooling did not produce.** A `path:lines` entry comes from a real
search hit — `rg --json`, `grep -n`, an editor jump — never from memory. A recalled line number is
a plausible integer that points at nothing, and it is indistinguishable from a real one.

---

## `map.json`

The only machine artifact in the wiki. Every index, ledger and graph this skill needs lives here;
there is no second state directory to keep in sync.

```json
{
  "schema": 1,
  "generated_at": "2026-08-19T09:14:22Z",

  "products": {
    "checkout": { "id": "prd.checkout", "projects": ["payments-api", "storefront"] }
  },

  "projects": {
    "payments-api": {
      "id": "prj.payments-api",
      "product": "checkout",
      "repo": {
        "provider": "github",
        "url": "git@github.com:acme/payments-api.git",
        "default_branch": "trunk",
        "sha": "a7b2e1f09c3d5a8b4e2f7c1d0a9b8e6f5c4d3b2a",
        "baseline_sha": "9c1f0a3e2b7d4f8a1c0e5b3d9a6f2e8c4b1d7a30"
      }
    }
  },

  "relationships": [
    { "from": "prj.storefront", "to": "prj.payments-api", "kind": "http",
      "detail": "GET /v2/users/{p}/orders", "confidence": "high",
      "evidence": "prj.storefront.interfaces" }
  ],

  "files": {
    "projects/payments-api/interfaces.md": {
      "id": "prj.payments-api.interfaces",
      "summary": "Eleven public HTTP routes behind bearer auth, and three outbound calls.",
      "links": ["prj.storefront.interfaces", "prd.checkout.capability-map"]
    }
  },

  "unassigned": ["infra-terraform"],

  "coverage": { "repos_in_scope": 12, "repos_documented": 11, "repos_skipped": 1 }
}
```

| Key | Holds | Why it exists |
|---|---|---|
| `products` | product slug → its id and the projects that deliver it | the product-to-project edge, curated by a human, never inferred from a call graph |
| `projects` | project slug → its id, its product, and the repo it was read from | `repo.sha` is what every project-level `sources` entry resolves against |
| `repo.default_branch` | the branch the tip was taken from | Discovered per repository, never assumed. A repository whose default is `master`, `develop` or `trunk` would otherwise be read at the wrong branch, or at one that does not exist |
| `repo.baseline_sha` | the commit the previous run described | What this run diffed against, `null` on a first run. It makes a published wiki self-describing about its own increment |
| `relationships` | one entry per cross-project edge | the interdependency map. Authored during discovery, refined by each project's agent, rendered as `wiki.architecture` |
| `files` | path → id, summary, links | the index. `links` are the ids this file points at, in either direction |
| `unassigned` | projects deliberately left out of every product | a repository nobody noticed and one deliberately excluded must not produce the same file |
| `coverage` | in scope / documented / skipped | coverage that was never measured is not coverage |

`confidence` on a relationship is `high` when a literal path was read on both sides, `low` when
either side is environment-templated, dynamic, or matched only on a path suffix.

### What each path is relative to

`map.json` sits inside the wiki root, and the clones sit one level above it, so the paths it holds
do not share a single base. A relative path with an unstated base is the kind of thing that
silently resolves to nothing, so the bases are stated:

| Path | Relative to |
|---|---|
| every key in `files` | the **wiki root** — `projects/payments-api/interfaces.md`, never `wiki/projects/...` |
| every `sources` entry in a project document | that project's **clone root** — `internal/http/router.go:48-61` |
| the clones themselves | the **repository root**, by convention rather than by a recorded field (below) |

The `wiki.` id prefix is a namespace, not the folder name. Ids stay `wiki.readme`, `prd.*` and
`prj.*` whatever the output directory is called, and no id or `files` key carries a `wiki/` segment.

### The two snapshots

Clone paths are a fixed convention, not a field in `map.json`. A recorded path would mean one thing
mid-run and another after it, and a field whose meaning changes halfway through a run is a bug
waiting to be written against it.

```
<repo-root>/.buildersos/                      gitignored, disposable, never committed
└── wikify/
    ├── clones/
    │   ├── last/<slug>/    the tree the documents on disk describe  (repo.baseline_sha)
    │   └── next/<slug>/    the tree this run analyzes               (repo.sha)
    └── diff/<slug>.json    what moved between them, and which citations went stale
```

`last` is rebuilt from `<repo-root>/scripts/last-clones-hashes.sh` whenever it is missing, which is
what makes an incremental run possible on a machine that has never seen this wiki before.

### Path and id agree, both directions

The middle column is what `map.json` and every citation use; the first is where the file actually
sits. Mixing the two up is the easiest mistake here, so both are shown.

| On disk | `files` key | Id |
|---|---|---|
| `wiki/README.md` | `README.md` | `wiki.readme` |
| `wiki/architecture.md` | `architecture.md` | `wiki.architecture` |
| `wiki/open-questions.md` | `open-questions.md` | `wiki.open-questions` |
| `wiki/products/<s>/capability-map.md` | `products/<s>/capability-map.md` | `prd.<s>.capability-map` |
| `wiki/projects/<s>/interfaces.md` | `projects/<s>/interfaces.md` | `prj.<s>.interfaces` |

Grammar: `^(wiki|prd|prj)\.[a-z0-9][a-z0-9-]*(\.[a-z0-9-]+)?$`. Slugs are the directory names, so
a rename moves the directory, the id and the `map.json` key together — and
[scripts.md](scripts.md) explains what catches it when they move apart.
