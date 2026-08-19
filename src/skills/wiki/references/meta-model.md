# Meta-model

The entity model both altitudes are built from, and the algorithms that turn project-altitude
records into product-altitude documents.

## Contents

- [1. Why records, not just prose](#1-why-records-not-just-prose)
- [2. Engineering entities](#2-engineering-entities)
- [3. Interface records](#3-interface-records)
- [4. The match key](#4-the-match-key)
- [5. The suffix ladder](#5-the-suffix-ladder)
- [6. Join residue](#6-join-residue)
- [7. Capability records and clustering](#7-capability-records-and-clustering)
- [8. Constraint records and composition](#8-constraint-records-and-composition)
- [9. Product derivation rules](#9-product-derivation-rules)
- [10. Vocabulary](#10-vocabulary)

---

## 1. Why records, not just prose

Every project document emits normalized JSON records alongside its prose. The product altitude
is computed from those records — never by re-reading the prose.

This matters because prose is not joinable. Two workers describing the same HTTP endpoint in
two repositories will write two different sentences, and no amount of prompting makes those
sentences reconcilable. Two workers emitting the same normalized record produce the same
content-addressed id, and the join becomes arithmetic.

So the division is: **records carry identity and structure, prose carries meaning.** A product
document's tables come from the records; its narrative cites the project documents.

Records are written to `_state/interfaces/<project-id>.json` and `_state/entities/<project-id>.json`
as the worker writes the corresponding document.

## 2. Engineering entities

| Id | Entity | What counts as one | Backstage / C4 analogue |
|---|---|---|---|
| `prj.*` | Project | one deployable unit — a repository, or a bounded service inside a monorepo | Component |
| `mod.*` | Module | a coherent internal boundary: a package, a directory with its own responsibility | C4 Component |
| `run.*` | Runtime unit | something that runs: a container, a serverless function, a cron job, a worker | — |
| `if.*` | Interface | a contract crossing the project boundary in either direction | API |
| `ent.*` | Data entity | a persisted shape: a table, a collection, a schema type | Resource |
| `flw.*` | Dataflow | an ordered path through interfaces, from ingress to terminal effect | C4 Dynamic |
| `dep.*` | Dependency | an internal project edge, or an external vendor or library | `dependsOn` |
| `cap.*` | Capability | a user-observable ability the code implements | the bridge to product |
| `cst.*` | Constraint | a hard limit the code imposes on behavior | the bridge to product |
| `rsk.*` | Risk | a debt, coupling, or operational hazard signal | — |

Relations use Backstage's vocabulary verbatim, so the graph is interoperable with a software
catalog if the organization already has one: `ownedBy`, `partOf`, `providesApi`, `consumesApi`,
`dependsOn`.

`cap.*` and `cst.*` are the only entities that exist to serve the product altitude. Everything
else is engineering description that happens to be joinable.

## 3. Interface records

Two files per project, JSON Lines. Every record carries its own evidence, so every edge in the
final graph is itself closure-compliant.

**Provided** — `_state/interfaces/<pid>.provides.jsonl`:

```json
{"project_id": "prj.gh4821932", "kind": "http", "method": "GET",
 "path": "/v2/users/{id}/orders", "auth": "bearer", "transport": "rest",
 "detector": "chi-router",
 "raw": "r.Get(\"/v2/users/{id}/orders\", h.List)",
 "evidence": {"path": "internal/http/router.go", "lines": "52-52",
              "anchor": "be31c0a49f7d2e18"}}
```

**Consumed** — `_state/interfaces/<pid>.consumes.jsonl`:

```json
{"project_id": "prj.gh5510044", "kind": "http", "method": "GET",
 "path": "${PAYMENTS_BASE_URL}/api/v2/users/:id/orders",
 "base_from_env": "PAYMENTS_BASE_URL", "detector": "axios-literal",
 "raw": "axios.get(`${PAYMENTS_BASE_URL}/api/v2/users/${id}/orders`)",
 "evidence": {"path": "src/clients/payments.ts", "lines": "31-33",
              "anchor": "c0de91b7a4f30012"}}
```

`kind` is one of `http`, `grpc`, `event`, `queue`, `db`, `pkg`.

The `if.*` id is left unset by the worker and assigned by `join_interfaces.sh`. Workers never
mint cross-cutting ids — that is exactly the coordination problem the join exists to avoid.

### Opaque consumers

A call whose target cannot be determined statically — `axios.get(buildUrl(resource, id))` —
is emitted with `"path": null, "status": "opaque"` and its evidence attached. It is counted and
surfaced in `open-questions.md`. It is never guessed at and never silently dropped: a call the
system cannot resolve is a real finding, and hiding it would make coverage look better than it is.

## 4. The match key

A match key is a normalized string. Two records that produce the same key describe the same
interface, regardless of which repository they were found in.

Normalization for `http` and `grpc`:

| Step | Effect |
|---|---|
| lowercase | `/V2/Users` becomes `/v2/users` |
| strip scheme and host | `https://pay.example.com/charges` becomes `/charges` |
| strip `${ENV}`, `$ENV`, `{{tpl}}` | `${BASE}/v2/orders` becomes `/v2/orders` |
| collapse path parameters | `{id}`, `:id`, `<id>`, `%s`, and bare numeric segments all become `{p}` |
| collapse repeated slashes, drop trailing slash | `/v2//orders/` becomes `/v2/orders` |

Result: `http|get|/v2/users/{p}/orders`

Normalization for `event`, `queue`, `db`, and `pkg` is token-based, because these names carry
no path structure and vary by convention:

| Step | Effect |
|---|---|
| de-camel | `OrderCreated` becomes `order_created` |
| lowercase, split on non-alphanumerics | `ORDER-CREATED-V2` becomes `order`, `created`, `v2` |
| drop version tokens matching `^v[0-9]+$` | `v2` is removed |
| drop noise tokens `event`, `events`, `topic`, `queue`, `msg` | `OrderCreatedEvent` loses `event` |
| rejoin with `.` | `order.created` |

All four of `OrderCreated.v2`, `order_created`, `ORDER-CREATED-V2`, and `OrderCreatedEvent`
collapse to `event|order.created`. That is the point.

The `if.*` id is `sha256("if|" + <the provider-side match key>)`, truncated to 12 hex. Because
the provider's key is the canonical one, a consumer that resolves to the same key gets the same
id with no coordination between workers.

## 5. The suffix ladder

Exact key equality is too strict in practice. A gateway prefix, an API version bump, or an
environment-templated base URL will make a genuine match fail.

So each side emits candidate keys from most to least specific, indexed by tier — tier 0 is the
full path, tier 1 drops the first segment, and so on. A match's cost is
`provider_tier + consumer_tier`, and the lowest-cost match wins.

```
provider  /v2/users/{p}/orders     tier 0: http|get|/v2/users/{p}/orders
                                   tier 1: http|get|/users/{p}/orders
                                   tier 2: http|get|/{p}/orders

consumer  ${BASE}/api/v2/users/:id/orders
                                   tier 0: http|get|/api/v2/users/{p}/orders
                                   tier 1: http|get|/v2/users/{p}/orders   <- matches provider tier 0
```

Cost 1. The `/api` gateway prefix is absorbed without anyone maintaining an alias table.

### Guards

Suffix matching over-matches if left unbounded. Four guards, each closing a specific failure:

| Guard | Rule | Failure it prevents |
|---|---|---|
| minimum specificity | keys with fewer than 2 path segments or 2 tokens are excluded from the index | `/health` and `/metrics` would otherwise match every service against every service |
| weak threshold | cost 3 or more is emitted with `status: weak` | a coincidental tail match becomes a confident architectural claim |
| ambiguity | one consumer key hitting providers in two or more distinct projects at equal cost becomes `status: ambiguous`, listing every candidate | silently picking the first match and documenting a wrong dependency |
| env binding bonus | `base_from_env` that resolves through a deployment manifest or `.env.example` to a known project scores cost minus 1 | genuine matches demoted to `weak` purely because of templating |

A `weak` edge renders as a dashed line and **may never support a product-altitude claim**. A
match that is not confident does not get to become documentation.

### Kinds that skip the ladder

`db` matches on `schema.table` after token normalization; two projects that both *write* the
same table produce a `shared-database` warning, which is a coupling finding worth surfacing.
`pkg` matches on exact registry coordinates (`npm:@acme/foo`, `go:github.com/acme/foo`,
`maven:com.acme:foo`), with the provider being the repository whose manifest declares that name.

## 6. Join residue

What does not match is the most valuable output, because it is what nobody knew.

| Residue | Meaning | Where it lands |
|---|---|---|
| **dangling consumer** — `to: null` | this project calls something no project in scope provides | classified by host: a known third-party domain becomes `external-dependency` in `projects/<p>/architecture/external-deps.md`; an internal-looking target becomes `broken-or-undiscovered`, raising an open question and a `rsk.*` of class `integration-gap` |
| **unclaimed provider** | this project exposes an interface nobody in scope calls | `projects/<p>/architecture/unclaimed-surface.md` as `possible-dead-code`. **Suppressed** when the surface is public — `auth: public`, or the repository publishes an `openapi.yaml` — because external consumers are invisible to the traversal and flagging them would be a false positive |
| **ambiguous** | two or more candidate providers at equal cost | listed with all candidates in `products/<p>/gaps.md`; resolvable by a `taxonomy.json` override |
| **opaque** | the consumer's target could not be determined statically | counted in `open-questions.md` |

The suppression rule for unclaimed providers matters more than it looks. Without it, every
public API in the organization is reported as dead code on the first run, and the finding class
becomes noise that reviewers learn to ignore.

## 7. Capability records and clustering

A capability is a user-observable ability. The record:

```json
{"project_id": "prj.gh5510044", "name": "Place an order",
 "verb": "place", "object": "order", "actor": "customer",
 "surface": "ui", "interfaces": ["if.a91c3f0b22d1", "if.3d0e8a11bc42"],
 "flags": ["checkout_v2"],
 "evidence": {"path": "src/pages/Checkout.tsx", "lines": "88-140",
              "anchor": "77aa01bc9e3f4d02"}}
```

### The clustering problem

The same capability appears in several repositories under different names. A web application
calls it "checkout"; the service behind it calls it "place order"; a mobile client calls it
"buy". Clustering on the name fails, and asking a language model to reconcile names across
hundreds of repositories is exactly the unfalsifiable inference this design forbids.

### The clustering rule

Cluster on **interfaces, not names.**

`if.*` ids are content-addressed from the provider-side match key, so a web application
*consuming* `if.X` and a service *providing* `if.X` reference the **identical id**. Capability
records therefore form a bipartite graph against interfaces, and a capability cluster is a
**connected component** of that graph.

```
web.capability("checkout")     -> {if.A, if.B}
service.capability("place order") -> {if.A}
mobile.capability("buy")       -> {if.B}

connected component {if.A, if.B} -> one cap.* spanning all three projects
```

The canonical `cap.*` id is `sha256("cap|" + <sorted if.* ids joined by "|">)` truncated to 12
hex. The display name is taken from the member with the highest confidence, breaking ties by
preferring a record whose `surface` is `ui` — the name a user would recognize.

### Weak merges

Two clusters joined only through a `weak` interface edge are not merged automatically. In
interactive mode the merge is offered for confirmation; in auto mode it is merged only above a
high threshold and otherwise recorded as an open question. A wrongly merged capability is worse
than two unmerged ones, because it silently asserts that two things are the same.

### Capabilities with no interface

A capability evidenced only by local code — a batch report, a scheduled cleanup — has an empty
`interfaces` array and cannot cluster. It stays project-scoped, keyed on
`sha256("cap|" + project_id + "|" + verb + "." + object)`, and is reported in the product
capability map as single-project. This is correct: it genuinely is a single-project capability.

## 8. Constraint records and composition

```json
{"project_id": "prj.gh4821932", "kind": "timeout",
 "subject": "if.a91c3f0b22d1", "value": 2, "unit": "s",
 "scope": "outbound-call",
 "evidence": {"path": "internal/http/client.go", "lines": "22-22",
              "anchor": "0a1b2c3d4e5f6071"}}
```

`kind` is one of `timeout`, `retry`, `rate-limit`, `page-size`, `payload-size`, `quota`,
`validation`, `concurrency`, `sla`.

### Composition

A journey traverses several projects, and each imposes its own limits. The binding constraint
for the journey is the **strictest** one along the path — the weakest link governs, which is
what product needs to know before promising anything.

For each `kind`, composition picks: minimum for `timeout`, `page-size`, `payload-size`,
`quota`, `rate-limit`, `concurrency`; maximum for `retry`; and for `validation` the union of
all rules, since every one of them can reject a request.

### Conflicts

When one project's outbound timeout is shorter than another's advertised SLA — project A
promises a 30 second operation, project B's client times out at 2 seconds — the pair is
reported in `products/<p>/gaps.md` as a `constraint-conflict`. This is a genuine defect class,
found arithmetically, that no single-repository tool can see.

## 9. Product derivation rules

Every product document is one of two things. There is no third category.

| Category | Produced by | Documents |
|---|---|---|
| **computed** | `jq` over `graph.json` and the entity records | `capability-map.md`, `contracts.md`, `constraints.md`, `gaps.md` |
| **narrated** | a worker writing prose that cites project document ids | `overview.md`, `journeys.md`, `glossary.md` |

Computed documents have their tables and diagrams generated before any worker runs, wrapped in
AUTOGEN fences. A narrating worker may add prose around them but may not alter the tables.

Constraints that hold for every product document:

- No `E` label. Not one. Code citations belong to the project altitude.
- Every factual sentence cites at least one `<project-doc-id>#<label>`.
- Sentences that assert nothing are marked `kind: framing` and capped at 30 percent.
- A `weak` interface edge may not support a claim.

`journeys.md` is the one that needs care. The path is computed — walk `graph.json` from a
project entrypoint along `matched` edges to a terminal effect (a database write, an outbound
event, a response to an external actor) — and the worker narrates that computed path. It does
not invent the path. If the graph has no path, the journey is not documented; the absence is
reported instead.

## 10. Vocabulary

Templates draw section names from these, so output matches what practitioners already recognize
rather than inventing a private taxonomy.

| Frame | Used for | Terms |
|---|---|---|
| [C4](https://c4model.com) | `architecture/overview.md` structure | System Context, Container, Component, Code; supplementary System Landscape, Dynamic, Deployment |
| [arc42](https://arc42.org/overview) | section naming across architecture docs | Introduction and Goals, Architecture Constraints, Context and Scope, Solution Strategy, Building Block View, Runtime View, Deployment View, Cross-cutting Concepts, Architecture Decisions, Quality Requirements, Risks and Technical Debt, Glossary |
| [Backstage](https://backstage.io/docs/features/software-catalog/system-model) | entity kinds and relation names | Component, API, Resource, System, Domain; `ownedBy`, `partOf`, `providesApi`, `consumesApi`, `dependsOn` |
| [MADR](https://adr.github.io/madr/) | `architecture/decisions.md` | Title, Status, Context and Problem Statement, Decision Drivers, Considered Options, Decision Outcome, Consequences |
| [DDD context mapping](https://github.com/ddd-crew/context-mapping) | describing inter-project coupling | Shared Kernel, Partnership, Customer/Supplier, Conformist, Anticorruption Layer, Open Host Service, Published Language, Separate Ways |
| Jobs-to-be-Done | capability naming | job statement as verb + object + context; the `verb`/`object`/`actor` fields of a capability record |
| [Impact Mapping](https://gojko.net/books/impact-mapping/) | `products/<p>/overview.md` framing | Goal, Actors, Impacts, Deliverables |

Where a frame offers a section this system has no evidence for, the section is omitted rather
than filled with a placeholder. An empty arc42 heading is worse than a missing one: it reads as
"nothing here" when the truth is "not investigated".
