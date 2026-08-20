# The BuildersOS API

The server publishes no OpenAPI document, no Postman collection and no `/docs` route, and its README
still documents at least one endpoint that was removed. This file is the contract. Where it and the
server's README disagree, this file was read from the source.

## Talking to it

```sh
: "${BUILDERSOS_TOKEN:?set it before calling anything}"
BASE="https://os-api.platformbuilders.io"     # local: http://127.0.0.1:8848

curl -sS -H "Authorization: Bearer $BUILDERSOS_TOKEN" "$BASE/auth/me"
```

**There is no path prefix.** Routes are top level: `/health`, `/auth/*`, `/admin/*`. `/mcp` is the
MCP protocol endpoint and is not used by this skill.

`BUILDERSOS_TOKEN` is a client-side convention only. The server reads the `Authorization` header and
nothing else — it never looks for an environment variable of that name. The token is an opaque
HMAC-SHA256 string (`<payload>.<signature>`), **not a JWT**, so do not try to decode claims out of
it. Default lifetime is 30 days.

Getting one, when the operator does not have it:

```sh
curl -sS -X POST "$BASE/auth/token" -d '{"username":"...","password":"..."}'
# -> {"access_token":"...","token_type":"bearer","expires_in":2592000}
```

`POST /auth/token` and `GET /health` are public. Everything else needs the header — the auth
middleware is default-deny.

### Responses

Success is **HTTP 200 with the bare JSON body**. There is no envelope, no `data` key.

Failures come in two shapes, and the detail strings are pt-BR:

```json
{"error": "forbidden",   "detail": "Permissão 'content:draft:write' na org 7 negada."}
{"error": "admin_error", "detail": "org não encontrada."}
```

| Status | Means |
|---|---|
| `401` | no token, malformed token, bad signature, or expired |
| `403` | valid token, but: principal suspended, no grant, or `admin_error` with `status=403` |
| `404` | not found — **and also permission-denied across an org boundary**, deliberately, so the API does not leak which orgs exist |
| `409` | state conflict: already exists, already published, nothing to fork |
| `422` | the default `AdminError` — validation |

Two traps in that table. A `403` may arrive as either envelope, so branch on the HTTP status and not
on `.error`. And a `404` is not proof of absence: it is also what insufficient scope looks like.

## Identity

### `GET /auth/me`

The first call the skill makes. It answers "who am I, which org, and what may I do" in one request.

```json
{
  "username": "dev-acme",
  "principal_id": 5,
  "email": "dev@acme.com",
  "org": {"id": 7, "name": "Acme"},
  "roles": [{"role": "org_admin", "org_id": 7}],
  "permissions": ["org:members:manage", "org:packages:manage", "content:read", "..."]
}
```

`org` is the org. Never infer it from a git remote or a repository name.

A role with `"org_id": null` is a **platform** grant. This distinction decides what the run can do,
because an org-scoped grant never satisfies a platform-scoped check:

```
platform_admin  ->  roles[].role == "platform_admin"  (and org_id null)
```

### Roles and permissions

| Role | Permissions |
|---|---|
| `org_admin` | `org:members:manage`, `org:packages:manage`, `org:telemetry:read`, `content:rules:manage`, `content:draft:write`, `content:publish`, `content:activate`, `content:read` |
| `content_viewer` | `content:read` |
| `content_editor` | `content:draft:write`, `content:read` |
| `content_publisher` | `content:draft:write`, `content:publish`, `content:activate`, `content:read` |
| `platform_admin` | `*` |

`platform:namespaces:manage` is deliberately in **no** role — only `platform_admin`'s `*` satisfies
it. It gates creating platform namespaces and editing any resolution chain, because the chain is the
licensing lever and a content editor must not be able to grant a paid vertical.

So: `org_admin` is enough to fork, draft, publish and activate inside its own namespace, and enough
to set its own org's packages. It is **not** enough to create a namespace or touch a chain.

## The content model

Four kinds: `agent`, `skill`, `workflow`, `rule`.

An item's identity is **four parts**: `(kind, package, slug, namespace_id)`. The same
`kind/package/slug` legitimately exists in several namespaces — that is what a fork is — so every
request that addresses an item must say which namespace it means.

**A package is a label on items, not an entity.** There is no package table and no
`GET /admin/packages`. A package is "every item whose `package` column is this string", which is why
packages read as themes: `core`, `backend`, `frontend`, `data`, `qa`, `platform`, `architecture`.
One package spans all four kinds.

Three separate things gate whether an org sees an item, and they are easy to confuse:

| Gate | Granularity | What it is |
|---|---|---|
| the resolution **chain** | namespace | the ordered list of namespaces the org consumes |
| **package entitlement** | package | which packages the org is licensed to consume |
| `active_version_id` | item, **global** | which revision is served, to everyone |

