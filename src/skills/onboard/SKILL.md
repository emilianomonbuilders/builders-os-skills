---
name: onboard
description: Onboards an organization onto the BuildersOS platform through its /admin API - licenses the packages that match the organization's reality, settles the namespace its customizations live in, then derives per-resource customization proposals from the organization's own repositories and proposes brand-new agents, skills and workflows learned from them. Use when the user wants to onboard or set up an organization on BuildersOS, choose which packages or kits an org is licensed to consume, tailor the standard agents, skills, workflows or rules to how an organization actually builds, fork platform content into an org namespace, decide or inspect a resolution chain, or audit what an org is currently entitled to and what it has customized. Trigger on "onboard this org", "set up an organization on BuildersOS", "which packages should this org have", "customize the agents for this client", or on BUILDERSOS_TOKEN mentioned together with an organization. Do not use to create the organization itself - that has no API and is done out of band - and do not use to manage members, roles or credentials.
compatibility: Requires curl, jq 1.6+ and git 2.27+, plus BUILDERSOS_TOKEN holding a valid platform token and the base URL of a reachable BuildersOS server. Most steps need org_admin; creating a namespace or editing a resolution chain needs platform_admin.
---

# Onboard

Onboard one organization onto BuildersOS, from what it is licensed to consume down to content
rewritten around how it actually builds.

Onboarding is four decisions, in a fixed order. **Packages** settle which thematic slices of the kit
the organization consumes at all. **Namespace** settles where its own content will live. **Customize**
rewrites the resources it kept around the evidence in its repositories. **Create** adds what those
repositories showed that the kit does not cover.

Everything it writes locally lives under `<repo-root>/onboarding/`, and `onboarding/manifest.json` is
the meta model — every decision and every id the server returned, so the next run can tell what this
one did.

The organization is assumed to already exist. Creating one has no HTTP endpoint on this server; it is
done out of band with the server's own CLI.

## Read these

| To | Read |
|---|---|
| Call the API — endpoints, bodies, errors, permissions | [references/api.md](references/api.md) |
| Run the onboarding | [references/workflow.md](references/workflow.md) |
| Know what to write, where, and in what shape | [references/expected-output.md](references/expected-output.md) |
| Check the result | [references/scripts.md](references/scripts.md) |

The server publishes no OpenAPI document and its README documents an endpoint that no longer exists,
so [api.md](references/api.md) is the contract. Read it before the first call, not after the first
surprise.

## The rule that matters most

**Nothing is written to the server without a confirmed proposal, and nothing is confirmed without
being recorded.** Every write follows a proposal the operator accepted, and every response is written
into `manifest.json` as it returns — not summarized at the end.

This is not ceremony. `PUT /admin/org-packages` is a full replacement, so a re-run that has not read
the existing manifest silently revokes every package it forgot to re-send. Serving a customization
takes four separate calls, so a run that dies in the middle leaves a published-but-unserved version
that looks exactly like a server bug. And `activate` has no inverse — there is no de-activate route,
so correcting a mistake means knowing which revision was there before.

