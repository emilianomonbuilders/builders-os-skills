# Expected output

Everything onboard writes lives under `<repo-root>/onboarding/`. `manifest.json` is the meta model —
every decision, every id the server returned, and the coverage numbers. The five documents are the
human-readable record of the same run.

**Every path in this document, and every key in `manifest.json` `files`, is relative to
`onboarding/`.** Nothing is written above it, with one exception: the `.gitignore` line for
`.buildersos/`.

Two rules hold everywhere:

- **A fixed set of files.** No file is conditional. A document with nothing to report keeps its
  headings and states the absence plus what was searched. A missing section and a section nobody got
  to must not look the same.
- **Three frontmatter fields, always.** `id`, `summary`, `sources`.

```yaml
---
id: onb.decisions
summary: Three of seven packages allowed; customizations target the org's own namespace, acme.
sources: ["onb.readme"]
---
```

Flat scalars and inline arrays only — no nesting, no `>` or `|` blocks. `scripts/validate.sh` parses
this in awk, and a parser that silently mis-reads a value is worse than one that refuses.

| Field | Rule |
|---|---|
| `id` | `onb.<name>`, lowercase with digits and hyphens, and it must agree with the file path in both directions |
| `summary` | One line, 160 characters maximum. The only thing that reaches `README.md` and `manifest.json`, so describe what is *in* the file |
| `sources` | Where the document's claims came from: `<clone-slug>/<path>:<lines>` for anything derived from a repository, or the id of another onboarding document. Never a bare guess |

**Never write a source line the tooling did not produce.** A `path:lines` entry comes from a real
search hit, never from memory. A recalled line number is a plausible integer pointing at nothing, and
it is indistinguishable from a real one.

---

## The tree

```
<repo-root>/onboarding/
│
├── manifest.json ─────────────────────────────────────────────────────────────────
│     The meta model. Every decision and every server-returned id. No frontmatter —
│     it is JSON. Full schema below. scripts/validate.sh checks it against what is
│     on disk and, with --live, against the server.
│
├── README.md ─────────────────────────────────────────────────────────────────────
│     id       onb.readme
│     summary  which org was onboarded, against which server, as of when
│     sources  ids of the documents it summarizes
│     body     ## What this records      the org, the server, the run date
│              ## Decisions              one line each: packages, namespace
│              ## Resources              counts by verdict, and what was created
│              ## Coverage and limits    repos analyzed / skipped, open questions
│
├── decisions.md ──────────────────────────────────────────────────────────────────
│     id       onb.decisions
│     summary  what was allowed and what was declined, in one line
│     sources  ids of the documents the rationale rests on, or clone paths
│     body     ## Packages allowed       table: package | kinds it contains | why
│              ## Packages declined      table: package | why not | who decided
│              ## Namespace              which one, reused or created, and the chain
│              ## What this does not do  the granularity the server cannot express
│
├── resources.md ──────────────────────────────────────────────────────────────────
│     id       onb.resources
│     summary  how many resources were customized, left alone, or flagged heavy
│     sources  the clone paths the proposals were derived from
│     body     ## Warnings               heavy verdicts, FIRST, before any detail
│              ## Customized             per resource: verdict, rationale, evidence,
│                                        and the version id that was activated
│              ## Unchanged              per resource: why nothing was needed
│              ## Created                per new resource: kind, package, slug, why
│
├── open-questions.md ─────────────────────────────────────────────────────────────
│     id       onb.open-questions
│     summary  how many decisions could not be derived, and where they cluster
│     sources  ids of the documents the questions block
│     body     ## Open questions         table: id | question | blocks | searched
│              ## Answered               the same, plus who answered and when
│
└── review.md ─────────────────────────────────────────────────────────────────────
      id       onb.review
      summary  how many findings the review raised, and how many survived judgement
      sources  the resource ids and clone paths the findings touch
      body     ## Findings               table: id | area | subject | claim |
                                         adjudication | reason or action
               ## Dropped                findings with no failure scenario, and the
                                         count - never omitted when zero
               ## What the review could not check
```

