# Scripts

Six scripts. Everything else this skill does is judgment, and a shell script is a bad place to keep
judgment — an earlier version had seventeen of them, most doing arithmetic that only existed because
many agents wrote at once.

```
scripts/
├── clone-next.sh       discover each default branch, clone its tip  -> clones/next/
├── clone-last.sh       rebuild the snapshot the wiki describes       -> clones/last/
├── diff-snapshots.sh   what moved between them, and which citations went stale
├── record-hashes.sh    write down which commit each document was generated from
├── verify-hashes.sh    prove those hashes are real commits
└── validate.sh         does map.json describe the wiki that is actually on disk?
```

**Two directories are called `scripts/`.** The six above are the **skill's**, installer-managed,
never edited in a target repo. `<repo-root>/scripts/last-clones-hashes.sh` is the **host
repository's**: generated output, committed, and the only file this skill writes outside `wiki/`
besides one `.gitignore` line.

## Run order

```sh
# discovery
scripts/clone-next.sh          # after the map skeleton has provider + url per project
scripts/clone-last.sh
scripts/diff-snapshots.sh

# mid-run, after every few project agents
scripts/validate.sh

# closing
scripts/validate.sh            # must exit 0
scripts/record-hashes.sh
scripts/verify-hashes.sh       # must exit 0
```

Every script takes `--wiki DIR`, defaulting to `./wiki`, and derives the repository root as its
parent. Exit codes are uniform: `0` clean, `1` internal error, `2` usage, `3` findings or failures.
`--json` gives machine-readable output where it makes sense. Requirements: `git`, `jq` 1.6+, POSIX
`awk`. No Python, no Node.

---

## `clone-next.sh [--wiki DIR] [--only SLUG] [--json]`

**What it does.** Reads each project's `repo.url` from `map.json`, discovers that repository's
default branch, clones its tip into `.buildersos/wikify/clones/next/<slug>`, and writes the branch
back as `repo.default_branch`.

**Why the discovery matters.** Assuming `main` is how a repository whose default is `master`,
`develop` or `trunk` gets cloned at a branch that does not exist — or, worse, at one that does and is
stale, which produces a wiki describing code nobody is running. It asks the remote instead:

```sh
git ls-remote --symref "$url" HEAD     # -> ref: refs/heads/develop   HEAD
```

Pure git CLI, so it works the same for GitHub, GitLab and Azure DevOps with the credentials git
already has. A server that does not answer symrefs falls back to the provider CLI, and the output
says which path was used.

**Why `--depth 1` is enough.** The comparison in `diff-snapshots.sh` reads trees, not history. A
depth-1 clone carries the complete tree of its commit, which is everything that comparison needs.

It refuses to clone at all until `.buildersos/` is in `.gitignore`. A clone puts another team's
source inside this repository, and a commit vendors it into the history permanently, where removing
it is a rewrite rather than a revert.

## `clone-last.sh [--wiki DIR] [--only SLUG] [--json]`

**What it does.** Reads `<repo-root>/scripts/last-clones-hashes.sh` and reconciles
`clones/last/<slug>` with it: a clone already sitting at the recorded commit is left alone, anything
missing or wrong is re-cloned at that exact commit.

**Why it exists.** The clones are gitignored, so nothing on disk is guaranteed to survive between
runs — and on CI, nothing does. This is what turns the committed record back into trees, which is
what makes an incremental run possible on a machine that has never seen this wiki. On a first run
there is no record, it says so, and every project gets a full pass.

It **parses** the record rather than sourcing it. The file is a `.sh` so a human can read and source
it, but a script that executes a file someone may have edited is a different kind of tool.

**When the baseline is gone** — force push, rebase, garbage collection — that project is reported
`baseline-unreachable` and exits 3. "No baseline" and "baseline lost" are different facts, and a lost
one means that project gets a full pass this run rather than a diff nobody can compute.

## `diff-snapshots.sh [--wiki DIR] [--only SLUG] [--json]`

**What it does.** Compares `clones/last/<slug>` against `clones/next/<slug>` and writes
`.buildersos/wikify/diff/<slug>.json` plus a run `summary.json`.

**How, and why not `git diff`.** The two snapshots are independent shallow clones with no shared
objects, so there is no commit range to diff. It lists trees instead:

```sh
git -C clones/last/<slug> ls-tree -r HEAD
git -C clones/next/<slug> ls-tree -r HEAD
```

Same path with a different blob sha is `M`; present on one side only is `A` or `D`. Renames surface
as an add plus a delete, which is not a loss: a renamed file invalidates its citations exactly as a
modified one does.

**What each `status` means for the agent that reads it:**

