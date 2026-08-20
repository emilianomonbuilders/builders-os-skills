# Scripts

One script. Everything else this skill does is judgment, and a shell script is a bad place to keep
judgment. Where `wikify` needs six — because a commit hash typed instead of read is well-formed and
wrong — onboarding writes no hashes and clones no baselines. Its one mechanical fact is whether the
manifest describes what is real.

```
scripts/
└── validate.sh    does manifest.json have the right shape, and describe what is real?
```

`manifest.json` claims what was decided and what was written. `validate.sh` checks that claim against
the filesystem **in both directions**, checks the manifest's internal arithmetic, and with `--live`
checks it against the server. It reads. It never writes, never fixes, and never calls anything but
`GET`.

```sh
scripts/validate.sh                       # ./onboarding, the default, from the repository root
scripts/validate.sh --dir path/to/dir     # somewhere else
scripts/validate.sh --json                # findings as a JSON array
scripts/validate.sh --live                # add the server-agreement checks
```

| Exit | Meaning |
|---|---|
| `0` | clean |
| `1` | internal error — `jq` missing, temp directory unavailable, or `--live` without `curl` or a token |
| `2` | usage error |
| `3` | findings, listed on stdout |

`--live` needs `curl` and `BUILDERSOS_TOKEN`. Without either it exits `1`, not `3` — a check that
could not run must never read as a check that passed.

## What it checks, and why each check exists

Every check is a failure that reads as success when nobody looks for it. That is the bar for being in
this list.

| Check | Fails when | Why it matters |
|---|---|---|
| `V01` | `manifest.json` is missing, unparseable, or lacks `schema`, `org`, `packages`, `namespace`, `resources`, `files` or `coverage` | Nothing else can be checked without it, so this one stops the run rather than reporting alongside the others |
| `V02` | A path in `.files` does not exist on disk | The index promises a document that is not there |
| `V03` | A `.md` under `onboarding/` is not in `.files` | Undeclared output: a leftover from a previous shape, or a document nothing links to. Both are invisible to a reader who starts at `README.md` |
| `V04` | A file id does not match `^onb\.[a-z0-9][a-z0-9-]*$`, or a resource id does not match `^(cst\|new)\.[a-z0-9-]+\.(agent\|skill\|workflow\|rule)\..+$` | Ids are the only addressing these documents have, and the `cst`/`new` prefix is what says whether an anchor should exist |
| `V05` | A file id disagrees with the path it sits at | Both directions are checked, because either alone lets half a rename through |
| `V06` | Two entries share an id | A citation resolves to two things and nothing can say which was meant |
| `V07` | Frontmatter is missing, indented, or its `id` / `summary` / `sources` are absent, over 160 characters, or disagree with `manifest.json` | The three fields are the entire per-file contract. An indented line means the frontmatter is not the flat shape the parser can read, and a parser that silently mis-reads is worse than one that refuses |
| `V08` | A required document is missing — `README.md`, `decisions.md`, `resources.md`, `open-questions.md` | The doc set is fixed so that "nothing to report" and "nobody got to it" cannot look the same |
| `V09` | `allowed` and `declined` do not partition `universe`, or `mode` is `restricted` with an empty `allowed` | **On this server `{"packages": []}` means allow-all.** A manifest claiming `restricted` with nothing allowed is recording a lockdown that is actually a full-access grant |
| `V10` | A package in `allowed` is absent from `universe` | The server never validates package names: a typo returns `200` and entitles the org to nothing. This is the only place that can catch it |
| `V11` | A customized or created resource's `package` is outside `allowed` | Entitlement governs consumption, not authoring. The work succeeded, is licensed away, and will never be served |
| `V12` | `namespace.chain` is empty, repeats a namespace, `chain[0]` is not `org.namespace`, or `namespace.target` is not in the chain | The server enforces the first three and would have rejected the write; a manifest that disagrees is describing a chain that was never applied. A `target` outside the chain is content written where the org cannot see it |
| `V13` | A resource's fields contradict its verdict, or its `kind` is not one of the four | `customized` without an anchor, `unchanged` carrying ids, or `active: true` with no `version_id` each describe a sequence of calls that cannot have happened |
| `V14` | A resource `sources` entry names a clone slug absent from `.clones` | A citation into a repository nobody recorded cloning, which cannot be resolved back to a commit |
| `V15` | `coverage` does not add up — the verdict counts against `resources_in_scope`, the adjudication counts against `review_findings`, the array lengths, or `packages_allowed` against `allowed` | Coverage that was never measured is not coverage. It is the one number a reader uses to decide how much of the org this run actually saw |
| `V16` | `.review` is absent, `ran` is not `true`, `findings` is not an array, or `dropped` is not a number | The step 8 review is part of the run. A missing record means it did not happen, and "skipped" must not read the same as "clean". An uncounted drop is a silent filter |
| `V17` | A finding has no `adjudication` or one outside the three; a `rejected` or `deferred` finding has no `reason`; a `confirmed` one has no `action`; a `rejected` one carries an action; or a finding has no `claim`, `subject`, or a valid `rev.NN` id | **This is the check that makes the critical thinking mandatory.** A reviewer told to argue the run is wrong produces findings that are plausible and false, and the orchestrator has to say which is which on the record. An unjudged finding is the work not done, and an unexplained rejection is how a real finding gets buried alongside the noise |

