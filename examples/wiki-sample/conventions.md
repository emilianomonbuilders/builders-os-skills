---
summary: The contract for reading this wiki - identifiers, citations, confidence and staleness.
autogen: true
---

# Conventions

You are reading a generated wiki. This file is its contract: what the identifiers mean,
how a statement is supported, and how to check one.

## The one rule that matters

**Projects are the only source of truth.** A document under `products/` never states a
fact of its own. Every factual sentence there cites a project document, and every factual
sentence in a project document cites a file and a line range at a pinned commit.

So any product statement can be checked, mechanically, in two hops:

1. Find the bracketed citation after the sentence, for example `[prj.gh1001.arch.overview#C2]`.
2. Open that document, find `C2` in its `json wikify` block, and read its `support`.
3. That support names an `E` label whose record gives `path`, `lines` and an `anchor`,
   resolved against the document `ref_sha`.

If a statement has no citation, it is either marked `kind: framing` (it asserts no fact)
or it is a defect - the linter fails on unsupported claims, so it should not be here.

Confidence is computed, not asserted. `low` means the code was hard to read statically -
usually heavy code generation - not that the statement is probably wrong.

What is missing is written down too. `open-questions.md` lists what could not be derived
from the repositories, with the searches that were tried. Absence of a document is
meaningful: `map.md` records which documents were skipped and which signal was absent.

Machine-readable: `index.json` mirrors `map.md`; `graph.json` holds the cross-project
interface and capability graph, including the links that did **not** resolve.

---

## 1. Altitudes

Two altitudes. Generation flows up, consumption flows down.

| Altitude | Path | Source of truth | May cite |
|---|---|---|---|
| project | `projects/<slug>/` | the repository itself | `E` (code), `H` (human) |
| product | `products/<slug>/` | project-altitude documents | `<project-doc-id>#<label>` only |

A product document that contains a code citation is invalid. That single rule is what makes
"products add framing, never facts" mechanically checkable rather than aspirational — the
linter rejects any `E` label above the project altitude.

## 2. Identifiers

Identifiers never derive from names, because repositories get renamed and every existing
citation would break. They derive from immutable provider handles or from content.

### Scoped entities

```
prj.<provider><handle>     prj.gh4821932  prj.gl77413  prj.adoa1b2c3d4
prd.<slug>                 prd.checkout
fam.<slug>                 fam.commerce
```

`<provider>` is `gh` | `gl` | `ado`. `<handle>` is the provider's immutable numeric id or GUID
with non-alphanumerics stripped:

| Provider | Handle source |
|---|---|
| GitHub | `gh api repos/{owner}/{repo} --jq .id` |
| GitLab | `glab api projects/{urlencoded} --jq .id` |
| Azure DevOps | `az repos show --query id` |

Products and families are curated in `_state/taxonomy.json`, never inferred silently.
Inferring a product boundary from code alone produces exactly the kind of unfalsifiable claim
this contract forbids, so an inferred assignment is always either confirmed by a human or
carried as an open question.

`_state/ids.json` records the binding and every alias a project has ever had:

```json
{"prj.gh4821932": {"slugs": ["payments-api", "payments-svc"],
                   "current": "payments-api", "first_seen": "2026-08-19"}}
```

A rename appends to `slugs`. Every citation ever written stays valid.

### Content-addressed entities

These have no provider handle, and the same real-world thing must get the same id when two
independent workers discover it in two different repositories. The id is a hash of a
normalized natural key:

```
if.<12hex>    interface     sha256("if|"  + <match key>)          see section 6 of meta-model.md
ent.<12hex>   data entity   sha256("ent|" + <schema>.<table>)
flw.<12hex>   dataflow      sha256("flw|" + <ordered if.* ids joined by ">">)
dep.<12hex>   dependency    sha256("dep|" + <ecosystem>:<coordinate>)
mod.<12hex>   module        sha256("mod|" + <prj id> + "|" + <normalized path>)
run.<12hex>   runtime unit  sha256("run|" + <prj id> + "|" + <unit name>)
cap.<12hex>   capability    assigned by clustering — see meta-model.md
cst.<12hex>   constraint    sha256("cst|" + <kind> + "|" + <scope id> + "|" + <normalized subject>)
rsk.<12hex>   risk          sha256("rsk|" + <class> + "|" + <scope id> + "|" + <normalized title>)
```