The `## Warnings` section of `resources.md` comes **first** and is never omitted. When no resource
was flagged `heavy` it says so. A warning that arrives after forty proposals has already been
scrolled past.

`review.md` records the step 8 review: what a fresh agent claimed, and what the orchestrator decided
about each claim. **A rejected finding stays in the table.** Deleting it leaves no trace that the
claim was made, and a reader cannot tell a review that found nothing from a review whose findings
were quietly dropped.

---

## `manifest.json`

```json
{
  "schema": "buildersos.onboard/1",
  "generated_at": "2026-08-20T14:03:11Z",

  "server": {
    "base_url": "https://os-api.platformbuilders.io",
    "server_version": "0.9.3",
    "content_version": "2026.08.1"
  },

  "org":   { "id": 7, "name": "Acme", "slug": "acme", "namespace": "acme" },
  "actor": { "username": "dev-acme", "roles": ["org_admin"], "platform_admin": false },

  "packages": {
    "universe": ["architecture","backend","core","data","frontend","platform","qa"],
    "allowed":  ["backend","core"],
    "declined": ["architecture","data","frontend","platform","qa"],
    "mode":     "restricted",
    "applied_at": "2026-08-20T14:05:02Z"
  },

  "namespace": {
    "target": "acme",
    "kind": "org",
    "created": false,
    "chain": ["acme","builders"],
    "chain_changed": false
  },

  "clones": [
    { "slug": "payments-api",
      "url": "https://github.com/acme/payments-api.git",
      "sha": "a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f8a9b0",
      "clone": ".buildersos/onboard/clones/payments-api" }
  ],

  "resources": {
    "customized": [
      { "id": "cst.core.agent.backend-dev",
        "kind": "agent", "package": "core", "slug": "backend-dev",
        "namespace": "acme", "verdict": "customized",
        "item_id": 41, "version_id": 99, "revision": 2,
        "forked_from_version_id": 12, "active": true,
        "sources": ["payments-api/go.mod:1-12"] },

      { "id": "cst.core.agent.frontend-dev",
        "kind": "agent", "package": "core", "slug": "frontend-dev",
        "namespace": "acme", "verdict": "unchanged",
        "item_id": null, "version_id": null, "revision": null,
        "forked_from_version_id": null, "active": false,
        "sources": ["payments-api/package.json:1-40"] }
    ],
    "created": [
      { "id": "new.backend.skill.pix-reconciliation",
        "kind": "skill", "package": "backend", "slug": "pix-reconciliation",
        "namespace": "acme",
        "item_id": 55, "version_id": 120, "revision": 1, "active": true,
        "sources": ["payments-api/internal/pix/reconcile.go:40-88"] }
    ]
  },

  "review": {
    "ran": true,
    "dropped": 1,
    "findings": [
      { "id": "rev.01", "area": "evidence", "subject": "cst.core.agent.backend-dev",
        "claim": "go.mod:1-12 carries the module path, not the Go version the change assumes",
        "adjudication": "confirmed",
        "action": "re-proposed at C5; citation corrected to payments-api/go.mod:3",
        "resolved": true },
      { "id": "rev.02", "area": "frontmatter", "subject": "onb.resources",
        "claim": "the routing block is never validated by the server",
        "adjudication": "rejected",
        "reason": "documented trade-off in api.md - the server validates no frontmatter at all, which is why the skill checks it client-side" }
    ]
  },

  "files": {
    "README.md":         { "id": "onb.readme",         "summary": "..." },
    "decisions.md":      { "id": "onb.decisions",      "summary": "..." },
    "resources.md":      { "id": "onb.resources",      "summary": "..." },
    "open-questions.md": { "id": "onb.open-questions", "summary": "..." },
    "review.md":         { "id": "onb.review",         "summary": "..." }
  },

  "coverage": {
    "packages_offered": 7,
    "packages_allowed": 2,
    "resources_in_scope": 2,
    "resources_customized": 1,
    "resources_unchanged": 1,
    "resources_heavy": 0,
    "resources_created": 1,
    "repos_analyzed": 1,
    "repos_skipped": 0,
    "open_questions": 1,
    "review_findings": 2,
    "review_confirmed": 1,
    "review_rejected": 1,
    "review_deferred": 0,
    "review_dropped": 1
  }
}
```

