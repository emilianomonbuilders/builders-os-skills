# onboard — execution flow

> **This file is documentation, not procedure.** The agent's entrypoint is [SKILL.md](SKILL.md);
> nothing here is loaded at runtime. The installer copies the whole folder, so a copy of this file
> lands in target repos beside the installed `SKILL.md` — read that one, not this one.

This skill writes to a live server. Steps 2, 5 and 6 change what a real organization is licensed to
consume and what content it is served. Per the `CLAUDE.md` at the root of this repository, never
exercise it against a production `BUILDERSOS_TOKEN` to see what happens — point it at a local server
on port 8848 with its own database, or run the validator offline against a hand-built `onboarding/`
fixture.

## The invariant the flow is built around

**Nothing is written to the server without a confirmed proposal, and nothing is confirmed without
being recorded.** Every server response goes into `manifest.json` as it returns, not summarized at
the end — a run that dies between the publish and the activate leaves a published-but-unserved
version that looks exactly like a server bug.

The operator is the control here, not a review afterwards. By the time step 8's reviewer runs, the
packages are already set and the versions already activated, so the seven checkpoints are where every
decision that matters is actually made. `activate` has no inverse.

## The flow

```mermaid
flowchart TD
    START(["onboard invoked"]) --> P1

    subgraph STEP1 ["1 · Preflight"]
        direction TB
        P1["curl, jq, git, and BUILDERSOS_TOKEN presence — never its value"]
        P1 --> P2["choose base URL, then GET /health"]
        P2 --> P3["GET /auth/me — org, roles, platform_admin"]
        P3 --> P4["put .buildersos/ in .gitignore"]
        P4 --> P5{"onboarding/manifest.json exists?"}
        P5 -->|"yes"| P6["diff the manifest against GET /admin/org-packages and report first"]
        P5 -->|"no"| C1
        P6 --> C1{{"C1 — base URL, and consent to install anything missing"}}
    end

    P1 -.->|"tool missing, or token unset"| STOP1(["stop and report"])
    P2 -.->|"unreachable"| STOP1
    P3 -.->|"401 or 403"| STOP1
    P4 -.->|"line cannot be added"| STOP1

    C1 --> G1

    subgraph STEP2 ["2 · Packages"]
        direction TB
        G1["derive the universe from GET /admin/orgs/{id}/view — there is no GET /admin/packages"]
        G1 --> G2["offer one block per package, by theme"]
        G2 --> C2{{"C2 — which packages the org consumes, asked in one prompt"}}
        C2 --> G3["PUT /admin/org-packages — full replacement, complete list"]
        G3 --> G4["read back and verify mode and packages"]
    end

    G4 --> N1

    subgraph STEP3 ["3 · Namespace"]
        direction TB
        N1["GET /admin/namespaces and GET /admin/orgs/{id}/chain"]
        N1 --> C3{{"C3 — one namespace, decided once, reuse versus create"}}
        C3 -->|"reuse"| N4["record target, kind, chain"]
        C3 -->|"create"| N2{"platform_admin?"}
        N2 -->|"no"| N3["say so here, not at the failing call"]
        N2 -->|"yes"| N5["POST /admin/namespaces — inert until chained"]
        N5 --> N6["PUT /admin/orgs/{id}/chain — full replacement, chain[0] must be the org's own"]
        N6 --> N4
        N3 --> N4
    end

    N4 --> C4

    subgraph STEP4 ["4 · Analyze"]
        direction TB
        C4{{"C4 — the git clone commands; this checkpoint presents nothing, it asks"}}
        C4 --> A1["shallow clone each repo, record its sha"]
        A1 --> A2{"clone failed?"}
        A2 -->|"yes"| A3["record in coverage.repos_skipped and raise an open question"]
        A2 -->|"no"| A4["derive the org's reality, cheap and wide"]
        A3 --> A4
    end

    A4 --> S1

    subgraph STEP5 ["5 · Customize — one resource at a time"]
        direction TB
        S1["read the resource's active content via GET /admin/versions/{id}"]
        S1 --> S2{"verdict"}
        S2 -->|"unchanged"| S3["record the sources searched, write nothing"]
        S2 -->|"heavy"| S4["surface in ## Warnings first, full plan"]
        S2 -->|"customized"| C5
        S4 --> C5{{"C5 — accept, decline or amend, with the evidence shown"}}
        C5 -->|"declined"| S3
        C5 -->|"accepted"| S5["POST .../fork?to_namespace&from_namespace"]
        S5 -.->|"409 — a previous run got this far"| S6
        S5 --> S6["POST .../versions — inherits nothing"]
        S6 --> S7["POST /admin/versions/{id}/publish"]
        S7 --> S8["POST /admin/versions/{id}/activate"]
        S8 --> S9{"resources remaining?"}
        S3 --> S9
        S9 -->|"yes"| S1
    end

    S9 -->|"no"| E1

    subgraph STEP6 ["6 · Create"]
        direction TB
        E1["draft what the repositories showed the kit does not cover"]
        E1 --> C6{{"C6 — create or skip, per resource"}}
        C6 -->|"skip"| E4
        C6 -->|"create"| E2["POST /admin/items — always pass namespace or org_id"]
        E2 --> E3["publish, then activate"]
        E3 --> E4{"resources remaining?"}
        E4 -->|"yes"| E1
    end

    E4 -->|"no"| V1

    subgraph STEP7 ["7 · Validate"]
        direction TB
        V1["scripts/validate.sh"] --> V2{"exit 0?"}
        V2 -->|"no"| V3["fix the findings"]
        V3 --> V1
    end

    V2 -->|"yes"| W1

    subgraph STEP8 ["8 · Review"]
        direction TB
        W1["one fresh agent, given the documents but not the conversation — it reports only"]
        W1 --> W2{"finding has a concrete failure scenario?"}
        W2 -->|"no"| W3["inadmissible — dropped and counted"]
        W2 -->|"yes"| W4{"adjudicate"}
        W4 -->|"rejected"| W5["record the reason"]
        W4 -->|"deferred"| W6["record the reason and an open question"]
        W4 -->|"confirmed"| W7["record the action"]
        W3 --> W8
        W5 --> W8
        W6 --> W8
        W7 --> W8{{"C7 — does the judgement hold, before the PR opens"}}
    end

    W7 -.->|"a content change re-enters the proposal loop"| S1
    W8 --> Z1["re-run validate.sh after any confirmed fix"]
    Z1 --> Z2["branch first, commit onboarding + .gitignore, gh pr create --fill"]
    Z2 --> DONE(["report the incompleteness as counts"])

    classDef ask fill:#ffe082,stroke:#8a6d00,stroke-width:2px,color:#111827
    classDef stop fill:#ffb3b3,stroke:#8b0000,stroke-width:2px,color:#111827
    classDef write fill:#f5b8dd,stroke:#8b1a5e,stroke-width:2px,color:#111827
    classDef script fill:#bfdbfe,stroke:#1e40af,stroke-width:2px,color:#111827
    class C1,C2,C3,C4,C5,C6,W8 ask
    class STOP1 stop
    class G3,N5,N6,S5,S6,S7,S8,E2,E3 write
    class V1,Z1 script
```