Truncation to 12 hex characters is deliberate: long enough that collision across an
organization's worth of entities is not a practical concern, short enough to read in a table.

### Document ids

```
<owner-id>.<section>.<name>

prj.gh4821932.arch.overview
prj.gh4821932.prod.capabilities
prd.checkout.capability-map
```

`<section>` is `arch` or `prod` for project documents, omitted for product documents. The
document id must agree with the file path; the linter checks both directions.

## 3. File anatomy

Every generated markdown file has exactly this shape, in this order:

```
---
<frontmatter: flat scalars and inline string arrays only>
---
```json wikify
<the meta block>
```

# Title

<body, containing AUTOGEN fences>
```

Nothing else may appear before the first `#` heading.

## 4. Frontmatter

**Flat scalars and inline arrays only.** No nested maps, no multi-line scalars (`>` or `|`),
no line beginning with whitespace. This is enforced, not merely preferred: parsing general
YAML in POSIX awk is not achievable within this skill's dependency budget, and a parser that
silently mis-reads a value is worse than one that refuses. All structure lives in the meta
block instead. A frontmatter line matching `^[[:space:]]` or ending in `[:>|][[:space:]]*` is
a hard lint failure.

### Project document

```yaml
---
id: prj.gh4821932.arch.overview
altitude: project
doc_kind: architecture-overview
family: fam.commerce
product: prd.checkout
project: prj.gh4821932
template: architecture-overview@1
ref_sha: 9c1f0a3e2b7d4f8a1c0e5b3d9a6f2e8c4b1d7a30
last_verified: 2026-08-19T09:14:22Z
confidence: high
autogen: true
summary: How a charge request flows from edge router to ledger write, and where it can fail.
source_globs: ["internal/http/**", "internal/ledger/**", "go.mod"]
---
```

### Product document

```yaml
---
id: prd.checkout.capability-map
altitude: product
doc_kind: capability-map
family: fam.commerce
product: prd.checkout
template: capability-map@1
last_verified: 2026-08-19T09:31:05Z
confidence: medium
autogen: true
summary: Which projects implement each checkout capability, and how strong the evidence is.
derived_from: ["prj.gh4821932.prod.capabilities", "prj.gh5510044.prod.capabilities"]
derived_digest: 4f2a9b1c8e30
---
```

### Field reference

Every field exists because a named consumer reads it. There are no decorative fields.

| Field | Altitude | Consumer |
|---|---|---|
| `id` | both | uniqueness check; the target of two-hop citation resolution |
| `altitude` | both | the linter's citation rules; index grouping |
| `doc_kind` | both | template selection; catalog lookup |
| `family` | both | grouping in `map.md` and `index.json` — this is what makes a flat directory tree navigable |
| `product` | both | grouping; the project-to-product edge |
| `project` | project | the project-to-repo edge |
| `template` | both | `name@version`; part of the cache key, so a template bump forces regeneration |
| `ref_sha` | project | the commit every `E` citation resolves against; the base for `git diff` on re-run |
| `last_verified` | both | staleness reporting; attestation age |
| `confidence` | both | **computed from citation terminals, never authored**; consumers use it to weight a claim |
| `autogen` | both | `true` means regenerable. Absent or `false` means hand-written and never opened for writing |
| `summary` | both | one line, 160 characters maximum, no newline — the **only** input to `map.md` and `index.json` |
| `source_globs` | project | intersected with `git diff --name-only` to decide whether this document needs regeneration |
| `derived_from` | product | the citation targets one altitude down; the cascade edge |
| `derived_digest` | product | hash over children's meanings; changes only when a child's meaning changed |

Keys prefixed `x_` are user extensions. The generator preserves them verbatim across
regeneration and ignores them otherwise.

## 5. The meta block

A fenced block with the info string `json wikify`, immediately after the frontmatter. It
carries everything the frontmatter cannot: evidence records, claim records, and blocked
questions.

