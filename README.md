# buildersos-helper-skills

Agent skills for Claude Code and GitHub Copilot, installable into any repo straight from
GitHub. Currently one skill, under `src/skills/wiki/`: **wikify**.

## wikify

Traverses every repository in an organization and builds a centralized markdown wiki in two
altitudes:

```
<repo-root>/wiki/
├── map.json            the meta model: every file, its id, and what it links to
├── README.md           entrypoint for readers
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

- **Connects repository A's outbound calls to repository B's inbound surface.** Paths are
  normalized on both sides before comparing, so a gateway prefix or an environment-templated base
  URL does not hide a real dependency.
- **Reports what did not connect.** Calls resolving to nothing, interfaces nobody calls, links with
  two equally plausible targets, calls too dynamic to read statically. None of it is visible from
  inside a single repository.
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
directions, that every id matches the path it sits at, and that every citation resolves. Thirteen
checks, each one a failure that reads as success when nobody looks for it.

**Exactly one sub-agent runs at a time.** That single constraint is what removes the ledger, the
digests, the content-addressed ids and the cross-repository join an earlier version needed:
project *N*'s agent resolves its calls by reading the interface documents projects *1..N-1* already
wrote.

### Install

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

Dependencies vary per skill — wikify requires `git` 2.27+, `jq` 1.6+, and one of `gh`, `glab` or
`az` per provider. Its preflight step reports what is missing and, with your consent, installs it.
No Python or Node runtime is needed; `validate.sh` is POSIX shell and runs under `dash`.

#### Developing this repo

To exercise the real installer against a local checkout, with no network calls and no need to
push first, run it with `--dev-mode` and choose `[3] local` at the source prompt:

```bash
./src/installers/install.sh --dev-mode
```

Or, for a zero-dependency manual copy (`.claude/skills/` is gitignored, so this is disposable):

```bash
cp -R src/skills/wiki .claude/skills/wikify
```

### Layout

```
src/skills/wiki/
├── SKILL.md                     the operating manual, and the only file the agent loads up front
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

Installers live at `src/installers/install.sh` (macOS/Linux) and `src/installers/install.ps1`
(Windows) — see [Install](#install) above.