Every number and every cross-reference above is internally consistent, because this example is
expected to pass `scripts/validate.sh` unchanged. An illustrative manifest that would fail the check
teaches the wrong shape.

### What each key holds, and why it exists

| Key | Holds | Why |
|---|---|---|
| `schema` | `buildersos.onboard/1` | A manifest with no version is unreadable by the run that has to refresh it |
| `generated_at` | UTC, ISO 8601 with `Z` | Note the server's own timestamps use a space, not a `T`; normalize on write |
| `server.base_url` | no trailing slash, no path | A refresh run pointed at a different server must be able to notice |
| `server.server_version` / `content_version` | from `GET /install/bundle` or `list_capabilities` | The catalog the decisions were made against |
| `org` | `id`, `name`, `slug`, `namespace` | `id` is what every call takes; `namespace` is the org's own namespace slug, which `chain[0]` must equal |
| `actor.platform_admin` | boolean | Whether the run could edit chains and create namespaces at all. It explains what a later reader will find missing |
| `packages.universe` | every package name seen in `/admin/orgs/{id}/view` | The set the offer was drawn from. `allowed` is checked against it because the server never validates a package name |
| `packages.allowed` | the licensed set, exactly as sent | Full replacement semantics mean this *is* the org's entitlement, not a delta |
| `packages.declined` | `universe` minus `allowed` | Recorded explicitly so "declined" and "never offered" cannot look the same |
| `packages.mode` | `restricted` or `all` | Echo of what the server derived. `all` with a non-empty `allowed` is a contradiction and a finding |
| `namespace.target` | slug that forks and creations were written to | Decided once, before the first customization, and never re-asked |
| `namespace.kind` | `org` or `platform` | An org namespace is auto-provisioned and immutable; a platform one had to be created |
| `namespace.created` | boolean | Whether this run created it. A refresh must not try again |
| `namespace.chain` | ordered slugs, position 0 first | `chain[0]` must be `org.namespace` — the server refuses anything else |
| `namespace.chain_changed` | boolean | Chain edits need `platform_admin`; recording the fact separates "unchanged" from "could not" |
| `clones[]` | `slug`, `url`, `sha`, `clone` | `sha` is what makes every `sources` citation reproducible by hand after the clone is gone |
| `resources.customized[]` | one entry per resource **considered**, whatever the verdict | An entry with `verdict: unchanged` is a finding, not an omission. Dropping it makes "looked at, fine" identical to "never looked at" |
| `resources.created[]` | one entry per new resource | Creation is not forking: there is no anchor, and the scope had to be passed explicitly |
| `review.ran` | boolean, and it must be `true` | The step 8 review is part of the run. A missing record means it did not happen, and "skipped" must not read the same as "clean" |
| `review.dropped` | count of findings with no failure scenario | They are inadmissible, not adjudicated — but a silent filter is indistinguishable from a review that found less |
| `review.findings[]` | one entry per **admitted** finding, whatever the verdict | A rejected finding stays on the record. Deleting it erases the fact that the claim was made, and a real finding buried among noise looks exactly like noise |
| `files` | path → `id`, `summary` | The index the documents are checked against, in both directions |
| `coverage` | the counts | Coverage that was never measured is not coverage |

### Resource entries