**The operator is the control on this skill.** By the time a run ends the packages are set and the
versions activated, so there is nothing left to catch. There are seven checkpoints where the run
stops and waits for them, and
[workflow.md](references/workflow.md#the-seven-checkpoints) says what each one presents and what it
decides. Never proceed on silence, and never carry one approval into the next checkpoint.

**Step 8's reviewer reports; it decides nothing.** It reads the run and argues it is wrong, which is
the only way to catch a citation whose *content* does not support the change it justifies. Every
finding it raises is then judged here — confirmed with an action, or rejected or deferred with a
reason — and `V17` fails the run while any sits unjudged or any rejection sits unexplained.

## The plan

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

One script does the part that must not be improvised — `validate.sh`. Run it; a manifest that agrees
with the server because someone read it back by eye is well-formed and unverified.

Steps 1 and 2 decide whether the run is worth anything, and
[references/workflow.md](references/workflow.md) expands all eight. In short: check `curl`, `jq`,
`git` and the token before any network call; use `GET /health` to tell "unreachable" from "rejected";
take the org from `GET /auth/me` and never from a git remote; get `.buildersos/` into `.gitignore`
before cloning; and settle the namespace once, before the first customization.

**Packages are the enable-and-disable unit**, because they are what the server enforces. They are
also thematic — `core`, `backend`, `frontend`, `data`, `qa`, `platform`, `architecture` — and one
package spans agents, skills, workflows and rules together, so step 2 is a single pass over themes
rather than three passes over inventories. Per-resource selection is not expressible: the only other
per-organization gate is the resolution chain, at namespace granularity, and `active_version_id` is a
single global column with no de-activate route.

## What the output looks like

```
<repo-root>/onboarding/
├── manifest.json        every decision and every server-returned id
├── README.md            entrypoint: which org, which server, as of when
├── decisions.md         packages allowed and declined with rationale, namespace choice
├── resources.md         warnings first, then customizations, then creations
├── open-questions.md    what could not be derived, and what was searched
└── review.md            what the reviewer claimed, and what was decided about each claim
```

A fixed set of files, three frontmatter fields on each — `id`, `summary`, `sources`. The shallow
clones live at `.buildersos/onboard/clones/<slug>` and are gitignored, so one `.gitignore` line is
the only *committed* thing this skill writes outside `onboarding/`.
[expected-output.md](references/expected-output.md) has the schema of every one of them;
[scripts.md](references/scripts.md) has the check that enforces it.

## Gotchas

Each of these returns `200`, or reads as success, and each was found in the server's own source.

- **Omitting both `org_id` and `namespace` writes into `builders`.** The default scope is the
  platform namespace, served to every organization on the server — not the caller's org. The two
  parameters are mutually exclusive; always pass one explicitly. This is the most damaging mistake
  available in this API.

- **`{"packages": []}` means allow-all, not deny-all.** Zero entitlement rows is the default-allow
  state. An empty array sent to lock an organization down grants it everything instead.

- **Package names are never validated.** A typo returns `200` and entitles the organization to
  nothing, because `restricted` mode with no matching items is an empty catalog. Check every name
  against the universe derived from `/admin/orgs/{id}/view` before sending.

- **`PUT /admin/org-packages` is a replacement, not a merge.** Send the complete desired list, every
  time.

- **Fork takes query parameters, and its body is ignored.** They are named `to_namespace` and
  `from_namespace`, not `namespace`. A carefully constructed JSON body is silently discarded.

- **Drafting a version inherits nothing.** `POST .../versions` drops any frontmatter and references
  it is not sent. `GET /admin/versions/{id}` first and re-send what should survive; versions are
  immutable, so editing is copying.

- **Publishing is not serving, and a fork alone serves nothing.** `publish` freezes a revision;
  `activate` deploys it; revision 1 of a fork is a draft. Stopping early leaves the organization on
  the upstream version with a phantom fork, and nothing reports it.

- **Entitlement governs consumption, not authoring.** Customizing a resource in a package the
  organization is not licensed for succeeds completely and is then never served.

- **A malformed agent `routing` block is fail-soft.** The agent silently drops out of classification
  while staying loadable by name — it works when asked for directly and never gets routed to. The
  server validates no frontmatter at all, so a client-side check is the only check.

- **A `404` is not proof of absence.** It is also what insufficient scope across an organization
  boundary looks like, deliberately, so the API does not leak which orgs exist.

- **A new namespace can never outrank the organization's own.** `chain[0]` must be the org's own
  namespace or the server refuses the chain. A vertical outranks `builders` and nothing else.

- **A verdict nobody could check is not a decision.** An operator shown "unchanged" without the
  citations behind it has approved a claim they had no way to test, and `validate.sh` cannot tell a
  well-formed citation from a relevant one. The evidence goes next to the verdict, every time.

- **A reviewer told to find problems will find problems.** Most of step 8's findings will be
  plausible and wrong, because that is what an adversarial prompt produces. Rejecting one is the
  normal outcome — rejecting it *without recording why* is how a real finding gets buried alongside
  the noise. Reproduce it against the clone at the recorded `sha`, or reject it and say what you
  checked. Never accept a report wholesale: that hands a text generator authority over a live
  server.

- **Never echo `BUILDERSOS_TOKEN` or write it into an artifact.** Test for presence, not value. It is
  a 30-day credential, and `onboarding/` is committed.

- **Never write a source line the tooling did not produce.** A `path:lines` entry comes from a real
  search hit, never from memory. A recalled line number is a plausible integer pointing at nothing.

- **Report every incompleteness as a count, never as silence.** Repositories that failed to clone,
  resources flagged heavy and declined, privileges the token did not have. Coverage that was never
  measured is not coverage.

## Dependencies

`curl`, `jq` 1.6+, and `git` 2.27+ for shallow and partial clone. `BUILDERSOS_TOKEN` must hold a
valid platform token — obtain one with `POST /auth/token`, never by pasting a credential into the
conversation. No Python or Node runtime: `validate.sh` is POSIX shell and runs under `dash` as well
as `bash`.

`org_admin` covers steps 2, 5 and 6 in the organization's own namespace. Creating a namespace or
editing a resolution chain needs `platform_admin`, and an org-scoped grant never satisfies a
platform-scoped check.
