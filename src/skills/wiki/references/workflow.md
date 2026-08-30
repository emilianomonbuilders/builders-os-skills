# Workflow

Eight steps. Work them in order; each one's output is the next one's input. Step 4 is two waves of
agents with a hard barrier between them, and the barrier — not the order the agents happen to run in
— is what makes the first wave's output the second wave's input.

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

Two directories are called `scripts/` and they are not the same one. **The skill's**
`scripts/<name>.sh` is installer-managed and never edited in a target repo. **The host
repository's** `<repo-root>/scripts/last-clones-hashes.sh` is generated output, committed, and is
the only file this skill writes outside `wiki/` besides one `.gitignore` line.

## Critical: the orchestrator is the only writer of shared state

**No sub-agent writes `map.json`, `open-questions.md`, or any file outside its own directory.** An
agent writes its documents and one return file; the orchestrator merges that return. This is the
single hardest rule in this skill, and everything else about the fan-out follows from it.

Two invariants. They are invariants rather than a schedule because a schedule cannot be checked and
these can:

1. **Every path has exactly one writer.** `wiki/projects/<slug>/*` belongs to that project's agent
   for that wave, `wiki/products/<slug>/*` to that product's agent, and `map.json`,
   `open-questions.md` and every root file to the orchestrator — alone, always. Two agents that
   read `map.json` and write it back lose each other's work, and the loss is silent: the file is
   valid JSON, it just has one agent's edits in it. That failure is not managed here, it is removed.
   With no contended path left there is nothing to lock, and so no lock to forget.
2. **Every set this run needs is recomputable from disk.** What was dispatched, what returned, what
   merged, what is still pending — none of it lives only in the orchestrator's context. After a
   compaction the whole run state comes back from `ls` and one `jq` over `summary.json`. An
   orchestrator that merges the batch it remembers rather than the directory it has is how a
   finished document ends up in no index.

And one rule about the barriers themselves:

**A barrier is a count, not a pause.** The roster is fixed before wave 4a starts, from the diff
statuses, so a barrier knows exactly how many returns it is waiting for. It releases when every
project on the roster has returned, or has been retried once and recorded as failed — never when
enough have come back for the run to look finished. Wave 4b resolving against 39 of 40 interface
documents is the old resolve-against-an-empty-wiki failure wearing a better disguise: it produces a
wiki in which one project has no consumers, and nothing on disk says that was a timing artifact.

The rule here used to be "exactly one sub-agent at a time", and what it bought was the absence of a
ledger, of digests, of content-addressed ids, and of a cross-repository join to debug. Disjoint
writes and a single merge point buy the same thing: the merge is a concatenation with one dedupe
rule, not a join, and the ledger is the returns directory, which is `ls`.

Return files live at `.buildersos/wikify/returns/<wave>/<unit>.json`, inside the tree preflight gate
5 already put in `.gitignore`. Nothing new needs ignoring, and nothing under `.buildersos/` is ever
committed.

---

## 1. Preflight

Nothing is cloned and nothing is written until all six of these hold.

**1. Know where you are, and where the output goes.** Print the working directory and its git
remote.

- The **host repository** is the one this wiki is written *into*. It is not one of the repositories
  being documented, and it is not `buildersos-helper-skills` — that repo is the skill's *source*.
  If the remote looks like the skill's own source repo, stop and say so.
- The **wiki root** is `<repo-root>/wiki/`. Create it if it does not exist, and write nothing above
  it: the host repository's own `README.md` is not this skill's to overwrite, and generated
  documentation sitting next to a repository's own files is indistinguishable from it. The single
  exception is the `.gitignore` line in step 5.
- If a repository being traversed contains this skill's own files, or a `wiki/map.json` from a
  previous run, exclude it. Without that, the second run starts documenting the documentation.

**2. Which source, and its tools.** There are two ways sources reach this run, and gates 2 to 4
differ between them. A **remote scope** is an organization on GitHub, GitLab or Azure DevOps. A
**local folder** is one directory the user points at, whose root-level folders are the projects. A
run can mix them, per project; most do not.

Check each and report the version found:

```sh
git --version    # 2.27+, for partial and shallow clone
jq --version     # 1.6+
tar --version    # local folders only; --exclude, which bsdtar and GNU tar both have
gh --version     # GitHub scopes
glab --version   # GitLab scopes
az --version     # Azure DevOps scopes, with the azure-devops extension
```

Only the provider CLIs for the scopes actually in play are required, and **a local-folder run needs
none of them**. When something is missing, print the exact install command and **ask before running
it** — installing software is a side effect the user owns, not a detail to absorb.

**3. Auth and scope, or the folder.** For a remote scope, being installed is not being authorized:

```sh
gh auth status                              # and: gh repo list ORG --limit 1
glab auth status                            # and: glab repo list --group GROUP --per-page 1
az account show                             # and: az repos list --org URL --project NAME
```

**Never continue on partial access.** A token that can see half an organization produces a wiki
that looks complete and is not, which is worse than producing nothing. If a scope errors, stop and
report which scope and which error.

For a local folder there is nothing to authorize and nothing to reach. Confirm the path exists, and
that it is neither the host repository nor inside it — a wiki built from the repository it is written
into documents its own output. `copy-local.sh` refuses both, but the run should not get that far.

**4. Ask for what is missing — once.** For a remote scope you need: the provider(s), the org / group
/ Azure project scope, and confirmation that this repository is the one to write the wiki into. For a
local folder you need: the path, and that same confirmation. If any of it is unknown, ask for all of
it in one prompt rather than interrogating the user step by step. Do not infer an organization from a
git remote, do not guess a scope from a repository name, and do not guess the folder — a plausible
path that is not the one they meant produces a complete wiki of the wrong sources.

**5. `.gitignore` before any clone or copy.** `.buildersos/` must be ignored:

```sh
grep -qx '.buildersos/' .gitignore || printf '.buildersos/\n' >> .gitignore
```

This is a safety gate, not tidiness. A clone or a copy puts another team's proprietary source inside
this repository, and a commit vendors it into the history permanently, where removing it is a rewrite.
If the line cannot be added, stop.

**6. Is this a refresh?** If `wiki/map.json` exists, read it first and report, before writing anything:
which projects are already documented, which repositories in scope are new, and which documented
projects no longer exist in scope. A refresh regenerates what it is asked to; it does not silently
drop a project whose repository was archived.

---

## 2. Discovery

The goal is a complete `map.json` skeleton — every project, its clone, its commit, and the edges
between projects — before a single document is written.

**1. Enumerate.** Every non-archived repository in scope:

```sh
gh repo list ORG --no-archived --limit 1000 --json name,url,primaryLanguage,defaultBranchRef
glab repo list --group GROUP --per-page 100
az repos list --org https://dev.azure.com/ORG --project NAME
```

