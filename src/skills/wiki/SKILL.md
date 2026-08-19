---
name: wikify
description: Traverses every repository across an organization and builds or refreshes a centralized markdown wiki with two altitudes - per-project engineering and product documentation, and cross-project product documentation inferred from it - with code as the single source of truth. Use when the user wants to document a whole organization or portfolio, build a company knowledge base from many repositories, map inter-project and intra-project architecture, generate product context for other agents to consume, audit which projects implement which capabilities, find broken or undocumented integrations between services, or resync a generated wiki after code changes. Trigger on "document all our repos", "org-wide architecture docs", "build a wiki from our GitHub org", "map our portfolio", or on GitHub, GitLab or Azure DevOps mentioned together with documentation. Do not use to write a single README or release notes.
compatibility: Requires git 2.27+, jq 1.6+, ripgrep 13+, curl. Provider CLIs as needed - gh, glab, or az with the azure-devops extension - each authenticated read-only. Installs missing CLIs after asking. Optional - yq, tokei, fd.
---

# Wikify

Build a two-altitude documentation wiki from every repository in an organization.

`projects/` describes each repository from an engineering and a product perspective, anchored
to real files at pinned commits. `products/` describes what the organization offers, derived
from those project documents and citing them. Generation runs bottom-up; consumption runs
top-down.

The output is read by **other agents that will never see this skill**, so the wiki carries its
own contract. That is why `map.md` and `conventions.md` are generated artifacts rather than
things a reader is expected to already know.

| Task | Approach |
|---|---|
| First run against an organization | Work through phases 0-6 below in order |
| Refresh after code changes | Phases 0-2, then 5-6; the cache key skips unchanged documents |
| One repository only | `--only prj.gh123` on `recon.sh` and generate just that project's plan entries |
| Understand the output format | [references/wiki-contract.md](references/wiki-contract.md) |
| Understand the entity model and the join | [references/meta-model.md](references/meta-model.md) |
| Write a project document | [references/worker-briefs.md](references/worker-briefs.md) |
| Provider commands, scopes, rate limits | [references/provider-cookbook.md](references/provider-cookbook.md) |

## Modes

`--mode interactive` (default) asks at each gate. `--mode auto` decides and publishes.

Auto mode never guesses silently. Every autonomous decision is recorded with its basis, and
anything genuinely undecidable becomes an entry in `open-questions.md` rather than a sentence
that reads like a fact.

| Gate | interactive | auto |
|---|---|---|
| Missing CLIs | Show the install commands, **ask**, then run `preflight.sh --install` | Install only if `wikify.config.json` sets `allow_install: true`; otherwise stop |
| Auth | Walk the user through login per provider | Stop. Never proceed on partial access |
| Scope | Show the repository census, ask which orgs/groups/projects | Read the config; absent means all non-archived repositories in the authenticated scopes, and say so |
| Product taxonomy | Propose, ask the user to correct | Write it to `_state/taxonomy.json`, flag low-confidence assignments as open questions |
| Doc plan | Present counts and cost, ask to approve | Proceed, and summarize the plan in the pull request body |
| Capability merges | Ask about clusters held together by one record | Record them as open questions |
| Commit and PR | Ask | **Branch under `docs/` first**, commit per layer, open the PR |
| Lint errors | Report, ask whether to publish anyway | Never publish. Exit 4 |

## Scripts

Run them; do not reimplement them. Each writes JSON to stdout and diagnostics to stderr, so
output pipes straight into `jq`.

| Script | Does |
|---|---|
| `preflight.sh [--providers a,b] [--install]` | Checks tools, versions, auth and scopes. `--install` runs the install commands - only after the user says yes |
| `enumerate_repos.sh --provider P --scope S` | Repository inventory keyed by immutable provider handle |
| `recon.sh [--clone] [--only ID]` | Cheap per-repository harvest: signals, manifests, entrypoints. No deep file reads |
| `plan_docs.sh` | The doc contract: which documents, and the signal that justifies each |
| `join_interfaces.sh [--strict]` | The cross-repository join, `graph.json`, per-product Mermaid |
| `cluster_capabilities.sh` | Groups capability records into `cap.*` clusters across repositories |
| `gen_product_docs.sh` | Computes capability-map, contracts and gaps tables |
| `gen_map.sh [--check]` | `map.md` and `index.json`, with a coverage assertion |
| `render_conventions.sh` | `conventions.md` for consumers |
| `lint_wiki.sh` | Enforces the contract. **Must pass** |
| `publish.sh --mode auto` | Branch under `docs/`, commit per layer, open the PR |

