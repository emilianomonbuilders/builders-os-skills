# Workflow

Seven steps. Work them in order; each one's output is the next one's input.

```
- [ ] 1  Preflight   where am I, what is installed, what am I authorized to see
- [ ] 2  Discovery   enumerate, clone, map intra-architecture and interdependencies
- [ ] 3  Taxonomy    group projects into products
- [ ] 4  Projects    one sub-agent per project, one at a time
- [ ] 5  Products    one sub-agent per product, one at a time
- [ ] 6  Root        architecture.md, open-questions.md, README.md, finalize map.json
- [ ] 7  Validate    scripts/validate.sh must exit 0, then commit and open the PR
```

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

**1. Know where you are.** Print the working directory and its git remote.

- The wiki root is the repository this wiki is written *into*. It is not one of the repositories
  being documented, and it is not `buildersos-helper-skills` — that repo is the skill's *source*.
  If the remote looks like the skill's own source repo, stop and say so.
- If a repository being traversed contains this skill's own files, or a `map.json` from a previous
  run, exclude it. Without that, the second run starts documenting the documentation.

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
scope, and the wiki root. If any of it is unknown, ask for all of it in one prompt rather than
interrogating the user step by step. Do not infer an organization from a git remote, and do not
guess a scope from a repository name.

**5. `.gitignore` before any clone.** `.buildersos/` must be ignored:

```sh
grep -qx '.buildersos/' .gitignore || printf '.buildersos/\n' >> .gitignore
```

This is a safety gate, not tidiness. A clone puts another team's proprietary source inside this
repository, and a commit vendors it into the history permanently, where removing it is a rewrite.
If the line cannot be added, stop.

**6. Is this a refresh?** If `map.json` exists, read it first and report, before writing anything:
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

**2. Clone everything, shallow, into `.buildersos/wikify/clones/<slug>/`:**

```sh
git clone --depth 1 --filter=blob:none "$url" ".buildersos/wikify/clones/$slug"
git -C ".buildersos/wikify/clones/$slug" rev-parse HEAD    # record as repo.sha
```

Write `provider`, `url`, `sha` and `clone` into each `projects.<slug>.repo` entry in `map.json`
now. Every `sources` entry any agent writes later resolves against that `sha`, so a missing one
turns every citation in that project into an unverifiable string.

A clone that fails is recorded and reported, and that project is counted in
`coverage.repos_skipped` with the reason. It is never quietly absent.

**3. Map intra-architecture, per repository.** Cheap and wide, not deep: the tree listing,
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

**4. Map interdependencies, across repositories.** What each repository exposes, and what it calls.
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

**5. Write the skeleton.** `map.json` now has every project, every clone, every commit, and every
edge you could establish. Steps 4 and 5 fill in `files` as documents get written.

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

Hand each agent exactly four things, as paths:

1. its clone path, `.buildersos/wikify/clones/<slug>/`
2. its `map.json` entry — slug, id, product, `repo.sha`
3. [expected-output.md](expected-output.md)
4. the wiki root, so it can read the `interfaces.md` of projects already documented

Tell it to write `interfaces.md` first, then `overview.md`, `architecture.md`, `product.md`; to
append any question it could not answer to `open-questions.md`; and to add its four files to
`map.json` `files` plus any new edge to `relationships`.

**The orchestrator does not read repository source code.** Its job is to sequence agents and keep
`map.json` coherent. Reading files here is how a run exhausts its context around the fortieth
repository — and a summary written by something that has not read the code is the second-hand
confident description this whole design is built to avoid.

After each agent returns: confirm its four files exist and its `map.json` entries are there, then
start the next one. A failed agent is retried once, then recorded in `coverage.repos_skipped` with
the reason.

---

## 5. Products — one sub-agent at a time

Only after every project is done, because a capability map assembled from half the projects is
wrong in a way that reads as complete.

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
- **`map.json`** — `generated_at`, and `coverage` agreeing with what is actually on disk.

---

## 7. Validate, then publish

```sh
scripts/validate.sh
```

It must exit 0. See [scripts.md](scripts.md) for what each finding means. Fix findings; do not
publish around them — the point of a check that can fail is that nothing ships when it does.

```sh
git checkout -b "docs/wikify-$(date -u +%Y%m%d)"
git add map.json README.md architecture.md open-questions.md products projects
git commit -m "docs: wikify run over <scope>"
gh pr create --fill
```

Branch first, always. An unattended run must not commit to whatever branch happened to be checked
out.

Then report what actually happened, including the parts that did not work: repositories that failed
to clone, trees the provider truncated, ties nobody broke, calls that resolved to nothing. Coverage
that was never measured is not coverage.