From a local folder, the same step is one script, and it is the only thing that decides what a
project is:

```sh
scripts/copy-local.sh --from DIR --list --json
```

**Only the folders at the root of `DIR` are projects.** Everything below one of them is that
project's content, however deep and whatever it resembles — a `services/` directory holding six
subdirectories is one project with six subdirectories in it, not six projects, and a monorepo is one
project. Do not second-guess this by looking inside for something that "is really" a repository:
the rule is the rule, and the script enumerates one level for exactly that reason.

Present the census either way: project count, languages, how many were archived or refused and why,
and anything that errored. **A scope that failed contributes zero repositories, not fewer
repositories.** Say which scope failed rather than reporting the count that did come back. From a
folder, the refusals are part of the census — a directory holding a `wiki/map.json`, or this skill's
own source, is reported as refused, never silently absent.

**2. Write the map skeleton.** One entry per project under `projects`. For a remote scope it carries
`repo.provider` and `repo.url`; for a local folder, `repo.local_path`, the path `--list` reported.
Nothing else yet: the shas, the default branches and `repo.source` are written by scripts, from the
snapshots, because a commit hash a language model types is well-formed and wrong.

**3. Take both snapshots.** From remotes:

```sh
scripts/clone-next.sh    # the tip of each default branch  -> clones/next/<slug>
scripts/clone-last.sh    # the commit the wiki describes    -> clones/last/<slug>
```

From a local folder, one command, and **`clone-last.sh` is not run — not here, not ever, in a
local run**:

```sh
scripts/copy-local.sh --from DIR    # copy each project, seal it  -> clones/next/<slug>
```

There is nothing for `clone-last.sh` to do: no remote holds a local snapshot's commit, so a baseline
is not something that can be rebuilt, only kept. `clones/last/` is whatever the previous run's
`record-hashes.sh` rotated into place. If it is gone — a fresh machine, a cleared `.buildersos/` —
those projects are `baseline-unreachable` and get a full pass, which is correct and is not cheap.
Say so in the shape report at step 4 rather than letting a full re-run look like an incremental one.

`next` is what this run analyzes. `last` is the state the documents on disk already describe, and it
exists so this run can tell what moved. `clone-next.sh` **discovers** each repository's default
branch with `git ls-remote --symref` rather than assuming `main` — a repository whose default is
`master`, `develop` or `trunk` would otherwise be cloned at a branch that does not exist, or at one
that does and is stale — and writes it back as `repo.default_branch`.

`clone-last.sh` reads `<repo-root>/scripts/last-clones-hashes.sh`, the committed record of the last
run. It is idempotent: on the machine that ran yesterday it does nothing, and on a fresh machine, or
after someone cleared `.buildersos/`, it rebuilds the entire baseline from that record. On a first
run there is no record, it says so, and every project gets a full pass.

Both clone at `--depth 1`, which is enough because the comparison below reads trees, not history.

`copy-local.sh` copies each folder whole and seals it with `git init && git add -A && git commit`, so
a source that was never a repository still presents as one to everything downstream. The seal is
deterministic — the same folder produces the same sha — and that sha is a content hash no remote
holds. Nothing is pruned from a copy by default; `--exclude PAT` is available and whatever it drops
is counted and recorded in `repo.excluded`, to be stated rather than absorbed.

**4. Diff them, and report the run's shape.**

```sh
scripts/diff-snapshots.sh
```

Then read `.buildersos/wikify/diff/summary.json` and report, before writing anything: how many
projects are new, changed, unchanged, and how many lost their baseline. On a refresh this is the most
informative thing the run produces — and it is the last moment where a surprise is cheap.

Each project gets `.buildersos/wikify/diff/<slug>.json`: the changed paths, whether a manifest moved,
and `stale_sources` — the citations in that project's existing documents that point into files that
changed. Step 4 works from that file.

A clone that fails is recorded and reported, and that project is counted in
`coverage.repos_skipped` with the reason. It is never quietly absent.

**5. Map intra-architecture, per repository.** Cheap and wide, not deep: the tree listing,
entrypoints, and the manifests. Enough to know what the repository *is* and where a project agent
should start.

- **Read a manifest whole or not at all.** `package.json`, `go.mod`, `pom.xml`, `Cargo.toml`,
  `pyproject.toml`. A dependency list built from half a file looks exactly like a complete one and
  nothing downstream can tell the difference.
- **Never treat generated code as intent.** `*_pb.go`, `*.generated.*`, anything under `vendor/`,
  `node_modules/`, `dist/`, `build/`, or with `Code generated ... DO NOT EDIT` on line one. Cite
  the generator's configuration — `buf.yaml`, `openapi.yaml`, a `//go:generate` line — instead.
- If the provider truncated a tree listing, record it. Every count derived from it is a lower
  bound and the documents that use it must say so.
- **Record what kind of project it is** into `map.json` `projects.<slug>.kind`: `backend`,
  `frontend`, `fullstack`, `library` or `infra`. It costs one judgement from evidence already in
  hand — the manifests and the entrypoints — and it is what tells wave 4a which half of
  `interfaces.md` it is mainly there to fill, and the step-8 reviewer which stated absences are
  legitimate. A backend with no page inventory is correct; a frontend with none is a dropped
  section, and nothing else distinguishes them.

**6. Read the product signal, per repository.** The same cheap-and-wide pass, looking for a
different thing: what this repository is *for*, and in whose words. This is the only step where
that evidence is collected, and a run that skips it produces a wiki that describes an organization
as a set of components — accurate, and useless to anyone deciding what the company sells.

What carries the signal, roughly in descending order of value:

| Where | What it gives |
|---|---|
| `README.md`'s opening lines, landing copy, `docs/` | the organization's own sentence about what it sells and to whom |
| i18n and locale files, UI copy, page titles, empty states | the real name of every capability, as a user reads it |
| page and route names as a person sees them in the address bar | the shape of the product's navigation, which is its mental model |
| migrations and the data model | the domain's nouns, and which of them the business actually distinguishes |
| `AGENTS.md` / `CLAUDE.md` / contributing rules | decisions made, including about things not built yet |
| stubs, fixture stores, hardcoded sample data | which surfaces are dressed and not wired |
| declared-but-unwired dependencies, reserved namespaces, feature flags | what someone was preparing for |

Two rules, both drawn from failures in real runs:

- **A marketing or institutional repository is the best statement of positioning in the
  organization, and is read for that.** Its landing copy is a sentence somebody agreed to say to
  customers in public. One run documented such a repository as a static site with five UI
  capabilities and never read line three of its `README.md`, which said in plain words what the
  whole product was — and the wiki went on to describe that product as an administration tool.
