# buildersos-helper-skills

Agent skills for Claude Code and GitHub Copilot, installable into any repo straight from
GitHub. Currently two: **wikify**, under `src/skills/wiki/`, and **onboard**, under
`src/skills/onboard/`.

## wikify

Traverses every repository in an organization and builds a centralized markdown wiki in two
altitudes:

```
<repo-root>/wiki/
├── map.json            the meta model: every file, its id, and what it links to
├── README.md           entrypoint for readers
├── portfolio.md        what the organization offers, and where it is heading
├── architecture.md     which project calls which, across the organization
├── open-questions.md   what could not be derived, and what was searched
├── products/<slug>/    overview.md  capability-map.md  gaps.md
└── projects/<slug>/    overview.md  architecture.md  interfaces.md  product.md
```

Everything generated lives under `wiki/`, so it never mixes with the host repository's own files -
notably its `README.md`, which the wiki's own entrypoint would otherwise overwrite. The one exception
is `scripts/last-clones-hashes.sh`, the committed record of which commit each document was generated
from.

Two audiences, two contracts. A **coding agent** runs the skill to generate the wiki. **Other
agents read the wiki directly**, with no access to the skill - so the wiki carries its own
entrypoint rather than assuming one.

### What it does that per-repository tools do not

- **Says what the organization offers, not only what it built.** The product altitude states who
  each product is for, what job each capability serves, what a person can actually accomplish today
  versus what is dressed and unwired, and what direction the code shows the team taking - in the
  words that product's own users would recognize. No per-repository tool can produce this, because
  no single repository contains it. `validate.sh` fails the build when a product document slips back
  into the code's vocabulary.
- **Connects repository A's outbound calls to repository B's inbound surface.** Paths are
  normalized on both sides before comparing, so a gateway prefix or an environment-templated base
  URL does not hide a real dependency.
- **Reports what did not connect.** Calls resolving to nothing, interfaces nobody calls, links with
  two equally plausible targets, calls too dynamic to read statically. None of it is visible from
  inside a single repository.
- **Records what actually crosses each interface.** Every field of every interface — name, type,
  whether it is required, what constrains it, and what it means — and, for a user-facing project,
  every page, the flow it belongs to, and the fields it shows. Cross-referenced at the barrier, so
  the wiki can answer the question a feasibility check actually asks: what the code already returns
  and nobody renders, and what exists that nothing calls.
- **Separates what is proven from what is inferred.** Project documents cite a file and a line
  range in a clone at a pinned commit. Product documents cite project documents and may not cite
  code at all - `validate.sh` fails the build if one does.
- **Re-runs are incremental.** Every run re-clones each repository at the tip of its discovered
  default branch and diffs it against the snapshot the wiki already describes, rebuilt from a
  committed hash record. Agents edit what moved, and the diff names the citations that went stale -
  the failure that otherwise survives every refresh looking perfectly well-formed.

### Cohesion

Three frontmatter fields on every file - `id`, `summary`, `sources` - and one `map.json` that
indexes all of them. `scripts/validate.sh` checks that the map and the filesystem agree in both
directions, that every id matches the path it sits at, and that every citation resolves. Nineteen
checks, each one a failure that reads as success when nobody looks for it.

**No sub-agent writes shared state.** Every agent writes its own documents and one return file, and
the orchestrator merges those returns at a barrier. That single constraint is what removes the
ledger, the digests, the content-addressed ids and the cross-repository join an earlier version
needed - the merge is a concatenation with one dedupe rule, not a join - and it is also what lets ten
agents run at once. One wave writes every project's interface document, a single join resolves the
calls between them, and the next wave documents every project against the complete set.

## onboard