```json
{
  "evidence": {
    "E1": {"path": "internal/http/router.go", "lines": "48-61",
           "anchor": "39497a728494ba17", "class": "code",
           "matcher": "rg:r\\.(Get|Post)\\("},
    "H1": {"class": "human", "qid": "Q-gh4821932-0007",
           "attested_by": "ana@example.com", "attested_at": "2026-08-19",
           "ref": "https://tracker.example.com/PAY-901",
           "statement": "The 2s timeout is a deliberate SLA."}
  },
  "claims": {
    "C1": {"text_hash": "7b21f0a4", "support": ["E1"]},
    "C2": {"text_hash": "c0937ae1", "support": ["E1", "H1"]},
    "C3": {"kind": "framing", "support": []}
  },
  "blocked_by": ["Q-gh4821932-0011"]
}
```

Product documents use the same shape, but `evidence` holds only `H` records and `support`
entries are cross-document tokens:

```json
{"claims": {"C1": {"text_hash": "91cc02de",
                   "support": ["prj.gh4821932.prod.capabilities#C4",
                               "prj.gh5510044.prod.capabilities#C2"]}}}
```

## 6. Labels and citations

Three label namespaces, all local to the document that declares them.

| Label | Meaning | Legal at | Terminates a support chain |
|---|---|---|---|
| `E<n>` | code evidence | project only | yes, as `code` |
| `H<n>` | human attestation | both | yes, as `human` |
| `C<n>` | a claim — one factual sentence of prose | both | no; must carry `support` |

In the body, a claim is cited by a bracketed label placed after the sentence it supports:

```markdown
The router registers eleven public routes, all behind bearer auth. [C1]

Checkout cannot complete while payments is unavailable, because the charge call is
synchronous. [prj.gh4821932.arch.dataflow#C2]
```

A bare `[C1]` refers to a claim in the current document. A qualified
`[<doc-id>#<label>]` refers to a claim or evidence record in another document.

### Closure

Every claim must have every root-to-leaf support path terminate at `code` or `human`. The
linter walks `support` recursively with a cycle guard and fails on:

| Terminal | Meaning |
|---|---|
| `unsupported` | a claim with empty `support` and no `kind: framing` |
| `dangling` | `support` names a document or label that does not exist |
| `cycle` | the support graph loops |

`kind: framing` is the only legal supportless claim. It marks a sentence that asserts no fact —
"This section describes how checkout is composed." Framing claims are capped at 30 percent of
a document's claims so the escape hatch cannot become a blanket exemption.

## 7. Evidence

An evidence record is produced by a program, never by a language model.

```json
{"path": "internal/http/router.go", "lines": "48-61",
 "anchor": "39497a728494ba17", "class": "code",
 "matcher": "rg:r\\.(Get|Post)\\("}
```

`path` is repository-relative. `lines` is a one-based inclusive range resolved against the
document's `ref_sha`. Both come from `rg --json`, which reports true `line_number` values —
it is the only permitted source of line numbers in this system. A worker selects an existing
label from an evidence pack; it never authors a coordinate, so it cannot invent one.

`anchor` is `sha256` of the cited lines with all whitespace removed, truncated to 16 hex
characters. Re-verifying it detects content that shifted inside a file whose path and commit
still look plausible — the failure a path-and-sha check alone will miss.

`matcher` records the search that found the evidence, so a reviewer can reproduce it.

### Ineligible as evidence

Generated output cannot support a claim about intent, and the wiki cannot cite itself:

- files matching `*_pb.go`, `*.generated.*`, `*.g.dart`, `*_generated.*`
- anything under `node_modules/`, `vendor/`, `dist/`, `build/`, `target/`, `.next/`, `out/`
- files whose first line matches `Code generated .* DO NOT EDIT`
- any path inside the wiki root, any file containing an `AUTOGEN` marker, and any repository
  carrying `.wikify/marker.json`

When the only available support for a claim is generated output, cite the generator's
configuration instead — `buf.yaml`, `openapi.yaml`, a `//go:generate` directive — or raise an
open question. Do not cite the artifact.

## 8. Confidence

Computed from the claim terminals of the document, never authored:

| Value | Rule |
|---|---|
| `high` | all terminals are `code`, and the project carries no `codegen_risk` signal |
| `medium` | at least one terminal is `human`, or the document is product altitude |
| `low` | the project carries `codegen_risk`, or any supporting interface match scored `weak` |