- **A stub is evidence of intent, not only an absence.** A dressed surface serving fixtures, a
  reserved key namespace, an operating rule referring to a table nobody has created — these are the
  clearest record a clone holds of what the team decided to build. Record each one twice: as a limit
  on what works today, and as direction in `prj.<slug>.product`'s `## Direction the code implies`.
  Recording it only as a limit is how a run turns a product's roadmap into a list of things that do
  not work.

Nothing here is asserted more strongly than its source supports. Landing copy is a claim its
authors made, cited as such — not proof the product does it.

**7. Map interdependencies, across repositories.** What each repository exposes, and what it calls.
This is the part no per-repository tool can do, and it is the reason this wiki describes an
organization rather than a pile of repositories.

Normalize both sides before comparing, or nothing matches:

| Step | Effect |
|---|---|
| lowercase, strip scheme and host | `https://Pay.example.com/Charges` → `/charges` |
| strip `${ENV}`, `$ENV`, `{{tpl}}` | `${BASE}/v2/orders` → `/v2/orders` |
| collapse path parameters | `{id}`, `:id`, `<id>`, `%s`, bare numerics → `{p}` |
| collapse slashes, drop trailing slash | `/v2//orders/` → `/v2/orders` |
| for events and queues, de-camel and drop version and noise tokens | `OrderCreatedEvent`, `order_created`, `ORDER-CREATED-V2` → `order.created` |

Four rules keep this honest. Each one is a failure that has already happened:

- **A gateway prefix is not a mismatch.** `/api/v2/users/{p}` calling `/v2/users/{p}` is one edge.
  Match on the longest common suffix, and mark it `low` confidence when a prefix had to be dropped.
- **Fewer than two path segments never matches.** `/health` and `/metrics` otherwise connect every
  service in the organization to every other one.
- **A tie is not resolved by picking the first candidate.** Two plausible providers means the
  answer is unknown: list both, and **ask**. The common case is a real service and the starter kit
  it was seeded from, which expose byte-identical routes — that tie is a human's to break, and the
  answer belongs in `map.json` so the next run does not re-ask it.
- **A dynamic target is a finding, not a gap.** `axios.get(buildUrl(resource, id))` cannot be
  resolved statically. Record it as unresolved and raise an open question. Never guess what it
  points at, and never drop it — a call the tooling cannot read is real information about the code.

A project calling itself is a true fact and a useless edge: note it in that project's
`interfaces.md` and keep it out of `relationships`.

**8. Fill in the edges.** `map.json` now has every project, its default branch, and every edge you
could establish. The orchestrator fills in `files` at each barrier from the agents' return files,
and nothing else writes `map.json` after discovery ends. A `files` entry merged for a document that
was never written is what `V02` catches.

---

## 3. Taxonomy

Group projects into products. Follow this ladder in order and record which rung you used:

1. **Provider-native grouping** — GitLab subgroups, Azure DevOps projects, GitHub topics. A human
   already made this decision, which makes it the best evidence available.
2. **Naming convention** — if repository names share a stable shape, propose the grouping it
   implies and show the user the pattern you inferred it from.
3. **Ask.** A product is a commercial decision, not a property of a call graph. Inferring a product
   boundary from code produces exactly the confident, unfalsifiable claim this skill exists to
   avoid.

Anything still unresolved goes in `map.json` `unassigned` and is reported. It is never filed
somewhere plausible.

### Then name what each product offers

Before a single project agent runs, write one sentence per product — who it is for, and what it does
for them — and **confirm each with the user.** Not a description of the repositories in it: the offer.

Use the positioning statements discovery step 6 found. Where a product's own repositories say what it
is, that sentence is the candidate, quoted. Where they do not, say so and ask rather than composing
one from the data model.

Three reasons this happens here rather than at step 5, where the product documents are written:

1. **It is the same kind of decision as the grouping.** A product boundary is commercial and so is
   the sentence describing it. The user is already in the conversation at this step; at step 5, forty
   agents later, they are not.
2. **It costs one exchange and it sets the vocabulary for the whole run.** Every project agent
   naming a capability, and every product agent writing an overview, is trying to describe part of
   something. Told what that something is, they describe a part of it; left to infer it, each infers
   separately and the wiki has no centre.
3. **It is the one claim in the wiki no amount of source-reading can settle.** Code shows what was
   built. It does not show what it was for, and a run that derives the offer from the schema
   produces the confident unfalsifiable claim the ladder above exists to avoid.

Record each confirmed sentence and carry it into every project agent's prompt at step 4. A product
the user cannot describe in a sentence either is not a product or is not understood yet, and both
are worth learning before forty agents document it.

---

## 4. Projects — two waves and a barrier

One agent per project per wave, ten at a time. Wave 4a writes every project's `interfaces.md` and
nothing else. The barrier then resolves the cross-repository calls once, for everybody. Wave 4b
writes the remaining three documents against a complete picture.

**Do not order the projects.** The earlier version of this step ran them one at a time and told you
to put providers before their consumers. That ordering can never satisfy two services that call each
other, and it made the quality of a project's cross-repository resolution a function of where it
happened to sit in a list: the first project resolved against nothing, the last against everything.
The barrier makes it uniform. Parallelism is what pays for the barrier; the barrier is what makes the
resolution correct.

### The roster, composed once

Read `.buildersos/wikify/diff/summary.json` and compose the roster before either wave starts. Both
waves run the same project set.

- **Skip any project whose status is `unchanged`.** An empty diff has nothing to edit, and re-reading
  a repository to confirm it is identical is the whole cost this design removes. Its `interfaces.md`
  is already on disk from the previous run and is part of the complete set wave 4b resolves against
  — say so in the plan, or a 4b agent reads a document no agent wrote this run and treats it as
  missing.
- **Resolve `clone-failed` into `coverage.repos_skipped` now**, not part-way through a wave.
- Everything else — `first-run`, `changed`, `baseline-unreachable` — is on the roster.

### The delegation plan

Write the roster, the batches and the waves down at `.buildersos/wikify/delegation-plan.md` before
dispatching anything. It is the orchestrator's own file, it is gitignored, and it is thrown away with
the clones. It holds the roster per wave, which projects sit in which batch, and a revision log. It
is rewritten rather than appended to, and every revision records three things: what triggered it,
which projects it affects, and what changed.

**A mutual dependency is a non-event here, and that is the point.** Project A calling B while B calls
A has nothing to order, because wave 4a takes no input from any other repository — every agent
reads one clone and writes one document. By the time either end is documented in 4b, both interfaces
exist. Do not reintroduce an ordering to "handle" the cycle. Ordering is the thing that cannot handle
it.