Onboards one organization onto the [BuildersOS](https://os-api.platformbuilders.io) platform through
its `/admin` API, in four decisions:

```
<repo-root>/onboarding/
├── manifest.json        every decision and every server-returned id
├── README.md            entrypoint: which org, which server, as of when
├── decisions.md         packages allowed and declined with rationale, namespace choice
├── resources.md         warnings first, then customizations, then creations
├── open-questions.md    what could not be derived, and what was searched
└── review.md            what the reviewer claimed, and what was decided about each claim
```

**Packages** settle which thematic slices of the kit the organization consumes — `core`, `backend`,
`frontend`, `data`, `qa`, `platform`, `architecture`. **Namespace** settles where its own content
lives. **Customize** rewrites the resources it kept around evidence from its own repositories, as
forks published into that namespace. **Create** adds what those repositories showed the kit does not
cover.

### Why packages and not individual resources

Package entitlement is the finest per-organization gate the server actually enforces. The only other
one is the resolution chain, at namespace granularity, and `active_version_id` is a single global
column with no de-activate route — flipping it changes what *every* organization sees. So the skill
offers themes, not inventories, and says so rather than implying a precision the API cannot deliver.

### What it protects against

The server publishes no OpenAPI document, does not validate frontmatter, and returns `200` for
several mistakes that are invisible afterwards. `references/api.md` is the contract, read from the
source, and the gotchas are the ones that read as success:

- Omitting both `org_id` and `namespace` writes into `builders` — served to **every** organization,
  not the caller's.
- `{"packages": []}` means allow-**all**, not deny-all.
- A mistyped package name returns `200` and entitles the organization to nothing.
- `publish` is not `activate`; a fork alone serves nothing.
- A malformed agent `routing` block silently drops the agent out of classification while leaving it
  loadable by name.

### Cohesion

Nothing reaches the server without a confirmed proposal, and every response is recorded in
`manifest.json` as it returns. The operator is the control here, not a review afterwards — by the
time a run ends the packages are set and the versions activated, so there is nothing left to catch.
Seven checkpoints stop the run and wait for them, consent is per checkpoint *and* per resource, and at
the two that change content the citations behind each verdict are shown rather than summarized: a
verdict nobody can check is a verdict nobody can decline.

A fresh agent reviews the finished run adversarially — it is the only thing that can catch a citation
whose *content* does not support the change it justifies — but it **reports and decides nothing**.
Every finding it raises is judged on the record, confirmed with an action or rejected with a reason,
because a reviewer told to argue the run is wrong will mostly produce findings that are plausible and
false. Accepting such a report wholesale would hand a text generator authority over a live server, so
the validator refuses to pass while any finding sits unjudged or any rejection sits unexplained.

`scripts/validate.sh` then checks the manifest against the filesystem in both directions and, with
`--live`, against the server itself — seventeen offline checks plus six live ones, each a failure that
reads as success when nobody looks for it.

Requires `curl`, `jq` 1.6+, `git` 2.27+ and a `BUILDERSOS_TOKEN`. `org_admin` covers most of it;
creating a namespace or editing a resolution chain needs `platform_admin`.

## Install

This repo hosts multiple skills under `src/skills/`. Install one into another project directly
from GitHub — no local clone needed, run from the root of the git repository you want it in:

```bash
# macOS / Linux
curl -fsSL https://raw.githubusercontent.com/emilianomonbuilders/builders-os-skills/main/src/installers/install.sh | bash
```

```powershell
# Windows
irm https://raw.githubusercontent.com/emilianomonbuilders/builders-os-skills/main/src/installers/install.ps1 | iex
```

Every choice is an interactive prompt — there are no flags to script or skip them, other than
`--dev-mode`/`-DevMode` itself:

| Flag | Effect |
|---|---|
| `--dev-mode` / `-DevMode` | Also prompts for the install **source** (see below). Without it, the installer always installs from production, non-interactively, since there'd be nothing meaningful to choose |
| `-h`, `--help` / `-Help` | Print a pointer to this README |

**Skill selection** is a numbered prompt with no default — you must type an explicit choice
(an index, comma-separated indices, or `all`); pressing enter with nothing typed is rejected.

**Agent selection** lets you pick Claude Code and/or Copilot independently, not just one:
- macOS/Linux: a checkbox menu (↑/↓ or `j`/`k` to move, space to toggle, enter to confirm).
- Windows: a checklist shown the same way, picked via comma-separated indices or `all`.

Both first look for `.claude/`, `CLAUDE.md`, `.mcp.json` (→ pre-checks Claude Code) or
`.vscode/`, `.github/copilot-instructions.md` (→ pre-checks Copilot) in the current repository —
but always show the checklist and require you to confirm it, never picking silently.

**Source selection**, shown only under `--dev-mode`:

```
  source
    [1] production
    [2] homolog
    [3] local
  select [1]:
```

- **production** — the `main` branch on GitHub (same as the default, non-`--dev-mode` flow).
- **homolog** — the `release` branch on GitHub, for testing pre-release changes.
- **local** — this script's own checkout, no network calls at all. Only works when the script is
  a real local file (`./src/installers/install.sh --dev-mode`), not piped via `curl | bash` /
  `irm | iex` — there's no script path to resolve against in that case, and the installer will
  say so rather than silently reading the wrong directory.

**Environment variables:**

| Variable | Effect |
|---|---|
| `GITHUB_TOKEN` | Adds an `Authorization` header to GitHub API calls, to avoid the ~60/hr unauthenticated rate limit. Not required for normal use — the installer only ever makes one API call |
| `NO_COLOR` | Disable colored output (bash installer only) |

**Claude Code** gets the skill's files copied to `.claude/skills/<name>/` (the destination name
is the skill's own `name:` from its `SKILL.md` frontmatter — e.g. `wikify`, not the source
folder name `wiki`), with its scripts made executable.

