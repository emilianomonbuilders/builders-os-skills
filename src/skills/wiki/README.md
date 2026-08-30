# wikify — execution flow

> **This file is documentation, not procedure.** The agent's entrypoint is [SKILL.md](SKILL.md);
> nothing here is loaded at runtime. The installer copies the whole folder, so a copy of this file
> lands in target repos beside the installed `SKILL.md` — read that one, not this one.

The source folder is `wiki/`, the skill's name is `wikify`, and the installed destination comes from
the `name:` frontmatter rather than the folder name: `src/skills/wiki/` becomes
`.claude/skills/wikify/`. Per the `CLAUDE.md` at the root of this repository, fixes belong here and
never in an installed copy.

## The invariant the flow is built around

**No sub-agent writes shared state, and no wave releases until every agent in it has returned.** An
agent writes its own documents and one return file; `map.json`, `open-questions.md` and every root
file belong to the orchestrator, alone. Ten agents run at once.

Both halves are failures this skill has already seen. Two agents that read `map.json` and write it
back lose each other's work, and the loss is silent — the file is valid JSON with one agent's edits
in it. And an agent cannot resolve its outbound calls against interface documents that do not exist
yet: the old flow handled that with an ordering, which could never satisfy two services calling each
other, and which made a project's resolution quality depend on where it happened to sit in a list.

That is why step 4 below is two fan-outs with a hard barrier between them, why step 5 is a third, and
why every barrier is the orchestrator merging return files rather than agents having taken turns.

## The flow