Amber nodes are the seven checkpoints — the run stops and waits. Pink nodes write to the server.
Blue is the validator. Red is a hard stop with nothing written.

## The eight steps

**1 · Preflight.** Six gates, cheapest first: tool versions and token *presence* (never its value),
the base URL, `GET /health` to separate unreachable from rejected, `GET /auth/me` for the org and
privileges, and `.buildersos/` into `.gitignore` — the one committed write outside `onboarding/`. The
org comes from the token, never from a git remote. If `onboarding/manifest.json` exists, it is read
and diffed against `GET /admin/org-packages` before anything is proposed: the manifest is what this
skill believes, the server is what is true, and a disagreement is the first thing the operator needs
to know.

**2 · Packages.** There is no endpoint that lists packages, so the universe is derived from the
chain-resolved catalog. Packages are offered by theme, one block each, and asked for in one prompt.
`PUT /admin/org-packages` is then sent as a **complete list** — it is a delete-all-then-insert, and
`{"packages": []}` means allow-**all**, not deny-all. Declined packages are recorded with their
rationale, because *declined* and *never offered* must not look the same later.

**3 · Namespace.** Decided once, before any customization, and never re-asked. Reusing the
organization's own namespace is ordinary and needs no privilege. Creating one makes a
platform-owned vertical, needs `platform_admin`, and changes nothing on its own — a namespace outside
the resolution chain is inert, and inserting it is a second `platform_admin` call. `chain[0]` must be
the org's own namespace, and dropping `builders` removes every standard resource at once.

**4 · Analyze.** The operator supplies the `git clone` commands; repositories are never inferred from
a provider listing. Each is shallow-cloned and its sha recorded. A clone that fails is recorded,
reported, counted in `coverage.repos_skipped` and raised as an open question — never quietly absent.
Reading is cheap and wide, not deep: manifests whole or not at all, generated code never treated as
intent, truncated listings declared as lower bounds.

**5 · Customize.** One resource at a time, over everything in the allowed packages. Every resource in
scope gets a manifest entry whatever the verdict — `unchanged`, `customized`, or `heavy`. Warnings
come before detail, and the evidence is shown rather than summarized: a verdict nobody can check is a
verdict nobody can decline. An accepted resource is four calls in order — fork, new version, publish,
activate — each recorded as it returns. A fork alone serves nothing, publish is not activate, and a
new version inherits nothing.