Other discoveries do invalidate a plan, and the response to every one of them is the same: **stop
dispatching, revise the plan, recompute the pending set from disk, dispatch again.** Never re-plan
from memory, and never let a revision widen the scope without saying that it did.

| What you discover | How the plan changes |
|---|---|
| A repository's interfaces show it is several independently deployed services | The roster was wrong. Add the new units and run 4a for them before the barrier releases |
| Two repositories expose byte-identical surfaces — a service and the starter kit it was seeded from | The tie is a human's to break. Hold both out of 4b, ask, then dispatch them in a corrective batch |
| A shared library, vendored client or starter kit that many repositories describe | Document it in an earlier 4b batch and hand its document to every dependent in the later ones. Batches inside a wave may be ordered; the wave is still parallel |
| A 4a agent failed twice | Record the project as not documented. Every dependent's 4b prompt then says its target is not documented — never that the target does not exist |
| A 4b agent returns an edge the barrier's join missed, after its neighbours were dispatched | A corrective batch for the affected projects, after the wave and before the step-5 barrier |
| A provider truncated a tree, or a clone came back partial | Everything derived from it is a lower bound. Re-plan those units to a smaller stated scope, and have their documents say so |
| A project has more interfaces than one agent covers in one pass | **Not** a second writer on one document — that is the rule the waves exist to protect. Give the unit a batch of its own, cut the batch size, and have it write `## Every field that crosses` one interface at a time. A unit that still cannot finish is a failed unit and is recorded as one |

None of these is exotic, and the list is not closed. Each one is a run where the plan written at the
start stopped describing the work half-way through, and the failure is always the same shape:
dispatching the rest of a plan that is no longer true.

### What a batch is

**A batch is exactly the set of agents dispatched in one message, and the batch barrier is the return
of that message's tool calls.** That is what keeps the in-flight set out of memory. While a batch is
in flight it *is* the last message, which cannot be compacted away; once it is not in flight, the
returns directory holds the answer.

- **Ten agents at a time, at most.** Fewer when a provider is rate-limiting, when the clones are
  large, when the machine is loaded, or — in wave 4a — when the projects in the batch carry a lot of
  interfaces. 4a stopped being the cheap wave when it took on the field tables.
- Never mix waves in one batch, and never mix a project agent with a product agent.
- Dispatch the next batch only after the current one has returned and been merged.

Every prompt names the unit, its clone, its diff, its `map.json` entry, the product offer sentence,
[expected-output.md](expected-output.md), **the exact files it may write**, and **the exact return
path**. The prohibition on writing shared state goes in every prompt, not only here: an agent handed
`expected-output.md` reads a `map.json` schema and will otherwise conclude it is expected to maintain
it.

### Wave 4a — interfaces

Hand each agent six things:

1. the tree to analyze, `.buildersos/wikify/clones/next/<slug>/`
2. the previous tree, `.buildersos/wikify/clones/last/<slug>/` — only when the diff says `changed`
3. its diff, `.buildersos/wikify/diff/<slug>.json`, with `stale_sources` filtered to the entries
   naming `interfaces.md`
4. its `map.json` entry — slug, id, product, kind — and the edges discovery already authored for it
5. [expected-output.md](expected-output.md)
6. **the one-sentence offer of the product this project belongs to**, confirmed at step 3

**Do not hand wave 4a the wiki root.** There is nothing in it from this run, and an agent told to read
it will read the previous run's documents and believe they are current.

Tell it: write `interfaces.md`, and nothing else. Fill `## Consumed`'s `resolves to` from the edges in
its `map.json` entry where one exists, and `pending join` where none does — and the whole of
`## What is offered and what is used` reads `pending join` in this wave, because it is a
cross-project claim and this wave has no cross-project input. Do not open `map.json`, do not open
`open-questions.md`, do not write into any other project's directory. Write the return file last.

**Most of this wave's work is now the field tables, and the prompt has to say where they stop.**
`## Every field that crosses` covers every interface in the index, internal `pkg` included, so the
three termination rules from [expected-output.md](expected-output.md) go in the prompt rather than
being left to the agent's judgement: flatten nested objects to dotted paths two levels deep, promote
anything deeper or reused to a named entry in `## Shared types` and expand it once, and name an
external package's type without expanding it. An agent told "exhaustively" and not told where to
stop will follow a type graph straight out of the repository.

Give it the precedence order for the shape, too, because guessing it per interface is where a run
loses a day: an OpenAPI document, a `.proto`, a GraphQL SDL, a JSON Schema, an ORM model, or a
validator schema — zod, pydantic, class-validator — is the source and the table reproduces it;
where nothing declares the shape, it is derived from the handler and the serializer and `source`
says so. This is the existing generated-code rule from the other side: cite `openapi.yaml`, never
`*_pb.go`.

For a project whose `kind` is `frontend` or `fullstack`, `## Surfaces and what they show` is the
other half of the wave and is field-level for every page: the page, how it is reached, the flow it
belongs to, the fields it renders, and the interfaces behind it. It is an inventory, not a
narrative — the journeys are `product.md`'s in wave 4b, and they will cite these rows.

### The barrier, and the join

The barrier releases when every project on the roster has an `interfaces.md` on disk or has been
recorded as failed. Then run the cross-repository join **once**, over the interface documents.

Take the `## Provided` and `## Consumed` tables of every `interfaces.md` and apply the same
normalization table and the same four rules as discovery step 7: a gateway prefix matches on the
longest common suffix and drops to `low`, fewer than two path segments never matches, a tie is asked
rather than picked, and a dynamic target is a finding rather than a gap. Discovery ran that join
against raw greps of forty clones; this one runs it against forty derived and cited surfaces, which
is strictly better evidence for the same question. Merge the result into `relationships`.

**Keep the remainder.** The join matches provided surfaces against consumed ones and, before this,
threw away everything that matched nothing. That remainder is two facts nothing else in the run can
produce: per project, the interfaces other projects provide that it does not call, and its own
surfaces that nothing in scope calls. Both go to wave 4b as `## What is offered and what is used`'s
second and third tables, and the second one is where a downstream feasibility check gets "already
possible, no backend work" — which is the reason this whole level of detail is being recorded. A
surface with no consumer is reported as exactly that and never as dead: an external consumer, a
private repository, or a repository outside the scope of the run all look identical from here.

Running the join here rather than inside each 4b agent is what keeps wave 4b cheap: one normalization
instead of forty agents' interpretations of one table, one place for a tie to land instead of forty
half-ties, and no agent has to read forty interface documents to resolve three calls.

### Wave 4b — the other three documents