Only the first two are per-org. `active_version_id` is a single column on the item, so activating a
version changes what *every* org sees, and there is no de-activate route at all.

### Namespaces and the chain

Every org gets its own namespace at provisioning: `slug` = the org's slug at that moment, and
**immutable** thereafter — renaming the org does not rename the namespace. `builders` is the
platform's namespace and carries the standard kit.

A chain is the org's ordered list of consumed namespaces, position `0` winning. Resolution is
**first wins per `(package, slug)`, total substitution** — nothing is merged or concatenated, and the
effective name is resolved after the merge, so a fork inherits the name of what it shadowed and
consumers never see the derivation.

Being in the chain **is** the entitlement to consume that namespace.

## Endpoints this skill uses

### Reading the catalog

#### `GET /admin/orgs/{org_id}/view`

The best catalog source, and the one to build the package offer from: it is the org's chain-resolved
catalog *with provenance*, and it is the only listing that carries `name` and `description`.

```json
[
  {"kind": "agent", "package": "core", "slug": "orchestrator",
   "name": "orchestrator", "description": "...",
   "namespace": "acme", "shadows": ["builders"]}
]
```

Sorted by `(kind, package, slug)`. `shadows` names the namespaces that lost. Only items with an
active version appear.

**It does not apply package entitlement.** That is the right universe for "what could this org
have", which is exactly the question step 2 asks — but it means this listing is not what the org
actually receives today. Read `GET /admin/org-packages` alongside it.

Needs `content:read` on the org. `org_admin` has it.

#### `GET /admin/items`

Query: `kind`, `package`, `status` (`draft`|`published`|`deprecated`), `q` (slug substring),
`org_id` **xor** `namespace`, and `scope=all`.

```json
[{"id": 12, "kind": "agent", "package": "core", "slug": "orchestrator",
  "org_id": null, "namespace": "builders", "forked_from_version_id": null,
  "latest_revision": 3, "latest_status": "published",
  "latest_version_id": 44, "active_version_id": 42}]
```

No `name`, no `description` — use `/view` when those matter. **With no scope parameter it lists
`builders`, not the caller's org.** `scope=all` drops the namespace filter entirely and needs
platform `content:read`.

#### `GET /admin/versions/{version_id}`

The only endpoint that returns content. Needed before every `POST .../versions`, because drafting
does not inherit anything.

```json
{"id": 99, "item": {"id": 41, "kind": "agent", "package": "core", "slug": "coisa",
                    "namespace": "acme", "org_id": 7},
 "revision": 2, "status": "published",
 "frontmatter": {"name": "coisa"}, "body": "markdown...",
 "changelog": "...", "author": "ana",
 "created_at": "2026-08-20 12:00:00+00:00", "published_at": "...",
 "references": [{"filename": "checklist.md", "body": "1. Reproduza"}],
 "active": true}
```

Timestamps are `str(datetime)` — space separator, not ISO `T`. Do not feed them to a strict parser.

### Entitlement

#### `GET /admin/org-packages` · `PUT /admin/org-packages`

```sh
curl -sS -H "Authorization: Bearer $BUILDERSOS_TOKEN" "$BASE/admin/org-packages?org_id=7"

curl -sS -X PUT -H "Authorization: Bearer $BUILDERSOS_TOKEN" "$BASE/admin/org-packages" \
     -d '{"org_id": 7, "packages": ["core","backend"]}'
```

Both return the same shape:

```json
{"org_id": 7, "mode": "restricted", "packages": ["backend","core"]}
```

`mode` is derived, never stored: `restricted` when rows exist, `all` when none do.

Three things about this endpoint decide whether step 2 is correct or quietly wrong:

- **`{"packages": []}` means allow-all, not deny-all.** Zero rows is the default-allow state. To
  deny everything you would have to name a package that matches no item.
- **Package names are never validated.** A typo returns `200` and entitles the org to nothing —
  `restricted` mode with no matching items is an empty catalog. Check the list against the universe
  derived from `/view` *before* sending it.
- **It is a full replacement**, delete-all-then-insert, not a merge. Send the complete desired list.

Needs `org:packages:manage`. An org-scoped holder has its own `org_id` forced, and any `org_id` in
the body is ignored — a scoped `org_admin` cannot write another org's packages.

Entitlement governs **consumption only**. It never filters the authoring surface, so customizing an
item in a package the org is not entitled to succeeds and is then never served.

### Namespaces

#### `GET /admin/namespaces`

```json
[{"id": 2, "slug": "builders", "name": "Builders", "owner_org_id": null},
 {"id": 5, "slug": "acme", "name": "Acme", "owner_org_id": 7}]
```