**6 · Create.** Only after step 5, because a new resource proposed before the existing ones were read
is usually one of them under a different name. Draft, show, ask, then create, publish and activate.
`POST /admin/items` must always carry `namespace` or `org_id`: omitting both writes into `builders`,
served to every organization, and returns `200`.

**7 · Validate.** `scripts/validate.sh` must exit 0. It also runs mid-run — after step 2, and again
after every few resources — because a finding found at the end is a finding found after the writes.
Nothing is committed yet.

**8 · Review.** One fresh agent, given the manifest, the documents and the clone paths but **not the
conversation**, so it cannot inherit the run's own conclusions. It reports and decides nothing. Every
finding needs a concrete failure scenario or it is inadmissible and counted as dropped. Each
admissible finding is confirmed with an action, rejected with a reason, or deferred with a reason and
an open question — and a confirmed finding that changes content re-enters C5 or C6 as a new proposal
rather than being fixed in place. Then the validator runs again, then branch, commit and PR.

## The seven checkpoints

| # | Step | What is presented | What is decided |
|---|---|---|---|
| C1 | 1 Preflight | tool and token findings, the `/health` result, the resolved org and privileges | the base URL, and consent to install anything missing |
| C2 | 2 Packages | one block per package, with its agents, skills and workflows | which packages the org is licensed to consume |
| C3 | 3 Namespace | the namespaces visible, the current chain, what reuse versus create costs | one namespace, decided once |
| C4 | 4 Analyze | nothing — this checkpoint is a request | the `git clone` commands |
| C5 | 5 Customize | per resource: verdict, rationale, `<clone-slug>/<path>:<lines>` evidence, the exact change — warnings first | accept, decline or amend, per resource |
| C6 | 6 Create | each drafted resource: kind, package, slug, frontmatter, body, evidence | create or skip, per resource |
| C7 | 8 Review | the findings, the adjudication of each, and what is being done | whether the judgement holds, before the PR |

Three rules hold at all seven: never proceed on silence, an approval at one checkpoint is not an
approval at the next, and present the evidence rather than the conclusion.

## Every call that changes state

| Call | Step | What makes it dangerous |
|---|---|---|
| `PUT /admin/org-packages` | 2 | full replacement, not a merge — delete-all-then-insert. `[]` means allow-**all**. A mistyped name returns `200` and entitles nothing |
| `POST /admin/namespaces` | 3 | needs `platform_admin`; creates a platform-owned vertical that serves nothing until it is chained |
| `PUT /admin/orgs/{id}/chain` | 3 | full replacement; needs `platform_admin`; `422` unless `chain[0]` is the org's own namespace |
| `POST .../fork` | 5 | query params only, body ignored; revision 1 is a **draft**; `409` if the destination already forked |
| `POST .../versions` | 5 | inherits nothing — omit `frontmatter` or `references` and they are gone |
| `POST /admin/versions/{id}/publish` | 5, 6 | published is not served; `changelog` must be non-blank; re-publishing is `409` |
| `POST /admin/versions/{id}/activate` | 5, 6 | `active_version_id` is a single **global** column with no de-activate route — it changes what every organization sees |
| `POST /admin/items` | 6 | omitting both `namespace` and `org_id` writes into `builders`, and returns `200` |

## The validator

One script, by design — everything else this skill does is judgement, and a shell script is a bad
place to keep judgement. `scripts/validate.sh` takes `--dir DIR` (default `onboarding`), `--json` and
`--live`. It reads, never writes, and never calls anything but `GET`.

| Mode | What it compares |
|---|---|
| offline (default) | the manifest against itself and the filesystem — 17 checks, `V01`–`V17`, in both directions |
| `--live` | adds six checks that compare the manifest to the **server**: org identity, entitlement and mode, per-resource `active_version_id`, the chain, collisions, and whether a recorded `item_id` is being served out of `builders` |

| Exit | Meaning |
|---|---|
| `0` | clean |
| `1` | internal error — `jq` missing, temp directory unavailable, or `--live` without `curl` or a token |
| `2` | usage error |
| `3` | findings, listed on stdout |

A `--live` that cannot run exits `1`, not `3`: a check that could not run must never read as a check
that passed. Offline, the validator needs no server and no token — only an `onboarding/` directory
with a `manifest.json` and its five documents.

## Read next

| To | Read |
|---|---|
| Run the onboarding, in full detail | [references/workflow.md](references/workflow.md) |
| Know the `/admin` contract: endpoints, bodies, errors, permissions | [references/api.md](references/api.md) |
| Know what to write, where, and in what shape | [references/expected-output.md](references/expected-output.md) |
| Understand each check and why it exists | [references/scripts.md](references/scripts.md) |