| Status | Meaning | What the project agent does |
|---|---|---|
| `first-run` | no previous snapshot | full pass, write all four documents |
| `unchanged` | identical trees | **no agent is spawned** — nothing to edit |
| `changed` | the paths in `changed[]` moved | surgical edit, driven by `stale_sources` |
| `baseline-unreachable` | the recorded commit is gone | full pass, and say so in the documents |
| `clone-failed` | no `next` tree to read | project counted in `coverage.repos_skipped` |

**`stale_sources` is what earns this script.** It cross-references the changed paths against the
`sources` frontmatter of the documents already written for that project, and hands the agent the
exact citations that now point into moved code:

```json
"stale_sources": [{"doc": "projects/payments-api/interfaces.md",
                   "source": "internal/http/router.go:48-61"}]
```

Nothing else in the system can produce that list. Without it, a stale citation survives every refresh
looking perfectly well-formed — right path, plausible line numbers, pointing at code that moved three
releases ago.

## `record-hashes.sh [--wiki DIR] [--dry-run]`

**What it does.** Run once, at the end, after the documents are written. For each project it reads
`HEAD` out of `clones/next/<slug>` — the tree that was actually analyzed — then writes:

- `<repo-root>/scripts/last-clones-hashes.sh`, regenerated whole
- `map.json`: `repo.baseline_sha` ← the old `repo.sha`, `repo.sha` ← the analyzed tip, and
  `generated_at`

and finally moves `clones/next` to `clones/last`, so this run's snapshot becomes the next run's
baseline under a name that stays honest.

**Why a script and not a note to the agent.** A commit hash a language model produces is well-formed
and wrong. Recorded wrong, the next run diffs against a commit that never existed and reports the
whole repository as changed — or worse, silently fails to notice something did. The remedy is to
remove the ability rather than to warn against using it. The timestamp goes the same way.

A project whose `next` clone is missing keeps its previous recorded hash untouched, and the script
exits 3 naming it. A failed clone cannot quietly rewrite the record.

## `verify-hashes.sh [--wiki DIR] [--json]`

**What it does.** Re-reads the record from disk and, for every entry, checks three things a fabricated
or half-updated hash cannot survive:

1. the commit exists in the clone on disk — `git rev-parse --verify <sha>^{commit}`
2. it is the commit that clone is sitting at — `git rev-parse HEAD`
3. it agrees with `map.json` `repo.sha`

plus that the project sets in the record and in `map.json` match, in both directions.

**Why it is a separate script.** A writer that verifies its own output proves nothing. This one starts
from the file on disk and knows nothing about how it got there.

No network and no re-cloning: it verifies what is present. A project whose baseline is not on disk is
reported **unverified**, not passed — run `clone-last.sh` first. Silence and success must not look
the same.

| Check | Fails when |
|---|---|
| `H01` | the record is missing, unparseable, or lists a project twice |
| `H02` | a recorded project is absent from `map.json`, or its hash disagrees with `repo.sha` |
| `H03` | the hash is not a commit on disk, or the clone is sitting somewhere else |
| `H04` | a project in `map.json` is absent from the record |

## `validate.sh [--wiki DIR] [--json]`

**What it does.** `map.json` claims what the wiki contains: which files exist, what id each carries,
which products own which projects, which projects call which. This checks that claim against the
filesystem **in both directions** and reports every disagreement. It reads; it never writes, never
fixes, and never touches a repository being documented.

It also checks two things inside the documents themselves, which `map.json` says nothing about:
that every required `##` section is present (`V17`), and that the product-altitude documents are
written in the user's vocabulary rather than the code's (`V16`). Both are floors. Neither can tell
whether a paragraph is any good — see "What it does not check".

```sh
scripts/validate.sh                      # ./wiki, the default, from the repository root
scripts/validate.sh --wiki path/to/wiki  # somewhere else
scripts/validate.sh --json               # findings as a JSON array
```

Paths in its findings are relative to the wiki root, matching the keys in `map.json` `files` — so a
finding reading `projects/payments-api/product.md` is `wiki/projects/payments-api/product.md` on
disk.

Run it at the end of step 7, where it must exit 0 before anything is committed. Run it mid-run too,
after every few project agents: a finding caught after two projects is a two-minute fix, while the
same finding caught after forty means every agent since has been resolving its calls against a wiki
that was already wrong. It is also the tool the step 5 barrier uses — see
[workflow.md](workflow.md).

### What it checks, and why each check exists

Every check is a failure that reads as success when nobody looks for it. That is the bar for being in
this list.