Exit codes are uniform: `0` ok, `1` internal, `2` usage, `3` precondition or auth, `4` blocking
findings, `5` partial success with the failures listed in the output.

## Workflow

Copy this checklist and work through it:

```
- [ ] Phase 0  preflight: tools, versions, auth
- [ ] Phase 1  self-map: what already exists in the wiki repository
- [ ] Phase 2  access: confirm scope, enumerate repositories
- [ ] Phase 3  recon: harvest signals, resolve the product taxonomy
- [ ] Phase 4  plan: produce and review the doc contract
- [ ] Phase 5  generate: project workers, join, cluster, product documents, map
- [ ] Phase 6  validate and publish: lint must pass before anything ships
```

### Phase 0 - Preflight

```
scripts/preflight.sh --providers github,gitlab,azure
```

Exit 3 means something required is missing. Show the user the `install_commands` and
`auth_commands` from the report and ask before running anything: installing software is a side
effect the user owns.

Auth is different from tooling. Never fabricate a credential and never continue on partial
access - a token that can see half an organization produces a wiki that looks complete and is
not, which is worse than stopping.

### Phase 1 - Self-map

Work out what is already in the wiki repository before writing to it:

- `_state/docs.json` and `_state/inventory.json` from a previous run, if any
- existing `map.md`, to compare coverage afterwards
- **hand-written documents**: anything without `autogen: true` in its frontmatter is off
  limits. Do not open those files for writing at any point in the run

### Phase 2 - Access

Confirm which organizations, groups and Azure projects are in scope, then:

```
scripts/enumerate_repos.sh --provider github --scope ACME
scripts/enumerate_repos.sh --provider gitlab --scope acme-group
scripts/enumerate_repos.sh --provider azure  --scope https://dev.azure.com/acme
```

Present the census: repository count, languages, archived count, and anything in `errors[]`.
An exit code of 5 means some scopes failed and **those repositories are not in the inventory** -
say so plainly rather than reporting the count that did come back.

### Phase 3 - Recon

```
scripts/recon.sh --clone --jobs 4
```

Then resolve the product taxonomy into `_state/taxonomy.json`, which maps each `prj.*` id to a
product and a family. Precedence:

1. **Provider-native grouping** - GitLab subgroups, Azure DevOps projects, GitHub topics. This
   is a decision a human already made, which makes it the best evidence available.
2. **Naming convention** - if repository names share a stable shape, propose the grouping it
   implies and show the user the pattern you inferred it from.
3. **Ask.** Do not infer a product boundary from code. A product is a commercial decision, not
   a property of a call graph, and guessing produces exactly the unfalsifiable claim the
   contract exists to prevent. In auto mode an unresolved project stays unassigned and is
   reported, never filed somewhere plausible.

### Phase 4 - Plan

```
scripts/plan_docs.sh
```

Present the counts and the rough cost. Each extended document records the signal that
justified it, and documents that were **not** planned record the gate that was not met - that
half is usually the more informative one to show a reviewer.

### Phase 5 - Generate

Bottom-up, and **the orchestrator never reads repository source code**. Its job is to fan out,
collect digests, and run the joins. Reading files here is how a run exhausts its context
around the fortieth repository.

1. **One worker per project.** Give each worker only: its entry from `_state/plan.json`, its
   `_state/recon/<id>.json`, and the path to
   [references/worker-briefs.md](references/worker-briefs.md). Nothing else. Workers are
   independent by design - that, plus a plan frozen before generation, is what stops a long run
   from drifting.

   Run `interfaces` first for every project: capability clustering keys on `if.*` ids, so they
   have to exist before `capabilities` runs.