```mermaid
flowchart TD
    START(["wikify invoked"]) --> P1

    subgraph STEP1 ["1 · Preflight"]
        direction TB
        P1["locate self, check tools, verify auth per scope"]
        P1 --> P2{{"ask once: providers, org scope, write target"}}
        P2 --> P3["put .buildersos/ in .gitignore"]
        P3 --> P4{"wiki/map.json present?"}
    end

    STOP1(["stop and report"])
    P1 -.->|"missing tool, partial access, or this repo is the skill's own source"| STOP1
    P3 -.->|"line cannot be added"| STOP1

    P4 -->|"no — first run"| D1
    P4 -->|"yes — refresh"| P5["report what is documented, what is new, what vanished"]
    P5 --> D1

    subgraph STEP2 ["2 · Discovery"]
        direction TB
        D1{"remote scope, or a local folder?"}
        D1 -->|"remote"| D1a["enumerate non-archived repos per provider"]
        D1 -->|"folder"| D1b["copy-local.sh --list — root-level folders only"]
        D1a --> D2["write the map.json skeleton"]
        D1b --> D2
        D2 -->|"remote"| D3["clone-next.sh"]
        D2 -->|"folder"| D3b["copy-local.sh — copy each folder, seal it as one commit"]
        D3 --> D4["clone-last.sh"]
        D4 -.->|"no scripts/last-clones-hashes.sh"| D4a["exits 0 — every project is a first-run"]
        D4 --> D5["diff-snapshots.sh"]
        D4a --> D5
        D3b -->|"clone-last.sh is not run: a folder has no baseline to rebuild"| D5
        D5 --> D6["read intra-repo architecture, then the product signal"]
        D6 --> D7{"an outbound call has two plausible targets?"}
        D7 -->|"yes"| D8{{"ask, and record the answer in map.json"}}
        D7 -->|"no"| D9["write relationships into map.json"]
        D8 --> D9
    end

    D9 --> T1

    subgraph STEP3 ["3 · Taxonomy"]
        direction TB
        T1{"provider-native grouping?"}
        T1 -->|"yes"| T4
        T1 -->|"no"| T2{"naming convention?"}
        T2 -->|"yes"| T4
        T2 -->|"no"| T3{{"ask which projects form which product"}}
        T3 --> T4["one sentence per product: who it is for, what it does for them"]
        T4 --> T5{{"confirm every offer sentence"}}
    end

    T5 --> N0

    N0{"each project's diff status"}
    N0 -->|"unchanged"| N1["not on the roster — its interfaces.md from the last run still counts"]
    N0 -->|"clone-failed"| N2["record in coverage.repos_skipped"]
    N0 -->|"first-run, changed or baseline-unreachable"| N3["on the roster"]
    N3 --> N4["write the delegation plan: roster, waves, batches"]
    N4 --> A1

    subgraph STEP4A ["4a · Interfaces — one wave"]
        direction TB
        A1["batch of up to 10 agents: interfaces.md only, every field of every interface, cross-project claims pending"]
        A1 --> A2["each agent writes its return file last"]
        A2 --> A3["merge the whole returns/4a directory into map.json"]
        A3 --> A4{"validate.sh, filtered to interfaces.md"}
        A4 -->|"findings"| A5["fix before the next batch"]
        A5 --> A4
        A4 -->|"clean"| A6{"roster fully returned?"}
        A6 -->|"batches remaining"| A1
        A6 -->|"returns missing"| A7["retry pool: one more batch, once"]
        A7 --> A3
    end

    A6 -->|"yes"| BAR1[["barrier: every interfaces.md exists or is recorded failed"]]
    BAR1 --> JN["the join, once: normalize every Provided and Consumed table, merge relationships"]
    JN --> RM["keep the remainder: available-and-not-consumed, provided-and-not-consumed, per project"]
    RM --> B1

    subgraph STEP4B ["4b · Documents — one wave"]
        direction TB
        B1["batch of up to 10 agents: overview.md, architecture.md, product.md last"]
        B1 --> B2["each amends its own interfaces.md: resolves-to, shown against returned, offered against used"]
        B2 --> B3["merge the whole returns/4b directory into map.json"]
        B3 --> B4{"validate.sh, filtered to projects/"}
        B4 -->|"findings"| B5["fix before the next batch"]
        B5 --> B4
        B4 -->|"clean"| B6{"roster fully returned?"}
        B6 -->|"batches remaining"| B1
        B6 -->|"returns missing"| B7["retry pool, then coverage.repos_skipped as not-documented"]
        B7 --> B3
    end

    B6 -->|"yes"| BAR2[["barrier: no validate.sh finding names a projects/ path"]]
    BAR2 --> R1

    subgraph STEP5 ["5 · Products — one wave"]
        direction TB
        R1["every product at once, 10 at a time: overview.md, capability-map.md, gaps.md — never the clones"]
        R1 --> R3["merge the whole returns/5 directory into map.json"]
    end

    R3 --> BAR3[["barrier: every product returned"]]
    BAR3 --> K1

    subgraph STEP6 ["6 · Root"]
        K1["orchestrator writes portfolio.md, architecture.md, README.md, coverage — and open-questions.md in one pass from every return"]
    end

    K1 --> V1

    subgraph STEP7 ["7 · Record"]
        direction TB
        V1["validate.sh"] --> V2{"exit 0?"}
        V2 -->|"no"| V3["fix the findings — never commit around them"]
        V3 --> V1
        V2 -->|"yes"| V4["record-hashes.sh — writes the record, stamps the shas, rotates next → last"]
        V4 --> V5["verify-hashes.sh"]
        V5 --> V6{"exit 0?"}
        V6 -->|"no"| V3
        V6 -->|"yes"| V7["branch first, then commit wiki + hash record + .gitignore"]
    end

    V7 --> W1

    subgraph STEP8 ["8 · Review"]
        direction TB
        W1["fresh read-only agent reviews adversarially and writes nothing"]
        W1 --> W2{"triage each finding"}
        W2 -->|"real"| W3["fix it"]
        W2 -->|"wrong"| W4["record why in the run report"]
        W2 -->|"undecidable"| W5["add an open-questions.md entry"]
        W3 --> W6{"anything changed?"}
        W4 --> W6
        W5 --> W6
        W6 -->|"yes"| W7["validate.sh and verify-hashes.sh must be clean again"]
        W7 --> W8["gh pr create --fill"]
        W6 -->|"no"| W8
    end

    W8 --> DONE(["report every incompleteness as a count"])

    classDef ask fill:#ffe082,stroke:#8a6d00,stroke-width:2px,color:#111827
    classDef stop fill:#ffb3b3,stroke:#8b0000,stroke-width:2px,color:#111827
    classDef script fill:#bfdbfe,stroke:#1e40af,stroke-width:2px,color:#111827
    classDef barrier fill:#d8b4fe,stroke:#6b21a8,stroke-width:2px,color:#111827
    class P2,D8,T3,T5 ask
    class STOP1 stop
    class D3,D4,D5,A4,B4,V1,V4,V5,W7 script
    class BAR1,BAR2,BAR3 barrier
```