With `--live`, six more, each comparing the manifest against the server:

| Check | Fails when |
|---|---|
| `L01` | `GET /auth/me` reports a different org than `org.id` — the manifest was written against another tenant |
| `L02` | `GET /admin/org-packages` disagrees with `packages.allowed` or `mode` |
| `L03` | A recorded item's `active_version_id` is not the `version_id` the manifest claims is active |
| `L04` | `GET /admin/orgs/{id}/chain` disagrees with `namespace.chain` |
| `L05` | `GET /admin/orgs/{id}/collisions` is non-empty — the org is shadowing content it never forked |
| `L06` | A recorded `item_id` appears among the items `GET /admin/items?namespace=builders` serves — a write meant for the org's namespace landed in the platform namespace, which every organization is served, and returned `200` on the way in |

`L06` matches on `item_id` and never on `(kind, package, slug)`. A fork deliberately shares that
triple with the item it shadows, so a slug comparison would fire on every correct customization.
Item ids are unique across namespaces, which makes them the only sound key.

`GET /admin/orgs/{id}/drift` is reported as a count, not a finding: a fork falling behind upstream is
information, not an error.

## What it does not check

Named here because a check nobody built reads exactly like one that passed:

- **That a `sources` path exists in the clone, or that its line range still says what it said.**
  Verifying it needs the clone at the recorded `sha`, and clones are disposable. The `sha` in
  `clones[]` is what makes a citation reproducible by hand.
- **That a customization was a good idea, or that its evidence is relevant.** Nothing here can. The
  checks buy that every proposal has evidence with an address someone can follow, and that the
  addresses resolve — not that the code at that address supports the change. Reading the citation is
  the step 8 reviewer's job, judging what it reports is the orchestrator's, and accepting that
  judgement is the operator's at C5 and C7. See
  [workflow.md](workflow.md#the-seven-checkpoints).
- **Whether an adjudication is *correct*.** `V17` proves every finding was judged and every rejection
  explained. It cannot tell a sound rejection from a merely confident one — that is what C7 puts in
  front of the operator, and why a rejection records the reasoning and not just the verdict.
- **That nothing was *drafted* in `builders`.** `L06` confirms the recorded items are absent from what
  `builders` serves, and an `org_admin` can only see `builders` as its chain serves it. A draft
  created there has no active version and is invisible to this check.
- **That frontmatter is valid.** The server does not validate it either — that is the point of the
  warning in [api.md](api.md). A malformed `routing` block passes every check here and still drops
  the agent out of classification.
- **Staleness.** `generated_at` and the recorded revisions say when; comparing them against the
  server is `--live`'s job for activation and the drift report's job for content.
