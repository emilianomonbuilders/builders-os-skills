# Workflow

Eight steps. Work them in order; each one's output is the next one's input.

```
- [ ] 1  Preflight   environment, token, base URL, identity, org, privileges, .gitignore
- [ ] 2  Packages    offer the thematic catalog, confirm, PUT /admin/org-packages
- [ ] 3  Namespace   decide once, before any customization
- [ ] 4  Analyze     clone the repositories the operator names, derive the org's reality
- [ ] 5  Customize   per-resource proposal, confirm, fork -> version -> publish -> activate
- [ ] 6  Create      propose new resources, confirm, create -> publish -> activate
- [ ] 7  Validate    scripts/validate.sh must exit 0
- [ ] 8  Review      a fresh agent reports; the orchestrator judges every finding
```

Endpoint shapes, error envelopes and permissions are in [api.md](api.md). The manifest schema is in
[expected-output.md](expected-output.md), and what `validate.sh` checks is in [scripts.md](scripts.md).

## Critical: nothing is written without a confirmed proposal

**Every server write is preceded by a proposal the operator accepted, and followed by a
`manifest.json` entry holding the ids the server returned.** Not a summary at the end — the entry
goes in as each call returns.

Three reasons, all of them failures this ordering prevents:

1. **`PUT /admin/org-packages` is a full replacement.** A re-run that does not first read the
   existing manifest and the current entitlement silently revokes every package it forgot to
   re-send.
2. **A write with no record is indistinguishable from one that never happened.** The fork, the
   draft, the publish and the activate are four calls; a run that dies between the third and fourth
   leaves a published-but-unserved version that looks exactly like a bug in the server.
3. **`activate` has no inverse.** There is no de-activate route, and `deprecate` refuses on the
   active version. Serving the wrong revision is corrected by activating another one, which requires
   knowing which one was there before.

### The seven checkpoints

The operator is the control on this skill. A reviewer runs at step 8, but it only reports — it decides
nothing, and by the time it runs the packages are already set and the versions activated. Every
decision that matters is the operator's to make *before* the call, at one of these seven points:

| # | Step | What is presented | What is being decided |
|---|---|---|---|
| C1 | 1 Preflight | tool and token findings, the `/health` result, the resolved org and privileges | the base URL, and consent to install anything missing |
| C2 | 2 Packages | one block per package, listing its agents, skills and workflows with descriptions | which packages the org is licensed to consume |
| C3 | 3 Namespace | the namespaces visible, the current chain, and what reuse versus create costs | one namespace, decided once and never re-asked |
| C4 | 4 Analyze | nothing — this checkpoint is a request | the `git clone` commands for the repositories to read |
| C5 | 5 Customize | per resource: verdict, rationale, the `<clone-slug>/<path>:<lines>` evidence, and the exact change. Warnings first | accept, decline or amend — per resource |
| C6 | 6 Create | each drafted resource: kind, package, slug, frontmatter, body, evidence | create or skip — per resource |
| C7 | 8 Review | the reviewer's findings, the adjudication of each, and what is being done about the confirmed ones | whether the judgement holds, before the PR opens |

Three rules hold at all seven:

- **Never proceed on silence.** No answer is not approval. The run stops and waits.
- **An approval at one checkpoint is not an approval at the next.** C2 does not authorize C5, and
  accepting one resource at C5 does not accept the next. Consent is per checkpoint and per resource.
- **Present the evidence, not the conclusion.** At C5 and C6 the operator sees the citations the
  verdict rests on, not a summary of them. A verdict nobody can check is a verdict nobody can
  decline, and `validate.sh` cannot tell a well-formed citation from a relevant one — only the
  operator can, and only if they are shown it.

---

## 1. Preflight

Nothing is read from the server and nothing is written until all six of these hold. They are ordered
cheapest-first so a missing tool is reported before a network call is attempted.

**1. Environment.** Check the tooling and the credential before anything else, and report what was
found:

```sh
curl --version    # required for every API call
jq --version      # 1.6+, required by validate.sh and for reading responses
git --version     # 2.27+, shallow clone in step 4
printf 'BUILDERSOS_TOKEN: %s\n' "${BUILDERSOS_TOKEN:+set}"
```

That last line prints `set` or nothing. **Test for presence, never print the value.** The token is a
30-day credential; echoing it puts it in a transcript, and writing it into `manifest.json` puts it in
git history.

When `BUILDERSOS_TOKEN` is unset, say so and point at `POST /auth/token` ([api.md](api.md)) so the
operator can obtain one themselves. Do not ask them to paste a credential into the conversation.

When a tool is missing, print the exact install command and **ask before running it** — installing
software is a side effect the operator owns. Stop on any of these. A run that continues without
`curl` fails later and further from the cause.

**2. Base URL.** Production is `https://os-api.platformbuilders.io`; local is
`http://127.0.0.1:8848`. There is no path prefix. Confirm reachability first:

```sh
curl -sS -o /dev/null -w '%{http_code}\n' "$BASE/health"
```

`/health` is public, so it separates "server unreachable" from "token rejected" — a distinction a
`401` on the first authenticated call cannot make.

**3. The token works.**

```sh
curl -sS -H "Authorization: Bearer $BUILDERSOS_TOKEN" "$BASE/auth/me"
```

A `401` means absent, malformed or expired. A `403` means the token is valid but the principal is
suspended or holds no grants. Report which one, because the remedies are different and the operator
cannot tell them apart from "it didn't work".

**4. Identity, org and privileges.** `GET /auth/me` gives `org`, `roles` and `permissions`. That is
the org — never infer it from a git remote or a repository name.

Record whether any role is `platform_admin`. It decides what this run can do at all:

| Wanted | Needs |
|---|---|
| set the org's packages | `org:packages:manage` — `org_admin` has it |
| fork, draft, publish, activate in the org's own namespace | `org_admin` is enough |
| create a namespace, edit any resolution chain | `platform_admin`, and nothing less |

If the operator wants a new namespace or a chain change and the token is not `platform_admin`, say so
in step 3 rather than discovering it at the failing call.

**5. `.gitignore` before any clone.** `.buildersos/` must be ignored:

```sh
grep -qx '.buildersos/' .gitignore || printf '.buildersos/\n' >> .gitignore
```

This is a safety gate, not tidiness. A clone puts another team's proprietary source inside this
repository, and a commit vendors it into the history permanently, where removing it is a rewrite. If
the line cannot be added, stop.

**6. Is this a re-run?** If `onboarding/manifest.json` exists, read it and report, before proposing
anything: which packages are already allowed, which namespace was chosen, which resources already
carry a `customized` verdict, and which carried `heavy` and were declined. Then read
`GET /admin/org-packages` and compare — the manifest is what this skill believes, the server is what
is true, and a disagreement is the first thing the operator needs to know.

---

## 2. Packages

Packages are the unit the server enforces, and they are thematic — `core`, `backend`, `frontend`,
`data`, `qa`, `platform`, `architecture`. One package spans all four kinds, so this single pass
covers agents, skills, workflows and rules together.

**1. Derive the universe.** There is no `GET /admin/packages`:

```sh
curl -sS -H "Authorization: Bearer $BUILDERSOS_TOKEN" "$BASE/admin/orgs/$ORG_ID/view" > view.json
jq -r '[.[].package] | unique[]' view.json
```

`/view` is the org's chain-resolved catalog and the only listing carrying `name` and `description`.
It does **not** apply entitlement, which is exactly right here: the question is what this org
*could* have. Read the current state alongside it:

```sh
curl -sS -H "Authorization: Bearer $BUILDERSOS_TOKEN" "$BASE/admin/org-packages?org_id=$ORG_ID"
```

**2. Offer them by theme.** One block per package, listing its agents, skills and workflows with
their descriptions, so the operator judges the theme rather than the inventory:

```sh
jq -r --arg p core '.[] | select(.package == $p)
       | "  \(.kind)  \(.slug)  -  \(.description)"' view.json
```

Say plainly, before asking: **customization comes later, and only the overall theme each package
tackles should decide this.** An operator who starts weighing whether a specific agent's prompt fits
their stack is answering step 5's question at step 2, with none of step 4's evidence.

Ask for all packages in one prompt. Record the rationale for each declined package — "declined" and
"never offered" must not look the same later.

**3. Apply, after confirmation.**

```sh
curl -sS -X PUT -H "Authorization: Bearer $BUILDERSOS_TOKEN" "$BASE/admin/org-packages" \
     -d "{\"org_id\": $ORG_ID, \"packages\": [\"core\",\"backend\"]}"
```

Three checks before sending, each guarding a failure that returns `200`:

- **Every name must be in the derived universe.** The server does not validate package names. A typo
  succeeds and entitles the org to nothing.
- **An empty list means allow-all, not deny-all.** Zero rows is the default-allow state. If the
  operator's intent is "almost nothing", send the packages they want; there is no way to send
  "none", and an empty array grants everything.
- **Send the complete list.** This is a replacement, not a merge.

Then read it back and confirm `mode` and `packages` are what was intended. Write
`packages.universe`, `allowed`, `declined`, `mode` and `applied_at` into the manifest.

---

## 3. Namespace

Decide this **once**, before the first customization, and never re-ask. Every fork and every
creation in steps 5 and 6 lands in the namespace chosen here.

**1. What already exists.**

```sh
curl -sS -H "Authorization: Bearer $BUILDERSOS_TOKEN" "$BASE/admin/namespaces"
curl -sS -H "Authorization: Bearer $BUILDERSOS_TOKEN" "$BASE/admin/orgs/$ORG_ID/chain"
```

The org already has its own namespace — generated at provisioning, slug equal to the org's slug at
that moment, and immutable since. It is the default fork destination and needs no setup.

Visibility is scoped: an org actor sees its own namespace plus the ones in its chain. **A short list
is not proof the server has few namespaces**, so do not present it as the complete set unless the
token is `platform_admin`.

**2. Reuse or create.** Reusing the org's own namespace is the ordinary answer and needs no
privilege. Creating one is a different thing than it sounds:

- `POST /admin/namespaces` creates a **platform-owned vertical** (`owner_org_id: null`), not an org
  namespace. There is no manual path to an org namespace.
- It requires `platform_admin`, and so does inserting it into the chain afterwards.
- **Creating it changes nothing on its own.** A namespace outside the chain is inert.

**3. State the precedence rule plainly**, because the usual mental model is wrong in one specific
way. A new namespace does outrank `builders`. It can **never** outrank the org's own namespace,
because `PUT /admin/orgs/{id}/chain` refuses any chain whose position 0 is not the org's own:

```
o namespace próprio da org ('acme') deve ser o topo da cadeia.
```

There is no ordering in which a vertical shadows the org's own customizations. If the operator wants
customizations to win, they already do.

`builders` is not implicitly appended — `{"chain":["acme"]}` is legal and means the org consumes
nothing but its own content. Say what dropping `builders` costs before doing it: every standard
resource disappears from that org's catalog at once.

Record `target`, `kind`, `created`, `chain` and `chain_changed`.

---

## 4. Analyze

**1. Ask for the clone commands, in one prompt.** The operator names the repositories; do not infer
them from an organization or a provider listing. Ask for the `git clone` commands themselves, so the
URLs and any auth they already work with come along.

**2. Clone shallow, into `.buildersos/onboard/clones/<slug>/`:**

```sh
git clone --depth 1 --filter=blob:none "$url" ".buildersos/onboard/clones/$slug"
git -C ".buildersos/onboard/clones/$slug" rev-parse HEAD    # record as clones[].sha
```