**GitHub Copilot** has no native skill auto-discovery. The installer copies the same files to
`.github/skills/<name>/` and generates `.github/agents/<name>.agent.md`, which points the model
at the copied `SKILL.md` and scripts as the procedure to run. Invoke it via the Copilot CLI's
`/agent` picker (select `<name>` from the list) or `copilot --agent <name> --prompt "..."` —
there is no bare `/<name>` shorthand.

Re-running the installer overwrites the target skill directory cleanly; it's installer-managed,
so don't hand-edit it in the target repo.

Dependencies vary per skill. **wikify** requires `git` 2.27+, `jq` 1.6+, and one of `gh`, `glab` or
`az` per provider. **onboard** requires `curl`, `jq` 1.6+, `git` 2.27+ and a `BUILDERSOS_TOKEN`.
Both preflight steps report what is missing and, with your consent, install it. No Python or Node
runtime is needed; every `validate.sh` is POSIX shell and runs under `dash`.

### Developing this repo

To exercise the real installer against a local checkout, with no network calls and no need to
push first, run it with `--dev-mode` and choose `[3] local` at the source prompt:

```bash
./src/installers/install.sh --dev-mode
```

Or, for a zero-dependency manual copy (`.claude/skills/` is gitignored, so this is disposable):

```bash
cp -R src/skills/wiki    .claude/skills/wikify
cp -R src/skills/onboard .claude/skills/onboard
```

## Layout

```
src/skills/wiki/
├── SKILL.md                     the operating manual, and the only file the agent loads up front
├── README.md                    the execution flow, for whoever maintains this repo
├── references/                  loaded on demand
│   ├── expected-output.md       every file the wiki contains, with its meta model in the tree
│   ├── workflow.md              the eight steps; preflight and discovery in detail
│   └── scripts.md               what each script does, and why each check exists
└── scripts/                     POSIX sh + git + jq
    ├── clone-next.sh            discover each default branch, clone its tip
    ├── clone-last.sh            rebuild the snapshot the wiki describes, from the hash record
    ├── diff-snapshots.sh        what moved, and which citations went stale
    ├── record-hashes.sh         write down which commit each document was generated from
    ├── verify-hashes.sh         prove those hashes are real commits
    └── validate.sh              does map.json describe the wiki that is actually on disk?
```

```
src/skills/onboard/
├── SKILL.md                     the operating manual, and the only file the agent loads up front
├── README.md                    the execution flow, for whoever maintains this repo
├── references/                  loaded on demand
│   ├── api.md                   the /admin contract: endpoints, bodies, errors, permissions
│   ├── workflow.md              the eight steps, the seven checkpoints, and how to judge a finding
│   ├── expected-output.md       the manifest.json meta model, and every document beside it
│   └── scripts.md               what validate.sh checks, and why each check exists
└── scripts/                     POSIX sh + jq (+ curl for --live)
    └── validate.sh              does manifest.json describe the org that is actually there?
```

Installers live at `src/installers/install.sh` (macOS/Linux) and `src/installers/install.ps1`
(Windows) — see [Install](#install) above. Both discover skills generically from `src/skills/`, so
adding one needs no installer change.
