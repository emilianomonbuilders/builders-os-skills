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

Three rules hold everywhere:

- **A fixed set of files.** No file is conditional. A document with nothing to report keeps its
  headings and states the absence plus what was searched. A missing section and a section nobody
  got to must not look the same.
- **Three frontmatter fields, always.** `id`, `summary`, `sources`. Nothing else is required and
  nothing else is read.
- **Altitude is vocabulary.** Project documents are written in the code's words, product documents
  in the user's. The section after next is the whole rule, and `validate.sh` `V16` enforces its
  floor.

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

## Altitude is vocabulary

The `sources` rule says where a document's evidence comes from. This one says what words it is
written in, and it is the same rule seen from the other side: a document written at the wrong
altitude is citing the wrong things.

At **project** altitude the vocabulary is the code's. A route, a handler, a table, a line range —
precision there is the entire point, and it is what makes a citation checkable.

At **product** altitude the vocabulary is the user's: what a person can do, why they would want to,
and whether it works today. A product document is read by someone deciding what this organization
offers and where it is going. A route count tells them nothing, and reads as though nobody involved
knew either.

This is not a matter of taste. It has already failed once, on real output:

| | |
|---|---|
| What one repository's own `README.md` said, in the clone that run read | "AIFramer gives SaaS and platform teams an embedded agent-building layer for their products." |
| What the run wrote into `products/aiframer/overview.md` | "An org/project/customer/environment management platform: one backend, one SPA client, and a marketing site with no runtime link to either." |

Both sentences describe the same three repositories, and only one of them describes a product. The
second is what the product altitude becomes when it is written in the code's words: a component
inventory with the product taken out. Every fact in it is true.

`scripts/validate.sh` `V16` enforces the floor of this across `products/` and `portfolio.md`.
Banned there: an HTTP verb with a path, a `/v1`-style path fragment, a file path, and the words
`endpoint`, `route`, `handler`, `middleware`, `CRUD` — counts included, because "51 HTTP routes" is
the same failure with a number in front of it. Deliberately legal, because plenty of products sell
exactly these to their users: `API`, `API key`, `webhook`, `SDK`, `agent`, `environment`.

The check is a floor, not the standard. A product document can pass `V16` and still be a component
inventory. Two habits are what actually clear the bar:

- **Name the thing by what it does for someone, not by what provides it.** "The storefront gives up
  before the payments product promises to answer" says the same thing as a verb and a path, and
  says it to a reader who does not have the codebase open. Which call it was is the project
  document's business, and it is one citation away.
- **Citations belong in `sources` and in evidence columns, not in every sentence.** Prose that runs
  "per `prj.x.product`, a user can … and per `prj.y.interfaces` …" is unreadable as product
  documentation and carries nothing the frontmatter does not already carry. Cite in the column;
  write the prose as prose.

---

## Root