Run these from the repository root. The `sha` is what makes every citation reproducible after the
clone is deleted, so a missing one turns every `sources` entry for that repository into an
unverifiable string.

A clone that fails is recorded, reported, counted in `coverage.repos_skipped` with the reason, and
raised in `open-questions.md`. It is never quietly absent.

**3. Derive the org's reality.** Cheap and wide, not deep: the tree listing, entrypoints, manifests,
CI configuration, and whatever states the stack. Enough to judge whether a resource's guidance
matches how this organization actually builds.

- **Read a manifest whole or not at all.** `package.json`, `go.mod`, `pom.xml`, `Cargo.toml`,
  `pyproject.toml`. A dependency list built from half a file looks exactly like a complete one, and
  nothing downstream can tell the difference.
- **Never treat generated code as intent.** `*_pb.go`, `*.generated.*`, anything under `vendor/`,
  `node_modules/`, `dist/`, `build/`, or with `Code generated ... DO NOT EDIT` on line one. Cite the
  generator's configuration instead.
- If a tree listing was truncated, record it. Every count derived from it is a lower bound and the
  proposals that use it must say so.

The output of this step is evidence, not prose: for each resource that step 5 will consider, the
`<clone-slug>/<path>:<lines>` hits that bear on it.

---

## 5. Customize

One resource at a time, over the resources in the allowed packages. Read
`GET /admin/orgs/$ORG_ID/view` for the list, and `GET /admin/versions/{id}` for what a resource
currently says.

**Every resource in scope gets an entry**, whatever the verdict. An entry with `verdict: unchanged`
is a finding; dropping it makes "looked at and fine" identical to "never looked at".

### The proposal

Per resource: the verdict, the rationale, the evidence, and — for anything but `unchanged` — the
concrete change.

| Verdict | Means | Obliges |
|---|---|---|
| `unchanged` | read, searched, nothing about this org requires a change | `sources` citing what was searched; no write; every id `null` |
| `customized` | a bounded edit fits | the four calls below; all four ids recorded |
| `heavy` | the change is large enough that a fork is a rewrite | the full plan, surfaced in `## Warnings` **first**, and applied only if accepted |

**Warnings go before detail.** If any resource is `heavy`, `resources.md` opens with the count and
the list, above the per-resource sections. A warning placed after forty proposals has already been
scrolled past. State the same count in the conversation before walking through the proposals.

**An `unchanged` verdict is presented with what was searched, not just with its conclusion.** This is
checkpoint C5 doing its job: shown the citations, the operator can see a thin or irrelevant list and
say so. Shown only the word "unchanged", they are approving a claim they cannot test, and no check in
`validate.sh` can tell a well-formed citation from a relevant one. The same applies to `customized` —
the evidence goes next to the change it justifies, so accepting is a judgement and not a formality.

Two things to check before proposing a customization at all:

- **The resource's package must be in `packages.allowed`.** Entitlement governs consumption, not
  authoring: customizing an unlicensed package succeeds and is then never served. That is work with
  no effect, and it looks like success.
- **A `rule` needs `content:rules:manage`.** `org_admin` has it; `content_publisher` does not. Rules
  are injected into every response in scope, so changing one changes the behaviour of every agent
  there.

### Applying, after confirmation

Four calls, in this order, per resource. Record each response into the manifest as it returns.

```sh
H="Authorization: Bearer $BUILDERSOS_TOKEN"
NS=acme; K=agent; P=core; S=backend-dev

# 1. fork — QUERY parameters; the body is ignored entirely
curl -sS -X POST -H "$H" \
  "$BASE/admin/items/$K/$P/$S/fork?to_namespace=$NS&from_namespace=builders"
#    -> item_id, version_id, revision 1 (draft), forked_from_version_id  <- the anchor

# 2. draft the edit — re-send frontmatter AND references; nothing is inherited
curl -sS -X POST -H "$H" "$BASE/admin/items/$K/$P/$S/versions?namespace=$NS" \
  -d '{"body":"...","frontmatter":{...},"references":{...}}'

# 3. publish — changelog required, non-blank
curl -sS -X POST -H "$H" "$BASE/admin/versions/$VERSION_ID/publish" -d '{"changelog":"..."}'

# 4. activate — this, and only this, serves it
curl -sS -X POST -H "$H" "$BASE/admin/versions/$VERSION_ID/activate"
```