Fresh agents, not the 4a ones resumed. Holding forty agents open across a barrier is the definition of
losing track of what is in flight, a 4a agent that failed cannot be resumed at all, and statelessness
is what makes a batch retryable. The re-read costs less than it looks: 4a read routers, clients,
handlers and interface definitions, and 4b reads mostly the other half — manifests whole,
positioning copy, locale files, migrations, stubs and entrypoints. The clone is pinned at the same
commit for both waves, so the two passes cannot legitimately disagree; if they do, one of them is
wrong, and that is a review finding rather than a race.

Hand each agent the six things above — without the `interfaces.md` filter on the diff — plus:

7. its own `interfaces.md`, which is a cited index into its own clone
8. its resolved edges out of the merged `map.json`, and from the `interfaces.md` of the projects on
   the other end of them: the index sections whole — `## Provided`, `## Consumed`,
   `## Dynamic or unresolved` — plus only the `### <kind> <signature>` blocks this project actually
   consumes and the `### type:` blocks those reference. **Not the whole document.** That is what the
   fixed `###` anchors are for: extracting a named block between two `###` lines is an `awk`
   invocation, and handing over a counterpart's every field table instead is how a 4b agent's
   context goes to reading contracts it will never cite
9. one line per project for everything else, straight from `map.json` `.files[].summary`: already
   written, already short. An agent that needs a surface it cannot find there may `grep -l` across
   `wiki/projects/*/interfaces.md`. It may not read them all
10. for any project whose 4a agent failed, that its target is **not documented** — never that the
    target does not exist
11. the join's remainder for this project: the interfaces available in scope that it does not
    consume, and its own surfaces that nothing consumes

Tell it to write `overview.md`, then `architecture.md`, then `product.md` last, and to amend its own
`interfaces.md` — `## Consumed`'s `resolves to`, `## What is offered and what is used`, and
`## What this means for the graph` — from the joined edges and the remainder handed to it in items 8
and 11. The first of that section's three tables is the one it has to derive rather than transcribe:
for each consumed interface and each page, which returned fields are shown, which are returned and
not shown, and which are shown and not returned. The middle case is a feasibility answer already
sitting in the code; the last is a finding, and it goes to `open-questions.md` through the return
file unless the clone says outright where the value comes from. **That amendment is not
optional.** Leave it out and `architecture.md` asserts an edge
that the document a reader checks it against still calls unresolved, and the document is the one they
believe. `interfaces.md` is the only file written in two waves: one writer per wave, never two at
once. Same prohibitions — not `map.json`, not `open-questions.md`, not another project's directory.
Return file last.

`product.md` stays last, and the reason is stronger than it was. A capability that cannot be reached
over any interface is a different claim from one that can, and `dark` and `absent-by-design` are
org-wide judgements. A project documented first under the old sequence could make neither.

`product.md` is the one that decides whether this run produces product documentation, so say these
four things in the prompt rather than trusting the contract to carry them:

- **Name every capability as a goal somebody has**, in the words the product's own copy uses —
  "Invite a teammate into the workspace", not "Manage workspace members". A table of resources and
  verbs at this level becomes a table of resources and verbs in `products/`, and no later step can
  recover the real names.
- **Mark every capability's maturity** — `shipped`, `partial`, `stubbed`, `dark`,
  `absent-by-design`. This is the distinction a reader most needs and the one a route inventory
  cannot express.
- **Fill `## Direction the code implies` from the stubs, not the absences.** A dressed surface with
  no backing, a reserved namespace, a rule about a table nobody created — each says what the team
  decided to build. Record it as intent, and never as something that works.
- **Where the repository states its own positioning, quote it and cite the line.** Its own sentence
  about what it is for outranks anything derived from its structure.

### On a refresh, edit surgically

A first run writes the four documents. A refresh **edits them**, and the diff says where. Seven rules,
each covering a different way this goes wrong:

- **An unchanged file's citations still hold.** Same content at the new commit means the same line
  numbers. Leave those sections alone: prose rewritten for no reason destroys the wiki's own git
  diff as a signal, which is the only cheap way a reviewer sees what actually moved.
- **A changed file invalidates every citation into it**, whether or not the line still exists. Work
  through `stale_sources` and re-derive each one from the `next/` tree. A line number that still
  parses is not a verified citation — it is a coincidence with the right shape.
- **A deleted file leaves every claim resting on it unsupported.** Remove the claim, or re-evidence
  it from something that exists. Never leave a citation pointing at a path that is gone.
- **New files are where new facts live** — new interfaces, capabilities, constraints. They are the
  one part of a refresh that needs reading with fresh eyes.
- **A manifest in `manifests_changed` means dependencies moved.** Re-read it whole, as always: a
  dependency list built from half a file looks exactly like a complete one.
- **Say what moved.** If a document's meaning changed, its `summary` probably has to change with it.
  A summary that describes last month's code is worse than no summary, because `README.md` and
  `map.json` repeat it.
- **A moved contract invalidates every field table derived from it.** An OpenAPI document, a
  `.proto`, a schema, a migration or a validator in `stale_sources` means every row in
  `## Every field that crosses` and `## Shared types` that cites it is re-derived, not re-checked.
  This is the largest single block of citations in the wiki now, and a field table that quietly
  describes last month's contract is worse than an absent one, because everything downstream reads
  it as current.
- **Split `stale_sources` by wave.** Entries naming this project's `interfaces.md` belong to wave 4a;
  everything else belongs to 4b. The one exception is `## What is offered and what is used`, which
  lives in `interfaces.md` and is 4b's — it is a cross-project claim, and 4a has no input to it. Hand an agent the whole list and it edits documents its wave does
  not own, the other wave's agent edits them again, and the result is churn presented as work —
  which the step-8 reviewer is already looking for.

**The orchestrator does not read repository source code.** Its job is to compose the waves, hold the
barriers, and be the only writer of `map.json` and `open-questions.md`. Reading files here is how a
run exhausts its context around the fortieth repository — and a summary written by something that
has not read the code is the second-hand confident description this whole design is built to avoid.

That argument gets stronger under fan-out, not weaker, because ten returns now land at once. So:
**the return file is merged and never read; the final message is read and never merged.** Anything
that folds into `map.json` goes in the file, and the orchestrator merges it with `jq` and reads the
printed counts. Anything the orchestrator needs to *know* — a truncated tree, a tie that needs a
person, a manifest that could not be read whole — goes in the agent's final message, in a few
lines. Forty returns read into context exhausts the run at a barrier instead of at the fortieth
repository.

### The return file

One file per agent per wave, at a path the orchestrator **hands it** rather than one the agent
derives: a derivation that drifts produces a return the merge never sees, which is a finished
document nobody indexes. A retry overwrites the same path. There is never a `-2`.