```
<repo-root>/wiki/
│
├── map.json ──────────────────────────────────────────────────────────────────────
│     The meta model. Every file, every id, every relationship. No frontmatter —
│     it is JSON. Full schema at the end of this file. Written by the orchestrator
│     and by nothing else; scripts/validate.sh checks it against what is on disk.
│
├── README.md ─────────────────────────────────────────────────────────────────────
│     id       wiki.readme
│     summary  what this wiki covers, and as of when
│     sources  ids of the root documents it summarizes
│     body     ## How to read this wiki   the levels, and which to start from
│              ## Products                one line per product — its offer, not its parts
│              ## Projects                one line per project, from its overview summary
│              ## Coverage and limits     repos in scope / documented / skipped, and why
│
├── portfolio.md ──────────────────────────────────────────────────────────────────
│     id       wiki.portfolio
│     summary  what this organization offers, in one line
│     sources  ids of every prd.*.overview and prd.*.capability-map
│     body     ## What this organization offers  one paragraph per product: who for, what
│                                               problem, what changes for them
│              ## Who each product serves       table: product | actor | the job they hire
│                                               it for | evidence
│              ## Where products overlap        the same job served twice, shared foundations,
│                                               one capability in two products — and whether
│                                               it looks deliberate
│              ## Where this is heading         the direction each product's code shows it
│                                               building toward. Intent, never behavior
│              ## What this cannot tell you     no roadmap, no revenue, no customers, no
│                                               usage. Code shows intent and shipped state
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

`portfolio.md` and `architecture.md` are the same organization at two altitudes, and both are
needed. `architecture.md` answers "what calls what"; `portfolio.md` answers "what does this company
offer, to whom, and where is it going". A reader who only ever gets the first one has been handed a
call graph and told it is a strategy. It is written in the product vocabulary and `V16` applies to
it, so a landscape of services belongs in `architecture.md` and nowhere near this file.

`open-questions.md` is one file at the root rather than a sidecar per project, and that is safe
because **no sub-agent ever writes it**. Concurrent appends to one file do lose most of the writes,
which is why the ability was removed rather than the practice discouraged: every agent returns its
questions, and the orchestrator writes this file once at step 6 from all of them. See
[workflow.md](workflow.md).

Question ids are `Q-<project-slug>-<nnnn>`. `searched` and `why not derivable` are mandatory —
they are what make "I could not find it" auditable instead of the path of least resistance. The
id being namespaced by slug is also what makes the merge a concatenation: agents running at the
same time structurally cannot collide on a question id, and nothing has to renumber. Do not
replace it with a global counter.

---

## Products

Derived from the project level. Cites it, adds framing, states no facts of its own — and this is
the altitude the wiki exists for. Everything below `products/` is downstream evidence.

```
products/<product-slug>/
│
├── overview.md ───────────────────────────────────────────────────────────────────
│     id       prd.<product-slug>.overview
│     summary  what this product is, in one line — the offer, never the parts
│     sources  ids of the prj.* documents this was written from
│     body     ## What this product is        who it is for, the problem it removes, what
│                                            changes for them. This paragraph leads the file
│              ## Who it is for               table: actor | the job they hire it for | what
│                                            success looks like | evidence
│              ## How it is used              the primary journeys, end to end, across projects
│              ## The language of the domain  table: term | what it means | where a reader
│                                            meets it | evidence
│              ## Where it is today           what a person can actually accomplish now, and
│                                            what is only designed. Product terms, not counts
│              ## Projects that deliver it    table: project | role | what it contributes
│              ## What it is not              boundaries, and what a reader will look for and
│                                            not find
│
├── capability-map.md ─────────────────────────────────────────────────────────────
│     id       prd.<product-slug>.capability-map
│     summary  what this product lets people do, and how much of it is real
│     sources  ids of every prj.<slug>.product in this product
│     body     ## Capabilities            table: capability | job it serves | implemented by |
│                                         also in | maturity | evidence — rows serving the
│                                         same job sit together
│              ## Reading this table      what "also in" means, what each maturity value
│                                         means, and why a name in "also in" is not a member
│
└── gaps.md ───────────────────────────────────────────────────────────────────────
      id       prd.<product-slug>.gaps
      summary  where this product does not hold together, in one line
      sources  ids of the prj.* documents and wiki.architecture
      body     ## Promises the product does not keep  a surface a person can reach that leads
                                                     nowhere, a journey that dead-ends, a
                                                     capability offered on one surface and
                                                     missing from another
               ## Broken or unresolved integrations  calls that resolve to nothing, or to two things
               ## Conflicting limits                 a caller giving up faster than the callee promises
               ## Surface nobody calls               provided interfaces with no consumer in scope
               ## What none of this proves           each row's false-positive mode, per row