| Check | Fails when | Why it matters |
|---|---|---|
| `V01` | `map.json` is missing, unparseable, or lacks `schema`, `products`, `projects`, `files`, `coverage` | Nothing else can be checked without it, so this one stops the run rather than reporting alongside the others |
| `V02` | A path in `.files` does not exist on disk | The index promises a document that is not there. Every agent that reads the index to find prior work follows a dead path |
| `V03` | A `.md` under `products/` or `projects/` is not in `.files` | Undeclared output: either a leftover from a previous shape or a document nothing links to. Both are invisible to a reader who starts at `README.md` |
| `V04` | An id does not match `^(wiki\|prd\|prj)\.[a-z0-9][a-z0-9-]*(\.[a-z0-9-]+)?$`, or a product/project id disagrees with its slug | Ids are the only addressing this wiki has. `prd.Checkout` and `prd.checkout` are two things to a matcher and one thing to a reader |
| `V05` | An id disagrees with the path it sits at | A renamed directory with a stale id, or the reverse. Both directions are checked, because either alone lets half a rename through |
| `V06` | Two files share an id | A citation now resolves to two documents, and nothing can say which was meant |
| `V07` | Frontmatter is missing, indented, or its `id` / `summary` / `sources` are absent, disagreeing with `map.json`, or over 160 characters | The three fields are the entire per-file contract. An indented line means the frontmatter is not the flat shape the parser can read, and a parser that silently mis-reads is worse than one that refuses |
| `V08` | A required document is missing — 4 root, 3 per product, 4 per project | The doc set is fixed so that "nothing to report" and "nobody got to it" cannot look the same. A missing file reintroduces exactly that ambiguity |
| `V09` | A `links` or `sources` entry names an id nothing declares | A dangling citation. It looks like support and provides none |
| `V10` | A project document cites an id, or a product or root document cites a file path | The cohesion rule made mechanical. A product document citing a source file has started stating facts of its own instead of framing the projects', and that is the failure the two altitudes exist to prevent |
| `V11` | A product claims a project that does not exist, a project names a product that does not list it, or a project is in neither a product nor `unassigned` | A repository deliberately left out and one nobody noticed must not produce the same file |
| `V12` | A relationship endpoint is not a project, or its confidence is not `high` or `low` | An edge to nowhere renders as an architecture diagram a reader will believe |
| `V13` | `coverage` does not add up | Coverage that was never measured is not coverage. This is the number a reader uses to decide how much of the organization the wiki actually saw |
| `V14` | `<repo-root>/scripts/last-clones-hashes.sh` is missing or holds no `<project> <sha>` lines | The clones are gitignored, so this file is the only committed route back to the commits the wiki cites. Absent, every citation names a commit nobody can obtain |
| `V15` | A project is missing from the record, its hash disagrees with `repo.sha`, or the record names a project `map.json` does not have | Two independent records of one fact. A disagreement means one was fabricated or half-updated, and this check is what makes keeping both worthwhile |
| `V16` | A document under `products/`, or `portfolio.md`, uses the code's vocabulary — an HTTP verb with a path, a `/v1`-style fragment, a source file path, or the words `endpoint`, `route`, `handler`, `middleware`, `CRUD` | The product altitude exists to say what a person can do and whether it works. Written in verbs and paths it becomes a component inventory in which every sentence is true and the product is absent — the one failure here that survives a careful review, because there is nothing to disagree with. Scope is deliberately narrow: `architecture.md` is meant to be technical and `README.md` quotes project summaries verbatim. `API`, `API key`, `webhook`, `SDK`, `agent` and `environment` stay legal, because plenty of products sell exactly those |
| `V17` | A required `##` section is absent from a document | `V08` makes "nothing to report" and "nobody got to it" distinguishable for files; this does it for the sections inside them. Under context pressure the first thing an agent drops is a section nothing checks, which is how a naming rule that had been written down for months was satisfied to the letter and lost in substance. A section with nothing in it states the absence and what was searched |

### What it does not check

Named here because a check nobody built reads exactly like one that passed:

- **That a `sources` path exists in the clone, or that its line range still says what it said.**
  Verifying content needs the clone; `verify-hashes.sh` proves the commit is real, and
  `diff-snapshots.sh` reports which citations moved. Reading them is a human's or an agent's job.
- **That a product document is actually about a product.** `V16` catches the code's vocabulary and
  `V17` catches a missing section. Neither can tell whether the paragraph under
  `## What this product is` describes an offer or lists the components that make it. A document can
  pass both and still be an inventory; that is what the step 8 review is for.
- **That the prose is true.** Nothing can. What the checks buy is that every claim has an address a
  reviewer can follow, and that the addresses resolve. The step 8 review is the answer to the rest.
- **Staleness against the provider.** `generated_at` and `repo.sha` are recorded; comparing them to
  the remote is a refresh run's job, not a validator's.
