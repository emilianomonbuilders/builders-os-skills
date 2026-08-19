# Provider cookbook

Commands, scopes and limits for the three providers, plus the clone strategy. Verified against
current provider documentation.

## Contents

- [1. Tokens and scopes](#1-tokens-and-scopes)
- [2. Enumerating repositories](#2-enumerating-repositories)
- [3. Reading without cloning](#3-reading-without-cloning)
- [4. Clone strategy](#4-clone-strategy)
- [5. Rate limits](#5-rate-limits)
- [6. Ownership and history](#6-ownership-and-history)

---

## 1. Tokens and scopes

Read-only throughout. The traversal never writes to a source repository.

| Provider | Env var | Minimum scopes | Notes |
|---|---|---|---|
| GitHub | `GH_TOKEN`, or `GH_ENTERPRISE_TOKEN` + `GH_HOST` | Fine-grained: **Metadata: read** covers listing, repository detail, contents, PRs, issues. Add **Contents: read** for archives. Classic: `repo` + `read:org` | A fine-grained token must be **approved by an organization owner** before it sees that organization's private repositories - the most common reason an enumeration silently returns only public repositories |
| GitLab | `GITLAB_TOKEN`, `GITLAB_HOST` for self-managed | `read_api` and `read_repository` | Avoid `api`, which is read/write. Header form is `PRIVATE-TOKEN` |
| Azure DevOps | `AZURE_DEVOPS_EXT_PAT` | `vso.code` and `vso.project` | `vso.project` is what allows enumerating projects; without it `az repos list` has nothing to iterate. REST auth is Basic with an empty username |

```bash
gh auth status          # prints host and scopes, never the token
glab auth status
az devops project list --org "$ORG" --query '[].name' -o tsv
```

`preflight.sh` checks all of this and reports what is missing, so prefer running it over
checking by hand.

## 2. Enumerating repositories

### GitHub

```bash
gh repo list ORG --limit 4000 --no-archived \
  --json id,name,nameWithOwner,url,defaultBranchRef,isArchived,isFork,visibility,pushedAt,diskUsage,primaryLanguage,repositoryTopics
```

`--limit` defaults to **30**. Raising it is not optional: a silent truncation at 30 looks
exactly like a small organization, and nothing in the output says otherwise.

`id` is the immutable numeric handle. It is what `prj.gh<id>` is built from, so a repository
rename never orphans a citation.

For very large organizations, paginate through REST instead:

```bash
gh api --paginate --slurp /orgs/ORG/repos -f per_page=100 -f type=all
```

### GitLab

```bash
GROUP_ENC=$(printf %s 'group/subgroup' | jq -sRr @uri)
glab api --paginate \
  "groups/$GROUP_ENC/projects?include_subgroups=true&with_shared=false&archived=false&per_page=100"
```

`include_subgroups` defaults to **false**, which returns only the top level of a nested group
structure. This is the single most common way a GitLab traversal under-reports.

`with_shared=true` (the default) includes projects merely shared into the group, which will
appear again under their real group and double-count.

Past 10,000 records GitLab stops sending `x-total` and `rel="last"`; switch to keyset
pagination (`pagination=keyset&order_by=id&sort=asc`).

### Azure DevOps

`az repos list` is per-project and has no pagination flags, so enumerate projects first:

```bash
az devops project list --org "$ORG" --query '[].name' -o tsv | while read -r P; do
  az repos list --org "$ORG" --project "$P" -o json
done
```

The repository `id` is a GUID and is the immutable handle.

## 3. Reading without cloning

One tree call gives the full file list, which is most of what recon needs.

```bash
# GitHub - check .truncated; over ~100k entries the tree comes back cut short
gh api "repos/O/R/git/trees/HEAD?recursive=1" --cache 6h \
  --jq '.truncated, (.tree[] | select(.type=="blob") | .path)'

# GitLab
glab api --paginate "projects/$ID/repository/tree?recursive=true&per_page=100"

# Azure DevOps
az rest --method get --uri \
  "$ORG/_apis/git/repositories/$REPO/items?scopePath=/&recursionLevel=full&api-version=7.1"
```

Single files:

```bash
gh api repos/O/R/contents/go.mod -H 'Accept: application/vnd.github.raw' --cache 6h
glab api "projects/$ID/repository/files/$(printf %s 'go.mod' | jq -sRr @uri)/raw?ref=main"
az rest --method get --uri "$ORG/_apis/git/repositories/$REPO/items?path=/go.mod&includeContent=true&api-version=7.1"
```

The GitLab file path must be URL-encoded; the `ref` must not be.

`gh --cache` is worth using everywhere. A traversal re-reads the same trees across phases, and
the cache turns a rate-limit problem into a non-issue.

## 4. Clone strategy

Two modes, and mixing them up is the expensive mistake.

```bash
# Reading many files. Full working tree at one commit, no history.
git clone --filter=blob:none --depth=1 --single-branch --no-tags URL

# Analyzing history: churn, ownership, when something appeared.
# Full commit and tree history, file contents fetched lazily.
git clone --filter=blob:none URL
```

`--depth=1` makes `git log --numstat` useless - there is one commit - so churn analysis needs
the second form. Conversely, a blobless clone without `--depth` fetches one blob per file over
the network on first read, which is catastrophic for a whole-history content scan. Pick by what
you are about to do.

Caveats worth knowing before they cost an afternoon:

- `--filter` needs `uploadpack.allowFilter=true` server side. GitHub, GitLab, Azure Repos and
  Bitbucket Cloud all support it; older self-hosted servers silently fall back to a full clone.
- `--depth` and `--filter` are **ignored for local path clones**, with a warning. Tests against
  a local fixture behave differently from the real thing.
- A recorded default branch goes stale. `master` to `main` renames are common, and `recon.sh`
  retries without `--branch` for exactly this reason rather than dropping the repository.
- Monorepos: add `--sparse` and `git sparse-checkout set <dirs>` in cone mode. Non-cone patterns
  are deprecated.

## 5. Rate limits

| Provider | Limit | Check |
|---|---|---|
| GitHub REST | 5,000/hour authenticated; 60/hour unauthenticated. Secondary limits cap concurrency at 100 and ~900 points/minute | `gh api /rate_limit --jq .resources` |
| GitHub GraphQL | 5,000 points/hour, cost roughly nodes divided by 100 | `gh api graphql -f query='{rateLimit{remaining resetAt}}'` |
| GitHub Search | 30/minute, and code search 10/minute. Capped at 1,000 results per search | `gh api /rate_limit --jq .resources.search` |
| GitLab.com | `GET /projects` 2,000 per 10 minutes authenticated | Read `RateLimit-*` headers with `curl -sD-` |
| Azure DevOps | 200 TSTU per rolling 5 minutes; throttling returns 429 with `TF400733` | `Retry-After`, `X-RateLimit-Remaining` headers |

Cap concurrency at about 4 and honor `Retry-After`. At organization scale the run is bounded by
rate limits long before it is bounded by anything else, so caching and a modest fan-out beat a
large one that spends its time backing off.

## 6. Ownership and history

```bash
# CODEOWNERS. GitHub uses the first found, in this order.
for p in .github/CODEOWNERS CODEOWNERS docs/CODEOWNERS; do
  gh api "repos/O/R/contents/$p" -H 'Accept: application/vnd.github.raw' 2>/dev/null && break
done
```

GitLab looks in the root, `.gitlab/` and `docs/`. Azure DevOps has no CODEOWNERS concept at all
- ownership there lives in branch policies (`az repos policy list`), which is a different shape
of answer and should be described as such rather than presented as equivalent.

Churn, for `quality.md`, needs a clone with history:

```bash
git log --since='2 years ago' --numstat --pretty=format: \
  | awk 'NF==3 {c[$3]+=$1+$2} END {for (f in c) printf "%d\t%s\n", c[f], f}' \
  | sort -rn | head -40

git shortlog -sn --since='1 year ago' | head -20
```

Churn crossed with complexity is the best cheap signal for where the risk in a repository
actually is. Churn alone mostly finds lockfiles.