```

**The first paragraph of `overview.md` is the product, and it leads.** Who it is for, the problem it
removes, what changes for them. Not what it is built out of. If a reader has to reach "Projects that
deliver it" to find out what the product does, the document has failed at the one thing only it can
do.

**A product summarized as its parts is a missing value proposition, not a short one.** If no project
document carries a positioning statement, that is an open question with an id in
`open-questions.md` — never a paragraph assembled from a component list, which reads exactly like a
researched answer and is not one.

**Capability naming is the user's, not the code's.** If the code says `chargeCreate` and the UI says
"Pay now", the capability is "Pay now". And the test that catches the near-miss: **a map whose rows
are mostly "Manage \<noun\>" has transcribed a resource list, not found a product's capabilities.**
One real run produced twenty rows, nine of them "Manage" followed by a table name, and passed every
check in this document at the time.

**`job it serves` is what a person was trying to get done**, and it is what makes the map readable
by someone who does not already know the domain. Several capabilities serving one job is the normal
case; a job column that just restates the capability means the job was never identified.

**`maturity` is the controlled vocabulary from `prj.*.product`** — `shipped`, `partial`, `stubbed`,
`dark`, `absent-by-design` — carried up unchanged. A capability map with no maturity column invites
the reader to assume everything in it works.

**`implemented by` is this product's projects; `also in` is everybody else.** A capability shared
across two products is a real finding, so the map does not hide it — but a project listed under
`also in` is not a member of this product, and the table says so.

**A `low`-confidence relationship may not support a capability claim.** A coincidental tail match
between two path suffixes is not an architecture, and cost matters here: a wrong edge asserted
confidently is worse than an edge reported as unresolved.

**`gaps.md` states the gap as what happens to a person.** A fully-styled invite dialog whose submit
button does nothing is "a member cannot be invited, and the product does not say so" — not an
observation about an unwired handler. Which call is missing is the project document's fact, and
`gaps.md` cites it. This file is the most technical of the three and `V16` still applies to it:
naming the exact call here is precisely the job it is supposed to delegate downward.

**Two of its sections now read a fact instead of inferring one.** `## Surface nobody calls` reads
the `Provided and not consumed` table of each project's `interfaces.md`, computed once at the
barrier join rather than guessed at from the absence of an edge. And `## Promises the product does
not keep` gains a species it could not previously see: a page that shows nothing for data its
backend already returns, and a page showing a field that nothing returns. Both are still stated as
what happens to a person — which field it was is the project document's business, and `V16` applies
here exactly as it always did.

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
│              ## Data                        the declared model, one table per entity: attribute |
│                                             type | nullable | default | relation | sensitivity |
│                                             what it means | source — plus which entities this
│                                             project owns and which it only reads
│              ## How a request moves through one trace per entrypoint, and where it can fail
│              ## What this cannot show       shallow clone, truncated tree, generated code
│
├── interfaces.md ─────────────────────────────────────────────────────────────────
│     id       prj.<project-slug>.interfaces
│     summary  what crosses this boundary, in and out, in one line
│     sources  paths inside this project's clone
│     body     ## Provided                    table: kind | signature | auth | source
│              ## Consumed                    table: kind | target | resolves to | confidence | source
│              ## Every field that crosses    one ### block per interface in the index above,
│                                             headed `### <kind> <signature>`: table direction |
│                                             field | type | required | constraint | what it
│                                             means | source
│              ## Shared types                `### type: <Name>` blocks, the same table without
│                                             direction — expanded once, referenced thereafter
│              ## Surfaces and what they show table: page or screen | how it is reached | flow it
│                                             belongs to | fields shown | interfaces behind it |
│                                             source
│              ## Dynamic or unresolved       calls whose target cannot be read statically
│              ## What is offered and what is used  amended in wave 4b: shown against returned,
│                                             available and not consumed, provided and not consumed
│              ## What this means for the graph  which edges in wiki.architecture came from here
│
└── product.md ────────────────────────────────────────────────────────────────────
      id       prj.<project-slug>.product
      summary  what a person can do here, and the limits on it, in one line
      sources  paths inside this project's clone
      body     ## What this is for            the job this does for a person, in one paragraph.
                                             Where the repository states its own positioning,
                                             quote it and cite the line
               ## Domain language             table: term | what it means to a user | named in
                                             code as | source
               ## Capabilities                table: capability | actor | job it serves |
                                             surface | maturity | interfaces | source
               ## Journeys                    per primary actor: entry, steps, outcome — and
                                             where it dead-ends
               ## Constraints                 table: kind | subject | value | unit | scope | source
               ## Direction the code implies  what is designed and not shipped, and what that
                                             says about where this is going. Intent, never
                                             behavior
```

`interfaces.md` is written **before** the other three, and not just for this project: it is written
in a wave of its own, for every project, before any other project document exists. The edges it
records are what the cross-repository join at the wave barrier resolves, and what
`wiki.architecture` is built from. It is then **amended** in the second wave — `## Consumed`'s
`resolves to`, `## What is offered and what is used`, and `## What this means for the graph`, all
filled in from what the join settled. It is the one
file written across two waves: one writer per wave, never two at once, and an unamended one leaves
`architecture.md` asserting an edge that the document a reader checks it against still calls
unresolved.

