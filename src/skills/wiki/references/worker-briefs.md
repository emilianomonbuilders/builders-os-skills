# Worker briefs

What a worker is given, what it must return, and the rules it works under.

## Contents

- [1. How a worker is invoked](#1-how-a-worker-is-invoked)
- [2. The evidence pack](#2-the-evidence-pack)
- [3. Project worker brief](#3-project-worker-brief)
- [4. Record schemas](#4-record-schemas)
- [5. Product worker brief](#5-product-worker-brief)
- [6. Rules that apply to every worker](#6-rules-that-apply-to-every-worker)

---

## 1. How a worker is invoked

One worker per project. The orchestrator hands it three things and nothing else:

1. its entry from `_state/plan.json`
2. the path to its `_state/recon/<project-id>.json`
3. the path to this file

The orchestrator does not read repository source code, and it does not summarize the
repository for the worker. Both would defeat the point: the orchestrator's context is the
scarce resource, and a summary written by something that has not read the code is exactly the
kind of confident second-hand description this whole design exists to avoid.

Workers are independent. No worker sees another worker's output, and none of them needs to -
everything that has to be reconciled across repositories is reconciled by
`join_interfaces.sh` and `cluster_capabilities.sh`, arithmetically, after the fact.

**Order matters in one place.** The `interfaces` document must be written before `capabilities`
for the same project, because a capability record references the `if.*` ids that evidence it,
and those ids come from the interface records.

## 2. The evidence pack

A worker never types a file path with a line number attached. It receives an evidence pack -
candidate hits produced by `rg --json`, each already carrying a real path, a real line range,
and a label - and it *selects* from that pack.

```
E1  internal/http/router.go:48-61   matcher: rg:r\.(Get|Post)\(
    48 | func Routes(h *Handler) chi.Router {
    49 |   r := chi.NewRouter()
    ...
```

This is the difference between a citation you can follow and a citation that merely looks like
one. A model asked to recall a line number will produce a plausible integer; a model asked to
pick a label from a list cannot invent a coordinate it never authored.

If the pack contains nothing that supports a claim you want to make, **you do not make the
claim**. Raise an open question instead (section 6).

Need a different search? Ask for one. Requesting `rg --json 'pattern' path/` and getting a new
pack is cheap and correct. Writing the line number from memory is neither.

## 3. Project worker brief

Write the documents listed in your plan entry, in this order: `interfaces` first, then the
remaining architecture documents, then the product documents.

For each document:

1. Read your recon file. `signals`, `entrypoints` and `candidate_paths` tell you where to look;
   `truncated` tells you whether the file list you are working from is complete.
2. Request evidence packs for the specific things you intend to describe. Stay inside the
   `evidence_budget` in your plan entry.
3. Write the document in the shape in [wiki-contract.md](wiki-contract.md) section 3.
4. Emit the entity records your plan entry's `emits` field lists, to
   `_state/interfaces/<pid>.*.jsonl` and `_state/entities/<pid>.*.jsonl`.

### What each document is for

| Document | Answers | Emits |
|---|---|---|
| `architecture/overview.md` | What is this, where does it start, what does it run as? Boundary, runtime units, entrypoints, stack, ownership from CODEOWNERS | `prj`, `mod`, `run` |
| `architecture/interfaces.md` | What crosses the boundary, in and out? | `if` |
| `architecture/dataflow.md` | How does a request or message move through, and where can it fail? | `flw` |
| `architecture/dependencies.md` | What does this need, internally and externally? | `dep` |
| `architecture/data-model.md` | What is persisted, who owns it, what is sensitive? | `ent` |
| `architecture/runtime.md` | How is it deployed, configured, scaled? | `run` |
| `architecture/constraints.md` | What hard limits does the code impose? | `cst` |
| `architecture/security.md` | How are identity, authorization and secrets handled? | `rsk` |
| `architecture/quality.md` | What is tested, what is gated, where is the churn? | `rsk` |
| `architecture/decisions.md` | What was decided, and against what alternatives? | - |
| `product/capabilities.md` | What can a user do, and what proves it? | `cap` |
| `product/constraints.md` | What limits must a product promise respect? | `cst` |
| `product/integration-surface.md` | What can another team build on? | - |
| `product/feature-flags.md` | What is shipped but dark, rolling out, or dead? | - |
| `product/state-of-play.md` | What is actively moving right now? | - |

Section vocabulary comes from [meta-model.md](meta-model.md) section 10 - C4 for boundaries,
arc42 for section names, MADR for decisions. **Omit a section you have no evidence for.** An
empty heading is worse than a missing one: it reads as "nothing here" when the truth is "not
investigated", and a reader cannot tell those apart.

### Writing capabilities

A capability is something a *user* can do, named the way a user would name it. Not "exposes
POST /v2/charges" - that is an interface. "Place an order" is a capability.

Each record must list the `if.*` ids that evidence it, because those ids are what let the same
capability, found in a storefront and in the service behind it under two different names, be
recognized as one thing. A capability with no interfaces stays project-scoped, which is the
right answer for a batch job or a scheduled report.

Prefer the user's vocabulary over the code's. If the code says `chargeCreate` and the UI says
"Pay now", the capability is "Pay now" - the clustering does not care what you call it, but a
human reading the capability map does.

## 4. Record schemas

Emit these as JSON Lines, one object per line.

**`_state/interfaces/<pid>.provides.jsonl`** - contracts this project offers:

```json
{"project_id": "prj.gh1001", "kind": "http", "method": "GET",
 "path": "/v2/users/{id}/orders", "auth": "bearer", "transport": "rest",
 "detector": "chi-router", "raw": "r.Get(\"/v2/users/{id}/orders\", h.List)",
 "evidence": {"path": "internal/http/router.go", "lines": "52-52", "anchor": "be31c0a49f7d2e18"}}
```

**`_state/interfaces/<pid>.consumes.jsonl`** - contracts this project calls. Note `edge_id` and
`base_from_env`:

```json
{"edge_id": "ce.gh1002.0001", "project_id": "prj.gh1002", "kind": "http", "method": "GET",
 "path": "${PAYMENTS_BASE_URL}/api/v2/users/:id/orders", "base_from_env": "PAYMENTS_BASE_URL",
 "detector": "axios-literal",
 "evidence": {"path": "src/clients/payments.ts", "lines": "31-33", "anchor": "c0de91b7a4f30012"}}
```

`kind` is `http`, `grpc`, `event`, `queue`, `db` or `pkg`. Write the path exactly as it appears
in the source, environment templates and all - normalization is `join_interfaces.sh`'s job, and
it needs the original to do it well.

A call whose target cannot be determined statically - `axios.get(buildUrl(resource, id))` - is
emitted with `"path": null, "status": "opaque"` and its evidence. It is counted and surfaced.
Do not guess what it resolves to, and do not omit it: a call the system cannot read is a real
finding about the codebase.

**`_state/entities/<pid>.capabilities.jsonl`**:

```json
{"project_id": "prj.gh1002", "name": "Place an order", "verb": "place", "object": "order",
 "actor": "customer", "surface": "ui", "confidence": "high",
 "interfaces": ["if.9f8b02f0404f"], "flags": ["checkout_v2"],
 "evidence": {"path": "src/pages/Checkout.tsx", "lines": "88-140", "anchor": "77aa01bc9e3f4d02"}}
```

`surface` is `ui`, `api`, `cli`, `batch` or `webhook`.

**`_state/entities/<pid>.constraints.jsonl`**:

```json
{"project_id": "prj.gh1001", "kind": "timeout", "subject": "if.9f8b02f0404f",
 "value": 2, "unit": "s", "scope": "outbound-call",
 "evidence": {"path": "internal/http/client.go", "lines": "22-22", "anchor": "0a1b2c3d4e5f6071"}}
```

`kind` is `timeout`, `retry`, `rate-limit`, `page-size`, `payload-size`, `quota`, `validation`,
`concurrency` or `sla`. `scope` distinguishes a limit this project *imposes on callers*
(`inbound-sla`) from one it *is subject to* (`outbound-call`) - the composition step needs both
to spot a caller timing out faster than the callee promises to answer.

## 5. Product worker brief

You write only the narrated product documents: `overview.md`, `journeys.md`, and `glossary.md`
when it applies. The computed ones - `capability-map.md`, `contracts.md`, `constraints.md`,
`gaps.md` - are already written by `gen_product_docs.sh`. Read them; do not rewrite them.

Your inputs are project documents, `graph.json` and `_state/capabilities.json`. You have no
access to repository source code, and that is the point: **you cannot introduce a fact**. Every
factual sentence you write cites a project document by id and label:

```markdown
Checkout cannot complete while payments is unavailable, because the charge call is
synchronous. [prj.gh1001.arch.dataflow#C2]
```

A sentence that asserts nothing - "This section describes how checkout is composed." - is
marked `kind: framing` in the meta block and needs no citation. Framing is capped at 30% of a
document's claims. It is an exemption for connective prose, not a way to write uncited text.

For `journeys.md`, the path is computed: walk `graph.json` from an entrypoint along `matched`
edges to a terminal effect. You narrate that path. You do not construct one. If the graph
contains no path between two projects a journey would need, say so - a missing link is a
finding about the organization, and inventing the connective step hides it.

Never cite a `weak` edge. Never write an `E` label; that is a lint error at this altitude,
because it means a product document has started stating facts of its own.

## 6. Rules that apply to every worker

**Evidence or an open question. There is no third option.** If you cannot support a statement
from the pack, write the question instead, into `open-questions.md`:

```json
{"qid": "Q-gh1001-0007", "status": "open", "project": "prj.gh1001",
 "blocks": ["prj.gh1001.arch.overview#C2"],
 "question": "Is the 2s timeout on /v2/charges a deliberate SLA or a leftover default?",
 "searched": ["rg 'timeout' config/", "rg 'Charge.*Timeout' internal/"],
 "why_not_derivable": "the value is injected from a secret store; no repository artifact sets it",
 "asked_at": "2026-08-19", "answer": null}
```

`searched` and `why_not_derivable` are required. They are what make "I could not find it"
auditable, and what stops the escape hatch from becoming the path of least resistance.

**Read manifests whole.** `package.json`, `go.mod`, `pom.xml` and the rest are read completely
or not at all. A dependency list built from half a file looks exactly like a complete one.

**Do not describe generated code as intent.** A `*_pb.go` or `.generated.*` file tells you what
a generator emitted, not what anyone decided. Cite the generator's configuration - `buf.yaml`,
`openapi.yaml`, a `//go:generate` line - or raise an open question.

**Say what you did not cover.** If your recon file has `truncated: true`, the file list you
worked from was cut short by the provider, and every count you produce is a lower bound. Put
that in the document.

**Do not edit outside an AUTOGEN fence**, and do not open a document lacking `autogen: true`.
Those files belong to whoever wrote them.

**Write one line of `summary` frontmatter, 160 characters at most.** It is the only thing that
reaches `map.md`, which is the first and often the only thing another agent will read about
your document. Describe what is in the file, not that the file exists: "How a charge request
flows from edge router to ledger write, and where it can fail" is useful; "Dataflow
documentation for the payments service" is not.