The failures worth anticipating:

- **Step 2 drops what it is not sent.** `GET /admin/versions/{id}` first and re-send the frontmatter
  and references that should survive. Versions are immutable, so editing is copying.
- **A fork alone serves nothing.** Revision 1 is a draft. Stopping after step 1 leaves the org on the
  upstream version with a phantom fork.
- **Publishing is not serving.** Stopping after step 3 leaves a published version nobody receives.
  `active: true` in the manifest means step 4 returned, nothing less.
- **`409 O destino já tem um fork`** means a previous run got this far. Read the existing item rather
  than forking again.
- **Agent `routing` is fail-soft.** A malformed or missing `routing` block silently drops the agent
  out of classification while leaving it loadable by name. If a customization touches frontmatter,
  check `domain` and a non-empty `keywords` survived — nothing server-side will.

---

## 6. Create

Only after step 5, because a new resource proposed before the existing ones were read is usually one
of them under a different name.

Propose from what the repositories actually showed: a workflow the organization clearly follows that
no shipped resource covers, a skill for a technology in use, an agent for a role the code implies.
Each proposal gets its kind, package, slug, the drafted frontmatter and body, and the
`<clone-slug>/<path>:<lines>` evidence for why it applies.

Draft it, show it, ask. Then:

```sh
curl -sS -X POST -H "$H" "$BASE/admin/items" \
  -d '{"kind":"skill","package":"data","slug":"pix-reconciliation",
       "body":"...","frontmatter":{"name":"...","description":"..."},
       "namespace":"acme"}'
#    -> item_id, version_id, revision 1 (draft)
curl -sS -X POST -H "$H" "$BASE/admin/versions/$VERSION_ID/publish" -d '{"changelog":"..."}'
curl -sS -X POST -H "$H" "$BASE/admin/versions/$VERSION_ID/activate"
```

**Always pass `namespace` or `org_id`.** Omitting both writes into `builders`, which is served to
every organization on the server — the default scope is the platform namespace, not the caller's org.
This is the single most damaging mistake available in this API, and it returns `200`.

Two more: the `package` must be in `packages.allowed` or the new resource is never served, and
`description` is load-bearing prose — it is what appears in capability listings and drives skill
selection, not a comment.

---

## 7. Validate

```sh
scripts/validate.sh                 # --dir defaults to ./onboarding
scripts/validate.sh --live          # also check the manifest against the server
```

It must exit 0. Every check and what it means is in [scripts.md](scripts.md). Fix findings; do not
proceed around them — the point of a check that can fail is that nothing ships when it does.

Run it mid-run too, after step 2 and again after every few resources. A finding caught after two
resources is a two-minute fix; the same finding caught at the end means every entry since was
written against a manifest that was already wrong.

`--live` matters here specifically because it is the only thing that compares the manifest to the
server rather than to itself. `L06` is the one to read first: it catches content that landed in
`builders` instead of the org's namespace, which is served to every organization and returned `200`
on the way in.

Nothing is committed yet. The review in step 8 can still change content, and its record belongs in
the same commit as the run it describes.

---

## 8. Review, adjudicate, then publish

`validate.sh` proves the manifest describes what is really there. It cannot read a citation and say
whether the code at that address supports the change it justifies, and it cannot tell a genuine search
from a shortcut. Those two are judgement about meaning, and they are what this step exists for.

### The reviewer's brief

**Exactly one agent, and it reports only.** Give it the manifest, the five documents, the clone paths
and [expected-output.md](expected-output.md). Do **not** give it the conversation — it must not be
able to inherit a conclusion from the run that produced the thing it is reviewing.