Consumers should read `low` as "this describes what the code appears to do, and the code is
hard to read statically" — not as "probably wrong".

## 9. Open questions and human attestation

When a fact is needed but not derivable, it becomes a record in `open-questions.md` — never a
sentence in a document.

```json
{"qid": "Q-gh4821932-0007",
 "status": "open",
 "project": "prj.gh4821932",
 "blocks": ["prj.gh4821932.arch.overview#C2"],
 "question": "Is the 2s timeout on /v2/charges a deliberate SLA or a leftover default?",
 "searched": ["rg 'timeout' config/", "rg 'Charge.*Timeout' internal/"],
 "why_not_derivable": "the value is injected from a secret store; no repository artifact sets it",
 "asked_at": "2026-08-19",
 "answer": null, "answered_by": null, "answered_at": null, "answer_ref": null}
```

`searched` and `why_not_derivable` are mandatory. They make "I could not find it" auditable and
stop the escape hatch from becoming a lazy default; a record with an empty `searched` is a lint
warning.

### Promotion

A human answers by filling `answer`, `answered_by`, `answered_at`, optionally `answer_ref`, and
setting `status: answered`. The next run converts the record into an `H` evidence entry in each
blocked document and rewrites the blocked claim's `support` from `[]` to `["H1"]`.

Closure is preserved because `human` is a declared terminal class. The wiki never presents an
assertion as code-derived — `map.md` reports the code-derived and human-attested claim counts
side by side, so a wiki that is largely assertion is visibly so.

Human evidence carries no `anchor`, so it cannot go stale on a code change. Instead it carries
`attested_at`, and an attestation older than the configured TTL (default 365 days) is reported
as `stale-attestation`.

## 10. AUTOGEN fences

Generated regions are fenced. Everything outside a fence is human property and survives every
regeneration.

```markdown
<!-- AUTOGEN:BEGIN block=overview template=architecture-overview@1 key=b71e0c93a4d5 -->
Generated prose and tables.
<!-- AUTOGEN:END block=overview -->

## Notes from the platform team

Hand-written. The generator will never touch this.
```

Rules:

- A document without `autogen: true` in its frontmatter is never opened for writing.
- A document with no recognized id is ignored entirely, never deleted.
- Frontmatter is rewritten wholesale except `x_`-prefixed keys.
- If the content inside a fence no longer matches the recorded digest, a human edited inside
  the fence. The run does not overwrite: it writes `<name>.md.wikify-new` alongside and
  reports a conflict.
- Removed documents move to `_state/attic/<date>/` rather than being deleted.

## 11. Digests and freshness

| Digest | Over | Purpose |
|---|---|---|
| `content_digest` | the whole file | detects any edit at all |
| `meaning_digest` | `summary` + sorted claim `text_hash` values + sorted evidence anchors | changes only when the document's assertions changed |
| `derived_digest` | sorted `(child id, child meaning_digest)` pairs | a product document's view of its children |

The two-gate cascade follows directly: a project document regenerates, its `meaning_digest` is
recomputed, and if it is unchanged the cascade stops — the language model produced different
prose but said the same thing, so nothing above needs to move. If it changed, dependent product
documents recompute `derived_digest` and stop in turn if that is unchanged.

A dependency version bump therefore terminates at the project altitude with no product-altitude
regeneration at all.

## 12. Reserved paths

| Path | Meaning |
|---|---|
| `map.md` | entrypoint; complete file inventory with a description for every file |
| `conventions.md` | this contract, rendered for consumers |
| `index.json` | machine mirror of `map.md` |
| `graph.json` | interface and capability graph |
| `open-questions.md` | the records in section 9 |
| `changelog.md` | per-run diff summary |
| `_state/` | generator-private. Consumers ignore it entirely |

`_state/` holds `inventory.json`, `taxonomy.json`, `ids.json`, `plan.json`, `docs.json`,
`versions.json`, `progress.json`, `recon/`, `interfaces/`, `clones/`, `attic/`.

---

_Rendered from the wikify wiki contract, version 0.1.0. Do not edit: rebuilt on every run._