Amber nodes stop and wait for a person. Blue nodes are scripts. Purple nodes are barriers: a count
the orchestrator waits on, never a human gate. Red is a hard stop with nothing written.

## The eight steps

**1 · Preflight.** Six gates, all hard stops: locate self (and refuse to run against the skill's own
source repo), report tool versions, verify auth and scope per provider — or, for a local folder, that
the path exists and is neither the host repository nor inside it — ask once for everything that
cannot be derived, and get `.buildersos/` into `.gitignore` *before* any clone or copy. Partial
access to a scope is a stop, not a smaller census. The sixth gate is the first-run/refresh split: if
`wiki/map.json` exists it is read and reported before anything is written.

**2 · Discovery.** Enumerate, write the `map.json` skeleton, then run the scripts in order —
`clone-next.sh` clones each repository at the tip of its discovered default branch, `clone-last.sh`
rebuilds the snapshot the existing documents describe from the committed hash record, and
`diff-snapshots.sh` compares the two trees and names the citations that went stale. From a local
folder, `copy-local.sh` replaces both clone steps: it copies each root-level folder of the path the
user gave and seals it into a one-commit repository, which is what lets `diff-snapshots.sh` and
everything after it work unchanged on sources that were never repositories. `clone-last.sh` is not
run in a local run — no remote holds a sealed snapshot, so its baseline is the previous run's
snapshot or nothing. Then read each
repository's architecture and product signal and resolve inter-repository calls. Discovery ends with
a complete `map.json` skeleton and a diff per project, before a single document is written.

**3 · Taxonomy.** Group projects into products by the cheapest rung that works — provider-native
grouping, then naming convention, then ask — recording which rung was used. Then the half that
decides whether the output is product documentation at all: write the one-sentence offer of each
product and confirm it with the user. Code shows what was built; it never shows what it was for, and
every agent after this point is describing part of something.

**4 · Projects.** Two waves of agents, ten at a time, with a hard barrier between them. The roster is
composed once from the `diff/<slug>.json` statuses (table below) and both waves run the same set.

*Wave 4a* writes every project's `interfaces.md` and nothing else — a self-contained reading of one
clone that needs no other repository, which is why a mutual dependency between two services is a
non-event here rather than a cycle to break. It is the widest-reading wave, because `interfaces.md`
carries every field of every interface and, for a user-facing project, every page and what it shows.
*The barrier* releases when every roster project has returned, and the orchestrator then runs the
cross-repository join once, over forty derived and cited interface documents rather than raw greps —
keeping the unmatched remainder on both sides, which is where "this endpoint exists and nothing calls
it" comes from. *Wave 4b* writes `overview.md`, `architecture.md` and `product.md` last, and amends
each project's own `interfaces.md`: the joined edges, and the cross-references between what a page
shows and what its interfaces return.

That is strictly better than the ordering it replaces, not merely faster: under a single sequential
pass the first project resolved its calls against nothing and only the last saw a complete picture.
Nobody would choose that. No agent writes `map.json` or `open-questions.md` — each leaves a return
file, written last, and the orchestrator folds the whole returns directory in at every barrier. The
delegation plan at `.buildersos/wikify/delegation-plan.md` holds the roster, the batches and a
revision log, because a plan that stops being true half-way through a run is the normal case and
dispatching the rest of it is the failure.

**5 · Products.** A hard barrier first: nothing starts until `validate.sh` reports no finding whose
subject begins with `projects/`. Product and root findings at this point are expected and are not
the signal. Then every product's agent at once, given the project documents and `map.json` but **not
the clones** — so a product agent structurally cannot introduce a new fact. They have no ordering
constraint of any kind, and were sequential before only because everything was.