| Field | Rule |
|---|---|
| `id` | `cst.<package>.<kind>.<slug>` for a considered resource, `new.<package>.<kind>.<slug>` for a creation. The prefix is what tells a reader whether an anchor should exist |
| `kind` | `agent`, `skill`, `workflow` or `rule` — nothing else |
| `namespace` | where the fork or creation landed. Must be `namespace.target` |
| `verdict` | `customized`, `unchanged`, or `heavy`. Only on `customized[]` entries; creations have no verdict |
| `item_id`, `version_id`, `revision` | exactly as the server returned them. `null` on an `unchanged` verdict, because nothing was written |
| `forked_from_version_id` | the anchor, from the fork response. Present on every `customized` verdict and on nothing else — it is what `GET /admin/orgs/{id}/drift` measures against |
| `active` | `true` only after `activate` returned. Publishing is not serving, and a fork alone serves nothing |
| `sources` | `<clone-slug>/<path>:<lines>`, and the slug must be one of `clones[]`. This is the evidence for the verdict |

The three verdicts, and what each obliges:

- **`unchanged`** — the resource was read, the repositories were searched, and nothing about the org
  requires a change. `sources` still cites what was searched. No write happens, so every id is
  `null`.
- **`customized`** — a fork was made, edited, published and activated. All four ids are present.
- **`heavy`** — the resource needs so much change that a fork is a rewrite. It is proposed with the
  full plan, surfaced in `resources.md` `## Warnings` **before** the per-resource detail, and it is
  applied only if the operator accepts. Applied, it carries the ids of a `customized` entry;
  declined, it carries `null`s and stays a `heavy` verdict so the next run does not rediscover it as
  new.

### Review findings

| Field | Rule |
|---|---|
| `id` | `rev.NN`, two digits or more, numbered in the order the reviewer raised them |
| `area` | what the finding is about — `evidence`, `verdict`, `namespace`, `serving`, `document`. Free-form, but consistent within a run |
| `subject` | the resource id or document path the claim is against, so it can be looked up |
| `claim` | what the reviewer asserted, in its words, not a paraphrase that softens it |
| `adjudication` | `confirmed`, `rejected` or `deferred`. **Never absent** — an unjudged finding is the orchestrator not having done the work, and `V17` fails on it |
| `action` | required on `confirmed`: what was done, or the proposal it became at C5 or C6 |
| `reason` | required on `rejected` and `deferred`: what was checked, and why the claim does not hold. `V17` fails on an empty one |
| `resolved` | on `confirmed` only: `true` once the follow-up proposal was applied, `false` while it is outstanding |

The three adjudications, and what each obliges:

- **`confirmed`** — reproduced, and statable as "given X, Y happens". Carries an `action`. If it
  changes content it becomes a new proposal at C5 or C6; it is never fixed inside step 8, because
  applying it is a server write.
- **`rejected`** — could not be reproduced, restates a documented trade-off, or has no mechanical
  consequence. Carries a `reason` naming what was checked. **This is the common outcome**, and the
  reason is what separates a judgement from a dismissal.
- **`deferred`** — might be real, but cannot be settled from what is on disk. Carries a `reason` and
  a question in `open-questions.md`.

### Coverage

```
resources_customized + resources_unchanged + resources_heavy == resources_in_scope
resources_in_scope    == length of resources.customized[]
resources_created     == length of resources.created[]
packages_allowed      == length of packages.allowed[]
packages_offered      == length of packages.universe[]
repos_analyzed        == length of clones[]

review_confirmed + review_rejected + review_deferred == review_findings
review_findings   == length of review.findings[]
review_dropped    == review.dropped
```

`clones[]` holds only what was cloned and read, so `repos_analyzed` is its length by definition.
`repos_skipped` counts the repositories the operator named that never got there — a clone that
failed, a tree that could not be read — each with a reason in `open-questions.md`. The two together
are what the operator asked for. A repository that failed contributes zero facts, not fewer facts,
and it is never quietly absent.