`product.md` is written **last**, because a capability that cannot be reached over any interface is a
different claim from one that can. Under two waves that reason gets stronger rather than weaker:
`dark` and `absent-by-design` are judgements about the whole organization, and a project documented
first under a single sequential pass could make neither.

`kind` on an interface is `http`, `grpc`, `event`, `queue`, `db` or `pkg`. `kind` on a constraint
is `timeout`, `retry`, `rate-limit`, `page-size`, `payload-size`, `quota`, `validation`,
`concurrency` or `sla`, and `unit` is not optional when the value is a number — one machine and
ten connections are both `concurrency`, and comparing them reports a conflict that does not exist.

`surface` on a capability is `ui`, `api`, `cli`, `batch` or `webhook`. `scope` on a constraint is
`inbound-sla` for a limit this project imposes on callers, `outbound-call` for one it is subject
to; the difference is what lets `gaps.md` spot a caller giving up before the callee promises to
answer.

### Every field that crosses, and where it stops

`## Provided` and `## Consumed` are the index: one row per interface, and nothing about what the
interface carries. What it carries is the point of this document for anyone downstream asking
whether a product change is feasible with what already exists. Knowing there is a charge surface
does not say whether a charge has a currency, an idempotency key, or no partial-refund field at all,
and that is the whole question. The information itself lives in the two sections below the index.

**`## Every field that crosses` is one `###` block per interface named in the index**, headed
`### <kind> <signature>` — `### http POST /v2/charges`, `### event order.created`. That heading is a
fixed anchor rather than prose, because wave 4b hands one project selected blocks of another's
document and extracting them between two `###` lines has to be mechanical. Each block holds one
table:

| Column | Holds |
|---|---|
| `direction` | `in` or `out`. Both in one table, so an interface is one block rather than two |
| `field` | the wire name, dotted for nesting — `customer.address.country` |
| `type` | the declared type, or the name of a `## Shared types` entry |
| `required` | `yes`, `no`, or `conditional` with the condition named |
| `constraint` | enum values, length, range, format, default — whatever the declaration states |
| `what it means` | what the field is for, to a person. Not a restatement of its name |
| `source` | the file and lines that declare it |

Every interface in the index gets a block, internal `pkg` interfaces included. Three rules are what
make "every" finite instead of unbounded:

- **Flatten to dotted paths, two levels deep.** Deeper than that, recursive, or reused across
  interfaces, and the type becomes a named entry in `## Shared types` referenced from the `type`
  column. A shared type is expanded once per project: expanding the same user object under thirty
  interfaces is how this document becomes the codebase with a table around it.
- **A field whose type belongs to an external package is named and cited, never expanded.** The
  dependency is a fact about this project. The package's internals are not.
- **Cite the declaration and reproduce it; derive only where nothing declares.** An OpenAPI
  document, a `.proto`, a GraphQL SDL, a JSON Schema, an ORM model, or a validator schema — zod,
  pydantic, class-validator — is the `source`, and this is the existing "never treat generated code
  as intent" rule seen from the other side: cite `openapi.yaml`, never `*_pb.go`. Where nothing
  declares the shape, derive it from the handler and the serializer and say so in `source`. A
  derived field table and a declared one must not look the same.

**`what it means` is the column this section fails at.** "`currency` — ISO-4217 code the charge
settles in; the ledger rejects one that disagrees with the account's" is a row. "`currency` — the
currency" is a restated identifier with a citation on it, and a table of those reads exactly like a
documented contract to everything downstream. It is the failure `## Domain language` already names,
one level down, and nothing mechanical catches either of them.

### Surfaces, and what a page does with what it is handed

**`## Surfaces and what they show` asks the same question of a user-facing project**: what crosses
to a person. One row per page or screen — the page, how it is reached, the flow it belongs to, the
fields it renders, the interfaces behind it, and the source. Field-level, every page. A project with
no user surface keeps the heading and states the absence and what was searched, like every other
section here.

It is a mechanical inventory and it stops there. `prj.<slug>.product`'s `## Journeys` owns the
narrative — per actor: entry, steps, outcome, and where it dead-ends — and cites these rows instead
of re-deriving them. `product.md` is written after this section exists, so it can. Two documents
describing the same pages in the same words is the duplication this split exists to prevent.