`owner_org_id: null` is a platform namespace; a number is an org's own. Visibility is scoped: a
platform reader sees all, an org actor sees its own plus the ones in its chain — so an unlicensed
vertical is invisible, commercially on purpose. **A short list is not proof the server has few
namespaces.**

#### `POST /admin/namespaces`

```sh
curl -sS -X POST -H "Authorization: Bearer $BUILDERSOS_TOKEN" "$BASE/admin/namespaces" \
     -d '{"slug":"builders-banking","name":"Banking"}'
```

Creates a **platform-owned vertical** — `owner_org_id` is always `null`, and there is no input for
it. This is not how an org namespace is made; those are generated at provisioning and have no manual
path. Requires `platform_admin`.

Slug grammar `^[a-z][a-z0-9-]{1,63}$`: lowercase, digits and hyphen, starting with a letter, 2-64
characters. No underscores, no dots, no uppercase. `name` falls back to the slug when blank.
Duplicate slug → `422 namespace '<slug>' já existe.`

**Creating it changes nothing on its own.** A namespace has no effect until it is inserted into an
org's chain, which is a separate, platform-only call.

#### `GET /admin/orgs/{org_id}/chain` · `PUT /admin/orgs/{org_id}/chain`

```sh
curl -sS -X PUT -H "Authorization: Bearer $BUILDERSOS_TOKEN" "$BASE/admin/orgs/7/chain" \
     -d '{"chain":["acme","builders-banking","builders"]}'
```

```json
[{"position": 0, "slug": "acme", "name": "Acme", "owner_org_id": 7},
 {"position": 1, "slug": "builders-banking", "name": "Banking", "owner_org_id": null},
 {"position": 2, "slug": "builders", "name": "Builders", "owner_org_id": null}]
```

Full replacement. Invariants, all `422` on violation:

- not empty — `a cadeia não pode ficar vazia.`
- no repeats — `a cadeia não pode repetir namespace.`
- every slug exists — `namespace(s) inexistente(s): ...`
- **`chain[0]` must be the org's own namespace** — `o namespace próprio da org ('acme') deve ser o
  topo da cadeia.`

That last invariant is the one that corrects the usual mental model: a newly created namespace
outranks `builders`, but it can **never** outrank the org's own namespace. There is no ordering in
which a vertical shadows the org's own customizations.

`builders` is **not** implicitly appended. `{"chain":["acme"]}` is accepted and legal — an org may
have its own structure with nothing underneath. Requires `platform_admin`.

### Authoring

The four calls, in the only order that works:

```sh
NS=acme; K=agent; P=core; S=backend-dev
H="Authorization: Bearer $BUILDERSOS_TOKEN"

# 1. fork — QUERY parameters, and the body is ignored entirely
curl -sS -X POST -H "$H" \
  "$BASE/admin/items/$K/$P/$S/fork?to_namespace=$NS&from_namespace=builders"
# -> {"item_id":41,"version_id":98,"revision":1,"org_id":7,
#     "namespace":"acme","forked_from_version_id":12}

# 2. draft the edit — re-send frontmatter and references, they are NOT inherited
curl -sS -X POST -H "$H" "$BASE/admin/items/$K/$P/$S/versions?namespace=$NS" \
  -d '{"body":"...","frontmatter":{"name":"backend-dev","description":"..."},
       "references":{"checklist.md":"..."}}'
# -> {"item_id":41,"version_id":99,"revision":2}

# 3. publish — changelog required and non-blank
curl -sS -X POST -H "$H" "$BASE/admin/versions/99/publish" -d '{"changelog":"..."}'
# -> {"version_id":99,"status":"published"}

