# buildersos-helper-skills

Agent skills for Claude Code and GitHub Copilot, installable into any repo straight from
GitHub. Currently one skill, under `src/skills/wiki/`: **wikify**.

## wikify

Traverses every repository in an organization and builds a centralized markdown wiki in two
altitudes:

```
<wiki>/
├── map.md            entrypoint: every file, with a description of what is in it
├── conventions.md    the contract: identifiers, citations, confidence, staleness
├── index.json        machine mirror of map.md
├── graph.json        cross-project interface and capability graph
├── open-questions.md what could not be derived, and what was searched
├── products/<p>/     inferred from projects, cites them, states no facts of its own
└── projects/<p>/     the source of truth, anchored to files at pinned commits
    ├── architecture/ how it is built
    └── product/      what it does and what it costs
```

Two audiences, two contracts. A **coding agent** runs the skill to generate the wiki. **Other
agents read the wiki directly**, with no access to the skill - so the wiki carries its own
read protocol rather than assuming one.

### What it does that per-repository tools do not

- **Joins repository A's outbound calls to repository B's inbound surface.** Interface ids are
  content-addressed from a normalized match key, so a consumer and a provider of the same
  endpoint arrive at the same id without their workers ever communicating.
- **Reports what did not match.** Calls resolving to nothing, interfaces nobody calls, links
  with two equally plausible targets, limits that contradict each other across a product. None
  of it is visible from inside a single repository.
- **Groups capabilities across repositories without matching names.** A storefront calls it
  "checkout", the service behind it calls it "place order"; clustering unions on shared
  interfaces instead, and flags any cluster held together by a single record.

### Cohesion

No fact enters the wiki unless it is derivable from a repository. Product documents cite
project documents; project documents cite a file, a line range and a commit. `lint_wiki.sh`
walks that graph and fails on any claim that does not terminate at code or a declared human
attestation - so the guarantee is enforced rather than intended.

Line numbers are produced by `rg --json` and selected by workers from an evidence pack. A
worker never authors a coordinate, which is what makes a fabricated citation structurally
impossible rather than merely discouraged.

### Install

This repo hosts multiple skills under `src/skills/`. Install one into another project directly
from GitHub — no local clone needed, run from the root of the git repository you want it in:

```bash
# macOS / Linux
curl -fsSL https://raw.githubusercontent.com/emilianomonbuilders/builders-os-skills/main/installers/install.sh | bash
```

```powershell
# Windows
irm https://raw.githubusercontent.com/emilianomonbuilders/builders-os-skills/main/installers/install.ps1 | iex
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
  a real local file (`./installers/install.sh --dev-mode`), not piped via `curl | bash` /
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

Dependencies for actually running a skill's scripts vary per skill — wikify requires `git`
2.27+, `jq` 1.6+, `rg` 13+, `curl`, plus `gh`, `glab` or `az` per provider.
`scripts/preflight.sh` reports what is missing and, with `--install` and your consent, installs
it. No Python or Node runtime is needed; the scripts are POSIX shell and run under `dash`.

#### Developing this repo

To exercise the real installer against a local checkout, with no network calls and no need to
push first, run it with `--dev-mode` and choose `[3] local` at the source prompt:

```bash
./installers/install.sh --dev-mode
```

Or, for a zero-dependency manual copy (`.claude/skills/` is gitignored, so this is disposable):

```bash
cp -R src/skills/wiki .claude/skills/wikify
```

### Try it

```bash
src/skills/wiki/scripts/join_interfaces.sh      --wiki examples/wiki-sample
src/skills/wiki/scripts/cluster_capabilities.sh --wiki examples/wiki-sample
src/skills/wiki/scripts/gen_product_docs.sh     --wiki examples/wiki-sample
src/skills/wiki/scripts/gen_map.sh              --wiki examples/wiki-sample
src/skills/wiki/scripts/lint_wiki.sh            --wiki examples/wiki-sample
```

`examples/wiki-sample` is a two-repository fixture where a storefront calls a payments service.
It exercises the join, the capability clustering, and the gap detection, and it is what the
negative tests mutate.

### Layout

```
src/skills/wiki/
├── SKILL.md              the operating manual, and the only file the agent loads up front
├── catalog.json          which documents apply, and the signal gating each
├── references/           loaded on demand
│   ├── wiki-contract.md  the data contract; conventions.md is rendered from it
│   ├── meta-model.md     entities, the match key, the suffix ladder, capability clustering
│   ├── doc-catalog.md    what each document kind is for
│   ├── worker-briefs.md  what a worker is given and must return
│   └── provider-cookbook.md
└── scripts/              POSIX sh + jq
    └── lib/
        ├── common.sh     frontmatter and fence parsing, ids, atomic writes
        └── wikify.jq     normalization, the join, closure walk, mermaid, clustering
```

Installers live at `installers/install.sh` (macOS/Linux) and `installers/install.ps1`
(Windows) — see [Install](#install) above.