```
.buildersos/wikify/returns/4a/<project-slug>.json
.buildersos/wikify/returns/4b/<project-slug>.json
.buildersos/wikify/returns/5/<product-slug>.json
```

Four keys. `files` carries the `map.json` entries for the documents this agent wrote, keyed exactly
as `map.json` keys them — `projects/<slug>/interfaces.md`, never `wiki/projects/...` — and copied
verbatim from the frontmatter the agent just wrote, which is what makes `V07` at the next barrier a
real check on it rather than a formality. `relationships` carries only new or refined edges.
`questions` carries whole rows, `searched` and `why not derivable` included. `unresolved` carries the
calls that could not be read statically, with their candidates. The test for whether a fifth key
belongs: can the orchestrator merge it with `jq`, without judgement? If not, it goes in the final
message.

**The agent writes it last, after its documents.** That makes it the commit record of that unit: an
agent that dies half-way leaves orphan documents and no return, the barrier reads that as a failure,
and the retry overwrites the orphans. It is crash atomicity with no lock and no marker file, and it
works only because of the ordering — so it belongs in the agent's prompt, not only here.

### The merge

At each batch barrier fold **the whole wave's returns directory** into `map.json` — not the batch
you remember dispatching. The fold is idempotent: `files` is key assignment and `relationships` is
dedupe, so re-merging a return that was already merged changes nothing. An orchestrator unsure
whether it merged simply merges again, which is why returns are never deleted.

First the guard. Two returns claiming the same file key means two agents wrote one document, and it
must print `[]`:

```sh
jq -s '[.[].files // {} | keys[]] | group_by(.) | map(select(length > 1) | .[0])' \
   .buildersos/wikify/returns/4a/*.json
```

Then the fold. `map.json` is the first input, and the write goes to a temp file and is moved into
place — `jq '...' wiki/map.json > wiki/map.json` truncates the file before `jq` reads it and takes
the whole index with it:

```sh
jq -s '
  .[0] as $map | .[1:] as $rets
  | $map
  | .files = reduce $rets[] as $r (.files // {}; . + ($r.files // {}))
  | .relationships = (
      ((.relationships // []) + [ $rets[] | (.relationships // [])[] ])
      | group_by([.from, .to, .kind, .detail])
      | map(.[0] + {
          confidence: (if any(.[]; .confidence == "low") then "low" else "high" end),
          evidence:   ([ .[].evidence // empty | split(", ")[] ] | unique | join(", "))
        })
    )
' wiki/map.json .buildersos/wikify/returns/4a/*.json > wiki/map.json.tmp \
  && mv wiki/map.json.tmp wiki/map.json
```

Three decisions that expression encodes. Each is a rule, not a preference:

- **An edge's identity is `from` + `to` + `kind` + `detail`.** Append instead of dedupe and one
  integration appears twice in `architecture.md`'s edge table and as a doubled arrow in the mermaid
  graph, where it reads as two independent facts corroborating each other.
- **When the two sides disagree on confidence, the lower wins and both evidence ids are kept.** A
  caller that read a literal path says `high`; a callee reached through a templated base says `low`.
  Taking whichever merged last makes the map depend on batch order, and two runs over identical code
  then disagree. It resolves to `low` because a wrong edge asserted confidently is worse than an edge
  reported as unresolved. Both ids stay, because an edge only one side saw is a finding.
- **Two sides disagreeing about the target is a tie, not a merge.** Ask, and put the answer in
  `map.json` so the next run does not re-ask it.

`evidence` is split back into its ids before it is uniqued, and that is not a stylistic detail. An
already-merged edge carries `"prj.a.interfaces, prj.b.interfaces"` as one string; unique it whole and
the second fold produces every id twice, the third produces four. The fold has to survive being run
again, because "merge again if unsure" is the whole reason returns are never deleted.

Questions are not merged here at all. They stay in the returns until step 6 writes
`open-questions.md` in one pass. `Q-<project-slug>-<nnnn>` is namespaced by slug, so parallel agents
structurally cannot collide on a question id and a merge never has to renumber. Do not "fix" that
into a global counter.

### After every batch

Print five lines. Every one is derived from disk; none is derived from memory.

```
batch 3 of 5, wave 4a
  roster 18   returned 15   missing 0
  file-key overlap:      []
  merged:                +5 files  +7 relationships
  validate.sh, filtered: []
```

The pending set is the roster minus what is on disk:

```sh
jq -r '.projects[] | select(.status != "unchanged" and .status != "clone-failed") | .project' \
   .buildersos/wikify/diff/summary.json | sort > "$TMPDIR/roster"
ls .buildersos/wikify/returns/4a 2>/dev/null | sed 's/\.json$//' | sort \
  | comm -23 "$TMPDIR/roster" -
```

**A missing return is a failed agent, whatever its final message said.** The file is the evidence; the
claim is not.

`validate.sh` is read-only, so it runs at every barrier — read filtered, exactly as the step-5
barrier already teaches. During wave 4a every project is missing three of its four documents and
`V08` will say so, which is the design and not a finding:

```sh
scripts/validate.sh --json | jq '[.[] | select(.subject | endswith("interfaces.md")) | select(.check != "V19")]'   # wave 4a
scripts/validate.sh --json | jq '[.[] | select(.subject | startswith("projects/"))]'     # wave 4b
```

Both must be `[]`. **Do not answer a wave-4a `V08` by writing the three missing documents.** Three
empty files per project with the right headings pass `V02`, `V03`, `V07` and `V17`, and the run then
ships forty projects' worth of documents nobody wrote.

`V03` — a document on disk with no entry in `map.json` — is the check this fan-out most needed
and the skill already had. It is exactly what a lost return looks like.

### When an agent fails

**A batch never retries inside itself.** A missing return does not hold the barrier open; it goes into
the wave's retry pool.

The pool is dispatched as its own batch after the wave's last regular batch and before the wave
barrier, and it is retried once. Still missing after that and the project goes into
`coverage.repos_skipped` with the reason, is dropped from wave 4b, and is recorded as **not
documented**. Every other project's calls into it are then described as reaching a target that is not
documented, never a target that does not exist. Without that rule one failed agent turns every real
integration into that repository into a fabricated dangling-call finding, in the section readers
trust most.

---

## 5. Products — one wave

**Nothing here starts until every project is finished.** A capability map assembled from half the
projects is not partially right; it is wrong in the way that reads as complete, and no later step
can detect it.

"Finished" is four things, all checkable:

1. every project in `map.json` `projects` has four entries in `map.json` `files`
2. every project agent has returned — none abandoned mid-way
3. every project that failed sits in `coverage.repos_skipped` with a reason, rather than pending
4. `scripts/validate.sh` reports **no finding naming a `projects/` path**

