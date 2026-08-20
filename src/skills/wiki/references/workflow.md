# Workflow

Eight steps. Work them in order; each one's output is the next one's input.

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

Two directories are called `scripts/` and they are not the same one. **The skill's**
`scripts/<name>.sh` is installer-managed and never edited in a target repo. **The host
repository's** `<repo-root>/scripts/last-clones-hashes.sh` is generated output, committed, and is
the only file this skill writes outside `wiki/` besides one `.gitignore` line.

## Critical: one sub-agent at a time

**Never run two sub-agents concurrently. Not two projects, not two products, not a project and a
product.** This is the single hardest rule in this skill, and it is not a resource limit.

Two reasons, both of which have already broken runs of tools like this one:

1. **Shared writes.** Every agent appends to `map.json` and `open-questions.md`. Two agents that
   read the same file and write it back lose each other's work, and the loss is silent — the file
   is valid JSON, it just has one agent's edits in it.
2. **The join is sequential, not arithmetic.** There is no cross-repository join step in this
   skill. Project *N*'s agent resolves its outbound calls by reading the `interfaces.md` documents
   projects *1..N-1* already wrote. Run them in parallel and every one of them resolves against an
   empty wiki, so `relationships` comes out empty and nobody notices.

If a step looks parallelizable, it is not. Fan-out is what this design trades away in exchange for
having no ledger, no digests, no content-addressed ids, and no join to debug.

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

**2. Tools.** Check each and report the version found:

```sh
git --version    # 2.27+, for partial and shallow clone
jq --version     # 1.6+
gh --version     # GitHub scopes
glab --version   # GitLab scopes
az --version     # Azure DevOps scopes, with the azure-devops extension
```

Only the provider CLIs for the scopes actually in play are required. When something is missing,
print the exact install command and **ask before running it** — installing software is a side
effect the user owns, not a detail to absorb.

**3. Auth and scope.** Being installed is not being authorized:

```sh
gh auth status                              # and: gh repo list ORG --limit 1
glab auth status                            # and: glab repo list --group GROUP --per-page 1
az account show                             # and: az repos list --org URL --project NAME
```

**Never continue on partial access.** A token that can see half an organization produces a wiki
that looks complete and is not, which is worse than producing nothing. If a scope errors, stop and
report which scope and which error.

**4. Ask for what is missing — once.** You need: the provider(s), the org / group / Azure project
scope, and confirmation that this repository is the one to write the wiki into. If any of it is
unknown, ask for all of it in one prompt rather than interrogating the user step by step. Do not infer an organization from a git remote, and do not
guess a scope from a repository name.

**5. `.gitignore` before any clone.** `.buildersos/` must be ignored:

```sh
grep -qx '.buildersos/' .gitignore || printf '.buildersos/\n' >> .gitignore
```

This is a safety gate, not tidiness. A clone puts another team's proprietary source inside this
repository, and a commit vendors it into the history permanently, where removing it is a rewrite.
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

Present the census: repository count, languages, how many were archived and excluded, and anything
that errored. **A scope that failed contributes zero repositories, not fewer repositories.** Say
which scope failed rather than reporting the count that did come back.

**2. Write the map skeleton.** One entry per repository under `projects`, carrying `repo.provider`
and `repo.url`. Nothing else yet: the shas and the default branches are written by scripts, from
clones, because a commit hash a language model types is well-formed and wrong.

**3. Clone both snapshots.**

```sh
scripts/clone-next.sh    # the tip of each default branch  -> clones/next/<slug>
scripts/clone-last.sh    # the commit the wiki describes    -> clones/last/<slug>
```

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
could establish. Steps 4 and 5 fill in `files` as the documents get written.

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

## 4. Projects — one sub-agent at a time

One agent per project, strictly sequential. Order the projects so that providers come before their
consumers where you know the direction; otherwise take the largest first.

Skip any project whose `diff/<slug>.json` says `unchanged`. An empty diff has nothing to edit, and
re-reading a repository to confirm it is identical is the whole cost this design removes.

Hand each remaining agent exactly six things:

1. the tree to analyze, `.buildersos/wikify/clones/next/<slug>/`
2. the previous tree, `.buildersos/wikify/clones/last/<slug>/` — only when the diff says `changed`,
   because that is the only case where reading the old version of a file tells it anything
3. its diff, `.buildersos/wikify/diff/<slug>.json`
4. its `map.json` entry — slug, id, product
5. [expected-output.md](expected-output.md), and the wiki root `wiki/` so it can read the
   `interfaces.md` of projects already documented
6. **the one-sentence offer of the product this project belongs to**, confirmed at step 3, plus the
   product-signal artifacts discovery step 6 found in this clone — the positioning copy, the locale
   files, the stubs. Without these an agent reads a repository and reports what is in it; with them
   it reports what part of a product this is.

Tell it to write `interfaces.md` first, then `overview.md`, `architecture.md`, and `product.md`
last; to append any question it could not answer to `open-questions.md`; and to add its four files
to `map.json` `files` plus any new edge to `relationships`.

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

A first run writes the four documents. A refresh **edits them**, and the diff says where. Six rules,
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

**The orchestrator does not read repository source code.** Its job is to sequence agents and keep
`map.json` coherent. Reading files here is how a run exhausts its context around the fortieth
repository — and a summary written by something that has not read the code is the second-hand
confident description this whole design is built to avoid.

After each agent returns: confirm its four files exist and its `map.json` entries are there, then
start the next one. A failed agent is retried once, then recorded in `coverage.repos_skipped` with
the reason.

---

## 5. Products — one sub-agent at a time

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

One agent per product, sequential. Its inputs are the project documents, `map.json`, and the
one-sentence offer confirmed at step 3 — **not the clones**. That restriction is the point: with no
access to source, a product agent cannot introduce a fact, only frame the ones the project level
already established.

It writes `overview.md`, `capability-map.md` and `gaps.md`, citing project document ids in
`sources`. A `low`-confidence relationship may not support a claim.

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
- **`open-questions.md`** — every question the agents appended, plus any the discovery step raised.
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

It is the only reader of this wiki that has not spent the run producing it. You have just sequenced
forty agents and hold a compressed summary of what you believe you wrote, which makes you the worst
available judge of whether it is honest. `validate.sh` proves the wiki is structurally coherent; no
check can tell whether a sentence is true.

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