2. **Join, then cluster:**
   ```
   scripts/join_interfaces.sh
   scripts/cluster_capabilities.sh --mode "$MODE"
   ```

3. **Compute the product tables, then narrate:**
   ```
   scripts/gen_product_docs.sh
   ```
   This writes capability-map, contracts and gaps. Only then do workers write the narrated
   product documents - `overview.md`, `journeys.md` - with the computed tables in front of
   them. A journey path comes from walking `graph.json`; if the graph has no path, report the
   absence instead of composing a plausible one.

4. **Rebuild the indexes:**
   ```
   scripts/gen_map.sh
   scripts/render_conventions.sh
   ```

### Phase 6 - Validate and publish

```
scripts/lint_wiki.sh
scripts/publish.sh --mode "$MODE"
```

Report what actually happened, including the parts that did not work: repositories that failed
recon, trees the provider truncated, capability clusters held together by one record, and
evidence anchors the lint could not verify. Coverage that was never measured is not coverage.

## Gotchas

Each of these is a failure that has already happened in tools of this kind.

- **Never write a line number the tooling did not produce.** `rg --json` is the only permitted
  source of line numbers. A worker selects an evidence label from its pack; it does not author
  coordinates. This is the single defense against confident, well-formatted, fabricated
  citations, and it works by removing the ability rather than discouraging the behavior.

- **A partially-read manifest contributes zero dependency facts.** Not a partial list - zero,
  plus an open question. A truncated `package.json` yields a dependency list that looks
  complete and is not, and nothing downstream can tell the difference.

- **Never document generated code as intent.** If the only support for a claim is a `*_pb.go`
  or a `.generated.*` file, cite the generator's configuration instead, or raise an open
  question. Repositories flagged `codegen_risk` cap at `confidence: low`.

- **Never open a document that lacks `autogen: true`.** And content outside an `AUTOGEN` fence
  is human property in every document, including generated ones.

- **Do not run the traversal over the wiki itself.** The wiki root, files containing `AUTOGEN`
  markers, and repositories carrying `.wikify/marker.json` are excluded. Without this, the
  second run starts documenting the documentation.

- **A weak match may never support a product claim.** Cost 3 or above is as often a coincidental
  tail match as a real dependency. It is drawn as a dashed edge and reported, not asserted.

- **An ambiguous edge is never resolved by picking the first candidate.** Two providers at equal
  cost means the answer is unknown; list both.

- **Report every incompleteness as a count, never as silence.** `truncated`, `errors[]`,
  `parse_status`, `anchors_unverified`. A check that quietly does nothing produces the same
  green output as a check that passed.

- **Products never contain code citations.** An `E` label above the project altitude is a lint
  error, because it means a product document has started stating facts of its own.

## Output format

Every generated document, exactly:

```
---
<flat scalars only - no nesting, no multi-line values>
---
```json wikify
{"evidence": {...}, "claims": {...}}
```

# Title

<!-- AUTOGEN:BEGIN block=<name> template=<name>@<version> key=<cache key> -->
Generated prose, with claims cited as [C1] or [prj.gh1001.arch.overview#C2].
<!-- AUTOGEN:END block=<name> -->
```

Frontmatter is restricted to flat scalars deliberately: general YAML is not parseable in POSIX
awk, and a parser that silently mis-reads a value is worse than one that refuses. All structure
goes in the meta block. [references/wiki-contract.md](references/wiki-contract.md) has the
field-by-field specification.

## Dependencies

`git` 2.27+ (partial clone), `jq` 1.6+, `rg` 13+ (`--json`), `curl`. Provider CLIs per scope:
`gh`, `glab`, `az` with the `azure-devops` extension. Optional: `yq`, `tokei`, `fd`.

No Python or Node runtime is required. Scripts are POSIX shell and run under `dash` as well as
`bash`; `sed -i` is not used anywhere, because its BSD and GNU forms are incompatible.