**6 · Root.** The orchestrator writes `portfolio.md`, `architecture.md` (the mermaid landscape and
edge table, straight from `map.json` `relationships`), `README.md` and the `coverage` block itself.
`open-questions.md` is generated here in one pass from the questions in every return file, sorted by
id so the output does not depend on the order the batches ran in {D} which is how concurrent appends
to one file became a problem that does not exist rather than one scheduled around. This is assembly, not investigation; `generated_at` is left alone for step 7
to stamp.

**7 · Record.** `validate.sh` must exit 0, then `record-hashes.sh` writes the hash record, stamps the
shas into `map.json` and rotates `next/` into `last/`, then `verify-hashes.sh` must exit 0 — it
proves each recorded sha is a real commit checked out on disk. Then branch first and commit. No pull
request yet.

**8 · Review.** One fresh sub-agent with clean context reviews the finished wiki against a 27-item
prompt and writes nothing {D} and it stays one agent deliberately, because the defects a parallel run
produces are seams between documents written without sight of each other, and a reviewer handed a
slice cannot see a seam. It is told the run was parallel and handed the delegation plan, so it knows
which documents were written blind to which others; items 18 to 24 are the failures fan-out
introduces, and the last three are the ways a field table passes every check and says nothing.
Every finding is triaged: fixed, refuted on the record, or turned into an open question. If anything changed, the validator and the hash verifier run again and must be clean
before the PR opens.

## How a diff status routes a project

| Status | Meaning | What the project's agents do |
|---|---|---|
| `first-run` | no previous snapshot | full pass, all four documents, split across the two waves |
| `unchanged` | identical trees | **no agent is spawned, in either wave** |
| `changed` | paths moved | surgical edit, driven by `stale_sources` |
| `baseline-unreachable` | the recorded commit is gone | full pass, and say so in the documents |
| `clone-failed` | no `next` tree to read | counted in `coverage.repos_skipped`, before the roster is composed |

## The scripts

Every script takes `--wiki DIR` (default `./wiki`) and derives the repository root as its parent.
Exit codes are uniform: `0` clean, `1` internal error, `2` usage, `3` findings or failures.

| Script | Step | Role |
|---|---|---|
| `clone-next.sh` | 2 | discover each default branch, clone its tip, write `repo.default_branch` back |
| `clone-last.sh` | 2 | rebuild the snapshot the documents describe; exits 0 on a first run |
| `copy-local.sh` | 2 | the other way in: census a folder, copy each root-level project, seal it |
| `diff-snapshots.sh` | 2 | per-project status, changed paths, and `stale_sources`; never exits 3 |
| `validate.sh` | 4a, 4b, 5, 7, 8 | 19 checks that `map.json` and the filesystem agree; read-only |
| `record-hashes.sh` | 7 | write the hash record, stamp the shas, rotate `next/` → `last/` |
| `verify-hashes.sh` | 7 | prove every recorded sha is a real commit on disk |

`diff-snapshots.sh` is the only one that routes behaviour rather than gating it, which is why it never
exits 3. `validate.sh` runs five times: filtered to `interfaces.md` at the wave-4a barrier, filtered
to `projects/` at the wave-4b barrier, the same filter at the step-5 barrier, as the step-7 commit
gate, and again after any step-8 fix. It is read-only, so a barrier can afford it; it has to be read
filtered, because a mid-run wiki is incomplete by construction.

## Where the run blocks on a person

- **Preflight** — providers, org/group/project scope, and confirmation this repo is the write target,
  asked in one prompt rather than step by step.
- **Preflight** — consent before installing any missing CLI.
- **Discovery** — an outbound call with two equally plausible providers. The tie is never broken by
  picking the first candidate; the answer goes into `map.json` so the next run does not re-ask.
- **Taxonomy** — the third rung, when neither provider grouping nor naming convention resolves a
  project into a product.
- **Taxonomy** — the one-sentence offer of every product, confirmed one at a time.
- **The wave-4a barrier** — a tie the join surfaces that discovery did not. Both projects are held
  out of wave 4b until it is broken, and the answer goes into `map.json` like any other.

## Read next

| To | Read |
|---|---|
| Know what to write, where, and in what shape | [references/expected-output.md](references/expected-output.md) |
| Run the traversal, in full detail | [references/workflow.md](references/workflow.md) |
| Understand each script and each check | [references/scripts.md](references/scripts.md) |