**`## What is offered and what is used` is filled in wave 4b**, and reads `pending join` until then,
exactly as `## Consumed`'s `resolves to` does. It is the only cross-project claim in the file, and
it holds three tables:

| Table | Holds | Why it earns its place |
|---|---|---|
| Shown against returned | per consumed interface and page: returned and shown, returned and not shown, **shown and not returned** | The middle row is a feasibility answer sitting in the codebase — the data already arrives and nobody rendered it. The last is a finding: the field is client-computed, fabricated, or coming from something nobody documented |
| Available and not consumed | interfaces other projects in scope provide that this one does not call | "Already possible, no backend work" is the most useful sentence a feasibility check can return, and nothing in this wiki could produce it before |
| Provided and not consumed | this project's own surfaces that nothing in scope calls | The same fact from the provider's side, and what `prd.<slug>.gaps`'s `## Surface nobody calls` reads instead of inferring |

All three come out of the barrier join, which already normalizes every `## Provided` against every
`## Consumed` to resolve edges and, before this, discarded the unmatched remainder on both sides.

### `product.md` is where the product vocabulary is minted

Every name in `products/` comes from this file, so a resource list here is a resource list
everywhere. Six rules, each one a way this has gone wrong:

**`## What this is for` is a paragraph about a person, not a summary of the stack.** Many
repositories state their own positioning in the first lines of their `README.md`, their landing
copy, or their onboarding text. Where one does, quote it and cite the line — an organization's own
sentence about what it sells beats anything derived from a call graph. Where none does, say that
plainly and raise a question; a positioning statement is not something to compose from the schema.

**A capability is named as a goal someone has.** "Invite a teammate into the workspace", not "Manage
workspace members". The second is a resource and a verb, and it is what the product altitude
inherits if this file writes it. UI copy, locale files and page titles are the best available source
for the real name — cite them per row when the name comes from there.

**`maturity` is one of five values, and the distinction is the point:**

| Value | Means |
|---|---|
| `shipped` | a real call to real state, reachable by the actor named |
| `partial` | real, but the journey does not complete — one step of it has no implementation |
| `stubbed` | the surface exists and serves fixtures or hardcoded data |
| `dark` | built but unreachable: no wired surface, no route, nothing an actor can hit |
| `absent-by-design` | the repository states outright it does not do this |

**`## Domain language` is the bridge, and a restated identifier is not a row.** "Environment — a
named deployment a customer's users are pointed at, so a team can trial a change on some of them
before all of them; `environments`" is a row. "Environment — an environment; `environments`" is
noise with a citation on it. If a term's meaning cannot be established from copy, docs, or how it
is used, say so — a domain term nobody can define is a genuine finding about the codebase.

