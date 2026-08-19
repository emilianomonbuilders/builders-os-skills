# Scripts

One script. Everything else this skill does is judgment, and a shell script is a bad place to keep
judgment — an earlier version had seventeen of them, and most were arithmetic that existed only
because many agents wrote at once.

```
scripts/
└── validate.sh    does map.json describe the wiki that is actually on disk?
```

## `validate.sh`

### What it does

`map.json` claims what the wiki contains: which files exist, what id each one carries, which
products own which projects, which projects call which. `validate.sh` checks that claim against the
filesystem **in both directions** and reports every disagreement.

It reads. It never writes, never fixes, and never touches a repository being documented.

### How to use it

```sh
scripts/validate.sh                      # the wiki in the current directory
scripts/validate.sh --wiki path/to/wiki  # somewhere else
scripts/validate.sh --json               # findings as a JSON array
```

| Exit | Meaning |
|---|---|
| `0` | clean |
| `1` | internal error — `jq` missing, temp directory unavailable |
| `2` | usage error |
| `3` | findings, listed on stdout |

Run it at the end of step 7 in [workflow.md](workflow.md). **It must exit 0 before anything is
committed.** Fix the findings; do not publish around them. A check that can fail is only worth
having if nothing ships when it does.

Run it mid-run too, after every few project agents. A finding caught after two projects is a
two-minute fix; the same finding caught after forty means every agent since has been resolving its
outbound calls against a wiki that was already wrong.

Requires `jq` 1.6+ and POSIX `awk`. No Python, no Node.

### What it checks, and why each check exists

Every check is a failure that reads as success when nobody looks for it. That is the bar for being
in this list.

| Check | Fails when | Why it matters |
|---|---|---|
| `V01` | `map.json` is missing, unparseable, or lacks `schema`, `products`, `projects`, `files`, `coverage` | Nothing else can be checked without it, so this one stops the run rather than reporting alongside the others |
| `V02` | A path in `.files` does not exist on disk | The index promises a document that is not there. Every agent that reads the index to find prior work follows a dead path |
| `V03` | A `.md` under `products/` or `projects/` is not in `.files` | Undeclared output: either a leftover from a previous shape or a document nothing links to. Both are invisible to a reader who starts at `README.md` |
| `V04` | An id does not match `^(wiki\|prd\|prj)\.[a-z0-9][a-z0-9-]*(\.[a-z0-9-]+)?$`, or a product/project id disagrees with its slug | Ids are the only addressing this wiki has. `prd.Checkout` and `prd.checkout` are two things to a matcher and one thing to a reader |
| `V05` | An id disagrees with the path it sits at | A renamed directory with a stale id, or the reverse. Both directions are checked, because either alone lets half a rename through |
| `V06` | Two files share an id | A citation now resolves to two documents, and nothing can say which one was meant |
| `V07` | Frontmatter is missing, indented, or its `id` / `summary` / `sources` are absent, disagreeing with `map.json`, or over 160 characters | The three fields are the entire per-file contract. An indented line means the frontmatter is not the flat shape the parser can read, and a parser that silently mis-reads is worse than one that refuses |
| `V08` | A required document is missing — 3 root, 3 per product, 4 per project | The doc set is fixed so that "nothing to report" and "nobody got to it" cannot look the same. A missing file reintroduces exactly that ambiguity |
| `V09` | A `links` or `sources` entry names an id nothing declares | A dangling citation. It looks like support and provides none |
| `V10` | A project document cites an id, or a product or root document cites a file path | This is the cohesion rule made mechanical. A product document citing a source file has started stating facts of its own instead of framing the projects', and that is the failure the two altitudes exist to prevent |
| `V11` | A product claims a project that does not exist, a project names a product that does not list it, or a project is in neither a product nor `unassigned` | A repository deliberately left out and one nobody noticed must not produce the same file |
| `V12` | A relationship endpoint is not a project, or its confidence is not `high` or `low` | An edge to nowhere renders as an architecture diagram that a reader will believe |
| `V13` | `coverage` does not add up: `repos_documented` disagrees with the project count, or the three numbers do not sum | Coverage that was never measured is not coverage. This is the one number a reader uses to decide how much of the organization the wiki actually saw |

### What it does not check

Named here because a check nobody built reads exactly like one that passed:

- **That a `sources` path exists in the clone, or that its line range still says what it said.**
  Verifying it needs the clone at the recorded `sha`, and clones are disposable. The `repo.sha` in
  `map.json` is what makes a citation reproducible by hand.
- **That the prose is true.** Nothing can. What the checks buy is that every claim has an address a
  reviewer can follow, and that the addresses resolve.
- **Staleness.** `generated_at` and `repo.sha` are recorded, and comparing them against the
  provider is a refresh run's job, not a validator's.