Run the validator now and read it that way. It *will* report the product and root documents as
missing, because they do not exist yet — that is expected and is not the signal. The signal is
whether anything under `projects/` shows up:

```sh
scripts/validate.sh --json | jq '[.[] | select(.subject | startswith("projects/"))]'
```

Empty array, and the project stage is done. Anything else, and it is not: fix that first, because a
product document built on a missing project document cites something no reader can follow.

One agent per product, all of them at once, ten at a time. Product agents have no ordering
constraint of any kind — they read the project documents and never each other — and they were
sequential before only because everything was. Their inputs are the project documents, `map.json`,
and the one-sentence offer confirmed at step 3 — **not the clones**. That restriction is the point:
with no access to source, a product agent cannot introduce a fact, only frame the ones the project
level already established.

It writes `overview.md`, `capability-map.md` and `gaps.md`, citing project document ids in
`sources`. A `low`-confidence relationship may not support a claim. It returns its `files` entries
and its questions in `.buildersos/wikify/returns/5/<product-slug>.json`, written last, exactly as a
project agent does; the alternative is a product agent writing `map.json` directly, which puts the
one defect this design removes in the last place anyone would look for it.

Give it the altitude rules too, because this is where they are either applied or lost:

- **The overview leads with the offer** — who it is for, the problem it removes, what changes for
  them — built from the confirmed sentence and the positioning the project documents recorded. Not
  from "Projects that deliver it", which is a section further down the same file for a reason.
- **If no project document carries a positioning statement, that is an open question**, with an id
  in `open-questions.md`. A value proposition assembled from a component list reads exactly like a
  researched one, which is what makes it the worst available outcome.
- **The product vocabulary is the user's, and `validate.sh` `V16` will fail the run over it.** No
  verbs with paths, no path fragments, no `endpoint` / `route` / `handler` / `middleware` / `CRUD`,
  and no counts of them. "51 routes" is the same failure with a number in front.
- **Carry maturity up.** A capability map that does not distinguish what works from what is dressed
  invites every reader to assume all of it works.
- **`gaps.md` states each gap as what happens to a person.** Which call is missing is the project
  document's fact, one citation away.
- **`capability-map.md`'s `also in` column is derived from the `prj.*.product` documents, never from
  a sibling product's capability map.** Under a sequential step 5 an agent could read the product
  documented before it, and some of them did. A product document cites project documents and nothing
  else — `V10` enforces exactly that — and it is what makes this wave order-independent by
  construction. Two products serving one job is a real finding, and it lands in `portfolio.md`'s
  `## Where products overlap`, which the orchestrator writes at step 6 with all of them in view.

---

## 6. Root

Write these yourself; they are assembly, not investigation.

- **`portfolio.md`** — what the organization offers, from the product overviews and capability
  maps: who each product serves, where two of them serve the same job, and what direction the
  products' own documents show them taking. This is the highest-altitude file in the wiki and the
  only one that reads across products, so it is also the only place a portfolio-level finding can
  land — two products built from one starter kit, a capability shipped twice, a job nothing covers.
  Written in the product vocabulary: a landscape of services belongs in `architecture.md`.
- **`architecture.md`** — the mermaid landscape and the edge table, straight from
  `map.json` `relationships`. Unresolved and dynamic calls get their own section.
- **`open-questions.md`** — generated here in one pass, from the `questions` in every return file
  plus any the discovery step raised. No agent has written this file and neither have you until now,
  which is what makes concurrent appends a problem that does not exist rather than one that is
  scheduled around. Sort by id so the output does not depend on the order the batches happened to
  run in:

  ```sh
  jq -rs '[ .[] | (.questions // [])[] ] | sort_by(.id) | .[]
          | "| \(.id) | \(.question) | \(.blocks | join(", ")) | \(.searched) | \(.why_not_derivable) |"' \
     .buildersos/wikify/returns/*/*.json
  ```

  Then count: questions in the returns against rows in the file. A difference is a return that was
  merged for its `files` and never revisited for its questions, and it is reported as a number.
- **`README.md`** — the summaries out of `map.json` `files`, plus the coverage numbers. The
  Products table carries each product's offer, not a summary of its parts; `portfolio.md` is the
  first thing "How to read this wiki" points a reader at.
- **`map.json`** — `coverage` agreeing with what is actually on disk. Leave `generated_at` alone;
  step 7 stamps it from a script, so it cannot say a run finished at a time nobody measured.

---

## 7. Record and commit

```sh
scripts/validate.sh          # --wiki defaults to ./wiki; must exit 0
scripts/record-hashes.sh     # the hash record, the map shas, and next/ becomes last/
scripts/verify-hashes.sh     # must exit 0
```

`validate.sh` must exit 0 before anything else runs. See [scripts.md](scripts.md) for what each
finding means. Fix findings; do not commit around them — the point of a check that can fail is that
nothing ships when it does.

`record-hashes.sh` reads `HEAD` out of each `clones/next/<slug>` — the tree that was actually
analyzed — and writes `<repo-root>/scripts/last-clones-hashes.sh`, rolls each project's previous
`repo.sha` into `repo.baseline_sha`, and stamps `generated_at`. **You do not type any of those
values.** A commit hash a language model produces is well-formed and wrong, and a wrong hash here
means the next run diffs against a commit that never existed.

`verify-hashes.sh` then re-reads the record from disk and proves every hash is a real commit that
agrees with `map.json`. It is a separate script on purpose: a writer that checks its own output
proves nothing.

```sh
git checkout -b "docs/wikify-$(date -u +%Y%m%d)"
git add wiki scripts/last-clones-hashes.sh .gitignore
git commit -m "docs: wikify run over <scope>"
```

Branch first, always. An unattended run must not commit to whatever branch happened to be checked
out. The hash record is committed alongside the wiki because the clones are not: it is the only route
back to the commits this wiki cites.

**No pull request yet.** That is step 8.

---

## 8. Adversarial review — one fresh agent

Spawn **one sub-agent with clean context** to review what this run produced, before anyone is asked
to merge it.

It is the only reader of this wiki that has not spent the run producing it. You have just run forty
agents in two waves, merged their returns, and hold a compressed summary of what you believe you
wrote, which makes you the worst available judge of whether it is honest. `validate.sh` proves the
wiki is structurally coherent; no check can tell whether a sentence is true.

**One reviewer, not a wave of them.** Everything else in this skill fans out, and this is the place
not to. The reviewer is not doing per-project work: the defects a parallel run produces are seams
between documents written without sight of each other, and a reviewer handed a slice cannot see a
seam by definition. Two reviewers would also need their judgements merged, and nothing can validate
that merge. If a very large wiki makes the citation spot-checks too heavy for one context, delegate
*those* — they are per-project and mechanical — to read-only sub-reviewers that return findings,
and let the one reviewer compose the report. Never fan out the seam checks.