Tell it plainly: *you do not fix, write, or decide anything. You report.*

Four questions, the first two being its whole reason to exist:

1. **Does each `customized` verdict's evidence actually support the change?** Open every `sources`
   citation in the clone at the recorded `sha` and read it. A citation with the right shape pointing
   at code that says something else is the failure no check can see.
2. **Is any `unchanged` verdict a shortcut?** The obligation on `unchanged` is that the repositories
   were searched. One thin citation, or citations to nothing relevant, is an unexamined resource
   wearing a verdict.
3. **Is anything recorded outside `namespace.target`, or published without being activated?**
4. **Does any document state something the manifest contradicts?**

Every finding must carry: the area, the subject (a resource id or a document path), the claim, the
evidence it rests on, and **a concrete failure scenario** — "given X, Y happens".

**A finding with no failure scenario is inadmissible.** It is not adjudicated; it is dropped, and the
count of drops goes in `review.md` and `manifest.json` `.review.dropped`. That one rule filters most
of what an adversarial prompt manufactures before it reaches judgement — and counting the drops keeps
the filtering from being silent.

### How to judge a finding

> The reviewer was told to argue the run is wrong. It will find things that are not there. Rejecting
> a finding is the normal outcome, not a failure of the review — but a rejection is a judgement you
> record, never a shrug.

This is the part that must not be skimmed. A report accepted wholesale is worse than no report: it
converts a machine that generates plausible text into an authority over a live server.

- **Reproduce it, or reject it.** A finding about a citation is checked by opening that citation in
  the clone at the recorded `sha`. A finding about server state is checked with a `GET`. What cannot
  be reproduced is `rejected`, with what you checked written down.
- **A documented trade-off is not a defect.** Frontmatter going unvalidated, entitlement being
  package-granular, forks drifting from upstream — all known, all in [api.md](api.md). `rejected`.
- **No mechanical consequence, no finding.** Prose the reviewer would have worded differently is
  `rejected`. The bar is a failure someone can walk into, not a preference.
- **Confirm only what you can state as a scenario.** If the confirmation cannot be written as "given
  X, Y happens", it is not confirmed yet — it is `deferred`, with a question in
  `open-questions.md`.
- **A confirmed finding that changes content is not fixed here.** It re-enters C5 or C6 as a new
  proposal. Applying it is a server write, and the confirmed-proposal rule has no exception for
  fixes — including fixes the reviewer suggested.

### Recording it

Every admitted finding gets an entry in `manifest.json` `.review.findings[]` and a row in
`onboarding/review.md`:

| Adjudication | Requires |
|---|---|
| `confirmed` | an `action` — what was done, or the proposal it became |
| `rejected` | a `reason` — what you checked, and why the finding does not hold |
| `deferred` | a `reason`, plus a question in `open-questions.md` |

`V16` and `V17` enforce this. A finding with no adjudication fails the run, and so does a rejection
with no reason — because an unexplained dismissal is how a real finding gets buried alongside the
noise, and nothing downstream can tell the two apart.

### Then publish

Present the report and the adjudication to the operator — checkpoint **C7**. An orchestrator that
dismissed six findings on its own judgement is exactly the thing that must not be invisible. Re-run
`validate.sh` after any confirmed finding is applied, then:

```sh
git checkout -b "onboard/$(date -u +%Y%m%d)"
git add onboarding .gitignore
git commit -m "onboard: <org> onto BuildersOS"
gh pr create --fill
```

Branch first, always. An unattended run must not commit to whatever branch happened to be checked
out. The clones under `.buildersos/` are gitignored and are not part of the commit.

Then report what actually happened, including the parts that did not work: repositories that failed
to clone, resources flagged `heavy` and declined, packages declined and why, privileges the token did
not have, findings confirmed and findings rejected, and every open question. Coverage that was never
measured is not coverage.