# 4. activate — this is the deploy
curl -sS -X POST -H "$H" "$BASE/admin/versions/99/activate"
# -> {"item_id":41,"version_id":99,"active":true}
```

#### `POST /admin/items/{kind}/{package}/{slug}/fork`

**Query parameters, not a body**, and they are named `to_namespace` / `from_namespace` — not
`namespace`. `org_id` may be used instead of `to_namespace` to mean that org's own namespace.
Defaults: destination is the actor's own org namespace, source is `builders`.

The slug cannot be renamed on fork. Shadowing the original under the same key is the entire point.

Copied from the source's **active** version: `frontmatter`, `body`, and all `references`. Not
copied: version history, changelog, targets. `forked_from_version_id` is recorded on the item and is
the anchor `/drift` measures against.

Revision 1 lands as **`draft`**, so a fork on its own shadows nothing and serves nothing.

| Condition | Status | Detail |
|---|---|---|
| `org_id` and `to_namespace` both given | `422` | `org_id e namespace são mutuamente exclusivos.` |
| no destination resolvable | `422` | `fork exige um destino: ...` |
| destination namespace unknown | `404` | `namespace '<slug>' não existe.` |
| source item not found in source namespace | `404` | `Item .../... não existe.` |
| source and destination are the same namespace | `409` | `origem e destino são o mesmo namespace ...` |
| source has no active version | `409` | `O item de origem não tem versão ativa; ...` |
| destination already has the fork | `409` | `O destino já tem um fork de ...` |
| `from_namespace` outside the chain, non-platform actor | `403` | `... não há entitlement para forkar dele.` |

#### `POST /admin/items/{kind}/{package}/{slug}/versions`

Scope via `?org_id=` **xor** `?namespace=`. Body: `body` (required, non-empty), `frontmatter`
(optional, defaults `{}`), `references` (optional, `{filename: body}`).

**Nothing is inherited from the previous revision.** Omit `frontmatter` and the new revision has
none; omit `references` and they are gone. Always `GET /admin/versions/{id}` first and re-send what
should survive. Versions are immutable, so editing is copying.

#### `POST /admin/versions/{id}/publish`

Body `{"changelog": "..."}`, required and non-blank (`Publicação exige changelog.`). Re-publishing is
`409 Versão já publicada (revisões são imutáveis).`

**Publishing does not serve anything.** It freezes the revision.

#### `POST /admin/versions/{id}/activate`

No body. `active_version_id` on the item becomes this version, and the next request anywhere serves
it — no cache, no reload. Only `published` versions may be activated. Idempotent. Rollback is
activating the previous published version.

There is **no de-activate**, and `deprecate` refuses on the active version with
`409 Versão é a ATIVA do item ...`.

#### `POST /admin/items`

Creating something new rather than forking. Body:

```json
{"kind": "skill", "package": "data", "slug": "pix-reconciliation",
 "body": "markdown...", "frontmatter": {"name": "...", "description": "..."},
 "references": {"checklist.md": "..."},
 "namespace": "acme"}
```

`kind` and `slug` and `body` are required; `package` defaults to `core`. Scope is `org_id` **xor**
`namespace`.

**Omitting both writes into `builders`, which is served to every org.** The default scope is not
"the caller's org" — it is the platform namespace. Always pass one explicitly. Returns
`{"item_id":..., "version_id":..., "revision": 1}` as a `draft`; publish and activate to serve it.

Already exists → `409 Item kind/package/slug (no namespace 'x') já existe.`

Item slugs have **no** grammar beyond non-blank and 200 characters, and they are case-sensitive —
`SHARED-MCP` is a real slug. Do not lowercase them.

### Frontmatter

`GET /admin/meta/frontmatter-schema` returns the live JSON Schemas and needs no permission beyond a
valid token. **The server never validates frontmatter against them** — there is no schema check
anywhere in the write path, `additionalProperties` is true everywhere, and no field is required. The
schemas describe what the serving layer *reads*; anything else is silently ignored.

That makes client-side checking the only checking there is.

| Kind | Fields with effect |
|---|---|
| `agent` | `name`, `description`, `skills` (array or comma-separated string), `routing` |
| `skill` | `name`, `description` |
| `workflow` | `name`, `description` |
| `rule` | none — slug and body are all that matter |

`name` absent falls back to the slug. `description` is what appears in `list_capabilities` and in
skill selection, so it is load-bearing prose, not a comment.

`routing` is the classification rule `route_request` uses:

```yaml
routing:
  domain: security
  keywords: [auth, token, oauth]
  skills: [threat-modeling]
  priority: 100
```

`domain` and `keywords` (at least one) are required *by the parser*. **Malformed or missing routing
is fail-soft: the agent silently drops out of classification while remaining loadable by name.** A
typo here produces an agent that works when asked for directly and never gets routed to, which is
the hardest kind of failure to notice. `priority` breaks ties, lower wins.

### Reports

- `GET /admin/orgs/{org_id}/drift` — every fork in the org's own namespace against its anchor.
  `base.behind` is how many revisions upstream has advanced since the fork. `?bodies=1` adds anchor,
  base and fork bodies for a three-way diff.
- `GET /admin/orgs/{org_id}/collisions` — org-owned items **without** an anchor whose
  `(kind, package, slug)` also exists elsewhere in the chain: accidental shadowing. Deliberate forks
  have anchors and never appear. Advisory, never blocking.
- `GET /health` — public, `{"status":"ok","version":"..."}`. Use it to tell "unreachable" apart from
  "rejected" before the first authenticated call.

## Removed

`PUT /admin/items/{kind}/{package}/{slug}/channel/stable` is documented in the server's README and
**no longer exists** — it was replaced by `activate`. Do not implement it.