**The reviewer writes nothing.** Not the wiki, not `map.json`, not a fix. State that in the prompt,
because an agent handed a list of defects will start correcting them, and a reviewer that edits is no
longer reviewing.

The prompt, ready to use:

> You are reviewing a generated documentation wiki for defects. **Review only: do not edit any
> file.** Return a report.
>
> Read first, as the contract this output is judged against:
> - `.claude/skills/wikify/references/expected-output.md` — what every file must contain
> - `.claude/skills/wikify/references/workflow.md` — the rules the run was supposed to follow
>
> Then review:
> - `git diff <base>...HEAD -- wiki/` and any new files it added
> - `wiki/map.json`, and `.buildersos/wikify/diff/summary.json` for what the run claimed to cover
> - the clones under `.buildersos/wikify/clones/next/`, so you can open a cited file and check it
> - `.buildersos/wikify/returns/`, a second and independent record of what each agent actually
>   produced, and `.buildersos/wikify/delegation-plan.md`, which says which projects were documented
>   in which batch and which wave
>
> **This run was parallel.** Projects were documented ten at a time in two waves: every
> `interfaces.md` first, then a single cross-repository join, then the other three documents. Agents
> in the same batch could not see each other's work, and no agent wrote `map.json` or
> `open-questions.md` — the orchestrator merged their return files. Of the list that follows,
> items 18 to 24 are the failures that arrangement introduces, and the delegation plan is what
> tells you which documents were written blind to which others.
>
> Work through this list. Each item is a failure this skill has seen before, not a matter of taste:
>
> 1. a claim with no citation, or a citation you cannot follow at the recorded commit
> 2. a citation into a file that `diff/<slug>.json` lists as changed — stale even if the line
>    number still resolves to something
> 3. a product or root document asserting a fact of its own, or citing a file path instead of a
>    document id
> 4. a capability named as a resource and a verb rather than as a goal somebody has — and a
>    capability map whose rows are mostly "Manage <noun>", which is a resource list wearing the
>    word capability
> 5. a required section quietly missing, instead of present and stating the absence plus what was
>    searched
> 6. a `summary` that says the file exists rather than what is in it
> 7. an edge in `architecture.md` that the two projects' `interfaces.md` do not support, or a
>    `low`-confidence relationship holding up a product claim
> 8. `coverage` numbers that disagree with what is on disk, or a skipped repository that is absent
>    rather than counted
> 9. an open question with an empty `searched`
> 10. prose that reads as complete where the run was truncated — a shallow clone, a truncated tree,
>     a repository that failed to clone
> 11. a document rewritten for a project the diff reported as `unchanged` — churn presented as work
> 12. a product overview whose first paragraph describes what the product is built out of instead of
>     what it does for whom — or one whose value proposition was composed from a component list
>     where no project document carried a positioning statement, rather than raised as a question
> 13. code vocabulary at product altitude: a verb with a path, a path fragment, `endpoint`, `route`,
>     `handler`, `middleware`, `CRUD`, or a count of any of them. `validate.sh` `V16` catches the
>     literal cases; you are looking for the ones that pass it and still read as a component
>     inventory
> 14. a stub, a reserved namespace or a declared-unwired dependency recorded only as an absence,
>     with nothing in `## Direction the code implies` — the run found the evidence and dropped the
>     finding
> 15. anything in `## Direction the code implies` written as though it works, rather than as intent
> 16. a `## Domain language` row whose meaning restates the code identifier, or a `portfolio.md`
>     that is `architecture.md` with the diagram removed
> 17. product prose that cites inline every other sentence — "per `prj.x.product`, …" — where
>     `sources` and the evidence columns already carry it
> 18. a duplicated entry in `relationships`, or one edge carrying two confidences or two details —
>     the signature of a merge that appended where it should have deduped. It reads in
>     `architecture.md` as two integrations where there is one
> 19. a `files` entry with no document on disk, or a document on disk with no entry — a return file
>     dropped rather than merged. `V02` and `V03` catch it mechanically; your job is to check it was
>     answered by writing the document, not by editing the map to match a stale return
> 20. an `interfaces.md` whose `## Consumed` still reads `pending join`, or whose
>     `## What is offered and what is used` does, or that still calls a call unresolved while
>     `map.json` holds a resolved edge for it — or the reverse. Wave 4b never amended what the join
>     settled, and the document is the one a reader believes
> 21. an edge in one project's `## Consumed` with nothing matching in the other project's
>     `## Provided`, or the reverse. Nobody reconciles by reading any more, so the join is the only
>     thing that would have caught it
> 22. question accounting, in both directions: a question in a return file that never reached
>     `open-questions.md`, and a row in `open-questions.md` that no return produced. Count both
> 23. two documents written in the same batch describing the same shared library, starter kit or
>     vendored client in incompatible terms — or one capability appearing in two products'
>     capability maps under different names or different maturities. Sequentially the second agent
>     read the first; now nothing does, and nothing mechanical catches it
> 24. a project counted in `coverage.repos_documented` whose wave-4b return is absent — a project
>     that got its interfaces and nothing else, counted as documented
> 25. a `what it means` cell that restates the field name — "`currency` — the currency". A table of
>     those reads exactly like a documented contract and carries nothing. It is item 16's failure
>     one level down, and like item 16 nothing mechanical catches it
> 26. an interface in `## Provided` or `## Consumed` with no `### <kind> <signature>` block under
>     `## Every field that crosses`, or a page whose `fields shown` was never diffed against what
>     its interfaces return — the index grew and the detail did not follow
> 27. a `shown and not returned` row recorded and left there. The field is client-computed,
>     fabricated, or arriving from something nobody documented, and each of those is a question or a
>     gap rather than a cell in a table
>
> Return: findings ranked most severe first, each naming the file, the rule broken, and the evidence
> you checked. Then a **What I could not check** section. A reviewer that reports only what it
> verified reads exactly like one that verified everything, so be explicit about the gaps.

Then **think about the report rather than executing it.** It is evidence, not a work order. For each
finding: fix it, or write down why it is wrong. A finding you reject goes in the run report with the
reason — never silently dropped, because the reviewer may well be right and the next reader deserves
to see the disagreement. One that is genuinely undecidable becomes an entry in `open-questions.md`,
which is what that file is for.

If you changed anything, `scripts/validate.sh` and `scripts/verify-hashes.sh` run again and must be
clean. Then:

```sh
gh pr create --fill
```

Then report what actually happened, including the parts that did not work: repositories that failed
to clone, trees the provider truncated, ties nobody broke, calls that resolved to nothing. Coverage
that was never measured is not coverage.