**`## Direction the code implies` is the most product-relevant section in the file, and the easiest
to lose.** A stubbed page, a reserved namespace, a declared-but-unwired dependency, an operating
rule naming a table that does not exist yet — each is direct evidence of what somebody decided to
build, and the strongest such evidence a clone carries. Record it as direction *and* as a limit.
One real run found five fixture-only surfaces and a dead socket layer, recorded all of it correctly
under "what it is not", and so described an agent platform as an administration tool — every
sentence accurate, the whole thing wrong. Label the section as intent, never as behavior: nothing
here is a promise the product keeps today, and `## Capabilities` is where what works is recorded.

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
      "kind": "backend",
      "repo": {
        "source": "remote",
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
| `projects.<slug>.kind` | `backend`, `frontend`, `fullstack`, `library` or `infra`, read at discovery | Which of `interfaces.md`'s sections carries the weight here. A backend whose `## Surfaces and what they show` states an absence is correct; a frontend whose does is a section that was dropped, and this field is the only thing that tells the two apart |
| `repo.source` | `remote` or `local` — which path produced this snapshot | It routes the scripts: `clone-next.sh` and `clone-last.sh` skip a `local` project, because there is no remote behind it to clone or rebuild from. It is also what tells a reader whether `repo.sha` is a commit somebody else can obtain |
| `repo.local_path` | the folder a `local` snapshot was copied from | The only address a local snapshot has. Its sha is a content hash of a sealed copy and no remote holds it, so without this path there is nothing to go back to |
| `repo.excluded` | the patterns left out of a `local` copy | A copy takes the folder whole unless the user excludes something. What was left out is stated as a list and a count, because source the run never saw is an incompleteness like any other |
| `repo.default_branch` | the branch the tip was taken from | Discovered per repository, never assumed. A repository whose default is `master`, `develop` or `trunk` would otherwise be read at the wrong branch, or at one that does not exist |
| `repo.baseline_sha` | the commit the previous run described | What this run diffed against, `null` on a first run. It makes a published wiki self-describing about its own increment |
| `relationships` | one entry per cross-project edge, identified by `from` + `to` + `kind` + `detail` | the interdependency map. Authored during discovery, resolved once by the orchestrator at the wave-4a barrier from what the agents returned, rendered as `wiki.architecture`. Two agents returning the same edge produce one entry, and nothing checks that |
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
    ├── diff/<slug>.json    what moved between them, and which citations went stale
    ├── returns/<wave>/<unit>.json   what one agent produced, before a barrier merged it
    └── delegation-plan.md  the roster, the batches, and why the plan was revised
```

`last` is rebuilt from `<repo-root>/scripts/last-clones-hashes.sh` whenever it is missing, which is
what makes an incremental run possible on a machine that has never seen this wiki before.

**Only for `remote` projects.** A `local` snapshot was sealed out of a folder, so its recorded commit
exists nowhere but the copy that produced it: the baseline is the previous run's snapshot, rotated
into `last/` by `record-hashes.sh`, and it can be kept but never rebuilt. A local project whose
`last/` tree is gone is `baseline-unreachable` and gets a full pass. `repo.local_path` is what a
reader follows instead of a remote, and `repo.sha` is a content hash: the same folder always seals to
the same sha, so an unchanged `repo.sha` does mean the source did not move.

### The return files

Same convention and the same reason as the clones: a fixed path, disposable, gitignored, never
committed, and never a field in `map.json`. `<wave>` is `4a`, `4b` or `5`, and `<unit>` is the
project or product slug. The orchestrator hands each agent its exact path — an agent that derives
one and drifts produces a return the merge never sees, which is a finished document nobody indexes.

| Key | Holds | Merged how |
|---|---|---|
| `files` | this agent's `map.json` `files` entries, keyed from the wiki root, copied verbatim from the frontmatter it just wrote | key assignment; `V07` catches a copy that drifted |
| `relationships` | only new or refined edges | dedupe on the edge identity above; on disagreeing confidence the lower wins and both evidence ids are kept |
| `questions` | whole rows, `searched` and `why not derivable` included | not merged into `map.json` at all — step 6 writes `open-questions.md` from all of them at once |
| `unresolved` | calls that could not be read statically, with their candidates | feeds `architecture.md`'s `## Unresolved calls`; two candidates is a tie and a tie is asked |

The test for whether a fifth key belongs: can the orchestrator merge it with `jq`, without judgement?
If not, it is something the orchestrator needs to *know* rather than to record, and it goes in the
agent's final message instead.

**The agent writes its return last, after its documents.** Its presence is the definition of that
unit having finished, which is what makes a barrier a count rather than a judgement. An agent that
dies half-way leaves orphan documents and no return; the barrier reads that as a failure and the
retry overwrites them.

### Path and id agree, both directions

The middle column is what `map.json` and every citation use; the first is where the file actually
sits. Mixing the two up is the easiest mistake here, so both are shown.

| On disk | `files` key | Id |
|---|---|---|
| `wiki/README.md` | `README.md` | `wiki.readme` |
| `wiki/portfolio.md` | `portfolio.md` | `wiki.portfolio` |
| `wiki/architecture.md` | `architecture.md` | `wiki.architecture` |
| `wiki/open-questions.md` | `open-questions.md` | `wiki.open-questions` |
| `wiki/products/<s>/capability-map.md` | `products/<s>/capability-map.md` | `prd.<s>.capability-map` |
| `wiki/projects/<s>/interfaces.md` | `projects/<s>/interfaces.md` | `prj.<s>.interfaces` |

Grammar: `^(wiki|prd|prj)\.[a-z0-9][a-z0-9-]*(\.[a-z0-9-]+)?$`. Slugs are the directory names, so
a rename moves the directory, the id and the `map.json` key together — and
[scripts.md](scripts.md) explains what catches it when they move apart.
