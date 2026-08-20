# Workflow

Seven steps. Work them in order; each one's output is the next one's input.

```
- [ ] 1  Preflight   where am I, what is installed, what am I authorized to see
- [ ] 2  Discovery   enumerate, clone both snapshots, diff them, map the architecture
- [ ] 3  Taxonomy    group projects into products
- [ ] 4  Projects    one sub-agent per project, one at a time, focused by the diff
- [ ] 5  Products    only once every project is done. One sub-agent per product
- [ ] 6  Root        architecture.md, open-questions.md, README.md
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

**6. Map interdependencies, across repositories.** What each repository exposes, and what it calls.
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

**7. Fill in the edges.** `map.json` now has every project, its default branch, and every edge you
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

---

## 4. Projects — one sub-agent at a time

One agent per project, strictly sequential. Order the projects so that providers come before their
consumers where you know the direction; otherwise take the largest first.

Skip any project whose `diff/<slug>.json` says `unchanged`. An empty diff has nothing to edit, and
re-reading a repository to confirm it is identical is the whole cost this design removes.

Hand each remaining agent exactly five things, as paths:

1. the tree to analyze, `.buildersos/wikify/clones/next/<slug>/`
2. the previous tree, `.buildersos/wikify/clones/last/<slug>/` — only when the diff says `changed`,
   because that is the only case where reading the old version of a file tells it anything
3. its diff, `.buildersos/wikify/diff/<slug>.json`
4. its `map.json` entry — slug, id, product
5. [expected-output.md](expected-output.md), and the wiki root `wiki/` so it can read the
   `interfaces.md` of projects already documented

Tell it to write `interfaces.md` first, then `overview.md`, `architecture.md`, `product.md`; to
append any question it could not answer to `open-questions.md`; and to add its four files to
`map.json` `files` plus any new edge to `relationships`.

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

One agent per product, sequential. Its inputs are the project documents and `map.json` — **not the
clones**. That restriction is the point: with no access to source, a product agent cannot introduce
a fact, only frame the ones the project level already established.

It writes `overview.md`, `capability-map.md` and `gaps.md`, citing project document ids in
`sources`. A `low`-confidence relationship may not support a claim.

---

## 6. Root

Write these yourself; they are assembly, not investigation.

- **`architecture.md`** — the mermaid landscape and the edge table, straight from
  `map.json` `relationships`. Unresolved and dynamic calls get their own section.
- **`open-questions.md`** — every question the agents appended, plus any the discovery step raised.
- **`README.md`** — the summaries out of `map.json` `files`, plus the coverage numbers.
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
> 4. a capability named in the code's vocabulary rather than a user's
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
