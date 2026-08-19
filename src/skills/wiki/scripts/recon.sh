#!/bin/sh
# recon.sh - cheap per-repository harvest. No deep file reads.
#
# Usage:
#   recon.sh [--wiki DIR] [--only prj.gh123] [--jobs N] [--clone]
#
# One tree listing per repository plus a short whitelist of manifests. That is the entire
# budget, and it is deliberate: reading files to decide what to document is how a traversal
# runs out of context somewhere around repository forty. Paths alone answer most of the
# question - a repository with a migrations/ directory has a data model whether or not anyone
# reads the migrations.
#
# Manifests are read whole or not at all. A half-read package.json produces a dependency list
# that looks complete and is not, and nothing downstream can tell the difference - so a
# truncated read sets parse_status and contributes zero dependency facts.
#
# Writes _state/recon/<project-id>.json
# Exit: 0 ok, 3 missing inventory, 5 some repositories failed.

set -eu
. "$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)/lib/common.sh"

ONLY=""; JOBS=4; USE_CLONE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --wiki) WIKI_ROOT=$2; export WIKI_ROOT; shift 2 ;;
    --wiki=*) WIKI_ROOT=${1#*=}; export WIKI_ROOT; shift ;;
    --only) ONLY=$2; shift 2 ;;
    --jobs) JOBS=$2; shift 2 ;;
    --clone) USE_CLONE=1; shift ;;
    -h|--help) sed -n '2,20p' "$0"; exit $EX_OK ;;
    *) _die $EX_USAGE "unknown argument: $1" ;;
  esac
done

_ensure_state
STATE=$(_state_dir)
INV="$STATE/inventory.json"
[ -f "$INV" ] || _die $EX_PRECOND "no inventory at $INV - run enumerate_repos.sh first"
_need jq

MANIFESTS='package.json pnpm-workspace.yaml turbo.json nx.json lerna.json go.mod go.work Cargo.toml pyproject.toml requirements.txt Gemfile composer.json pom.xml build.gradle build.gradle.kts settings.gradle deno.json mix.exs pubspec.yaml Chart.yaml docker-compose.yml catalog-info.yaml'

FAILED=0

# _tree PROVIDER FULL_NAME HANDLE BRANCH -> newline-separated paths on stdout
# One call per repository. Truncation is reported by the caller rather than swallowed: a tree
# the provider cut short means every signal below is a lower bound, and a reader has to know.
_tree() {
  case "$1" in
    github)
      gh api "repos/$2/git/trees/$4?recursive=1" --cache 6h 2>/dev/null \
        | jq -r '(if .truncated then "\u0000TRUNCATED" else empty end), (.tree[]? | select(.type == "blob") | .path)' ;;
    gitlab)
      glab api --paginate "projects/$3/repository/tree?recursive=true&per_page=100&ref=$4" 2>/dev/null \
        | jq -s -r 'flatten | .[]? | select(.type == "blob") | .path' ;;
    azure)
      az rest --method get --uri "$2/_apis/git/repositories/$3/items?scopePath=/&recursionLevel=full&api-version=7.1" 2>/dev/null \
        | jq -r '.value[]? | select(.gitObjectType == "blob") | .path | ltrimstr("/")' ;;
  esac
}

# _readfile PROVIDER FULL_NAME HANDLE BRANCH PATH -> file contents on stdout
_readfile() {
  case "$1" in
    github) gh api "repos/$2/contents/$5?ref=$4" -H 'Accept: application/vnd.github.raw' --cache 6h 2>/dev/null ;;
    gitlab) glab api "projects/$3/repository/files/$(printf '%s' "$5" | jq -sRr @uri)/raw?ref=$4" 2>/dev/null ;;
    azure)  az rest --method get --uri "$2/_apis/git/repositories/$3/items?path=/$5&includeContent=true&api-version=7.1" 2>/dev/null | jq -r '.content // empty' ;;
  esac
}

_recon_one() {
  pid=$1; provider=$2; full=$3; handle=$4; branch=$5; slug=$6; lang=$7
  out="$STATE/recon/$pid.json"
  paths=$(_tmp "paths.$pid")

  if [ "$USE_CLONE" = "1" ]; then
    # Blobless and shallow: full path listing, no file contents until something asks.
    c="$STATE/clones/$pid"
    if [ ! -d "$c/.git" ]; then
      # Retry without --branch when the recorded default branch is not there. Repositories get
      # their default branch renamed (master to main, most often) and the inventory can be a
      # run behind; falling back to the remote's own HEAD recovers the repository instead of
      # dropping it from the traversal over a stale name.
      if ! git clone --quiet --filter=blob:none --depth=1 --single-branch --no-tags \
             --branch "$branch" "$8" "$c" 2>/dev/null; then
        rm -rf "$c"
        if git clone --quiet --filter=blob:none --depth=1 --single-branch --no-tags "$8" "$c" 2>/dev/null; then
          _warn "$slug: recorded default branch '$branch' not found; used the remote's HEAD instead"
        else
          _warn "clone failed: $full"; return 1
        fi
      fi
    else
      git -C "$c" fetch --quiet --depth=1 --filter=blob:none origin "$branch" 2>/dev/null || true
    fi
    git -C "$c" ls-tree -r --name-only HEAD > "$paths" 2>/dev/null || return 1
    sha=$(git -C "$c" rev-parse HEAD 2>/dev/null || printf 'unknown')
    truncated=false
  else
    _tree "$provider" "$full" "$handle" "$branch" > "$paths.raw" 2>/dev/null || { _warn "tree listing failed: $full"; return 1; }
    if head -1 "$paths.raw" | grep -q 'TRUNCATED'; then truncated=true; tail -n +2 "$paths.raw" > "$paths"
    else truncated=false; cp "$paths.raw" "$paths"; fi
    sha=""
  fi

  [ -s "$paths" ] || { _warn "empty tree: $full"; return 1; }

  # Manifests: read whole, or record the failure. parse_status is what stops a truncated
  # read from silently becoming a confident dependency list.
  mans=$(_tmp "mans.$pid"); : > "$mans"
  for m in $MANIFESTS; do
    grep -qx "$m" "$paths" || continue
    body=$(_tmp "man.$pid"); : > "$body"
    # In clone mode the file is already local; going back to the provider API for it would be
    # a wasted round trip and would fail wherever the API is unavailable.
    if [ "$USE_CLONE" = "1" ]; then
      cp "$STATE/clones/$pid/$m" "$body" 2>/dev/null || : > "$body"
    else
      _readfile "$provider" "$full" "$handle" "$branch" "$m" > "$body" 2>/dev/null || : > "$body"
    fi
    if [ -s "$body" ]; then
      status=complete; reason=null
    else
      status=failed; reason='"could not be read in full"'
    fi
    jq -nc --arg path "$m" --arg status "$status" --argjson reason "$reason" \
      '{path: $path, parse_status: $status, reason: $reason}' >> "$mans"
    rm -f "$body"
  done

  # Signals are derived from paths, which is cheap and hard to get wrong.
  jq -R -s --arg pid "$pid" --arg slug "$slug" --arg sha "$sha" --arg lang "$lang" \
     --arg truncated "$truncated" --arg now "$(_now)" '
    (split("\n") | map(select(length > 0))) as $p
    | ($p | length) as $n
    | def has($re): ($p | any(test($re; "i")));
      {project_id: $pid, slug: $slug, harvested_at: $now,
       ref_sha: (if $sha == "" then null else $sha end),
       file_count: $n,
       truncated: ($truncated == "true"),
       primary_language: (if $lang == "" then null else $lang end),
       signals: {
         migrations: has("(^|/)(migrations?|migrate|alembic|liquibase|flyway)/"),
         orm:        has("(^|/)(schema\\.prisma|schema\\.rb|models\\.py|entity/|entities/)"),
         schema:     has("\\.(sql|prisma)$"),
         container:  has("(^|/)dockerfile"),
         k8s:        has("(^|/)(k8s|kubernetes|helm|charts)/|(^|/)chart\\.yaml$"),
         iac:        has("\\.tf$|(^|/)serverless\\.ya?ml$|(^|/)pulumi\\."),
         serverless: has("(^|/)serverless\\.ya?ml$|(^|/)template\\.ya?ml$"),
         openapi:    has("(openapi|swagger)\\.(ya?ml|json)$"),
         proto:      has("\\.proto$"),
         graphql:    has("\\.(graphql|graphqls|gql)$"),
         auth:       has("(auth|oauth|jwt|session|rbac|permission)"),
         secrets:    has("(^|/)\\.env|secrets?\\.(ya?ml|json)$"),
         tests:      has("(^|/)(tests?|spec|__tests__)/|\\.(test|spec)\\."),
         ci:         has("(^|/)\\.github/workflows/|(^|/)\\.gitlab-ci\\.yml$|azure-pipelines"),
         adr:        has("(^|/)(adr|decisions|rfcs)/"),
         flags:      has("(feature[_-]?flags?|launchdarkly|unleash|flagsmith)"),
         monorepo:   has("(^|/)(pnpm-workspace\\.yaml|turbo\\.json|nx\\.json|lerna\\.json|go\\.work|rush\\.json)$"),
         codegen_risk: has("(_pb\\.|\\.generated\\.|\\.g\\.dart$|_generated\\.|/gen/)"),
         public_api: has("(openapi|swagger)\\.(ya?ml|json)$"),
         sdk:        has("(^|/)(sdk|client)s?/"),
         webhooks:   has("webhook"),
         queue:      has("(kafka|rabbit|amqp|sqs|sns|pubsub|nats)"),
         scheduler:  has("(^|/)(cron|jobs?|scheduler)/"),
         codeowners: has("(^|/)codeowners$"),
         history:    ($sha != "")
       },
       entrypoints: [$p[] | select(test("(^|/)(main|index|app|server)\\.(go|ts|tsx|js|py|rb|rs|java|kt)$"))][0:10],
       candidate_paths: {
         routes:  [$p[] | select(test("(rout|handler|controller|endpoint|api)"; "i"))][0:20],
         schema:  [$p[] | select(test("(migration|schema|model|entity)"; "i"))][0:20],
         clients: [$p[] | select(test("(client|gateway|adapter|repository)"; "i"))][0:20]
       },
       counts: {files: $n, routes: 0, provides: 0, consumes: 0, entities: 0,
                constraints: 0, capabilities: 0, dangling: 0, unclaimed: 0}}
    # repo_type drives which type-specific document a project gets. Ordering matters: infra
    # and pipeline are checked before backend, because a terraform repository frequently also
    # contains a go.mod and would otherwise be filed as a service.
    | .repo_type = (
        if .signals.iac then "infra"
        elif ($p | any(test("(^|/)(dags|dbt_project\\.yml|models/.*\\.sql)"; "i"))) then "pipeline"
        elif ($p | any(test("(^|/)(ios|android)/|\\.(swift|kt)$|pubspec\\.yaml$"))) then "mobile"
        elif ($p | any(test("\\.(tsx|jsx|vue|svelte)$"))) then "frontend"
        elif ($p | any(test("(^|/)(cmd|internal|src/main)/|\\.(go|java|rb|py)$"))) then "backend"
        elif ($p | any(test("(^|/)(lib|src)/index\\.|\\.d\\.ts$"))) then "library"
        else "generic" end)
    ' "$paths" > "$out.partial"

  # No process substitution: /bin/sh is dash on many images and would fail here.
  mansarr=$(_tmp "mansarr.$pid")
  jq -s '.' < "$mans" > "$mansarr" 2>/dev/null || printf '[]' > "$mansarr"
  jq --slurpfile m "$mansarr" '.manifests = ($m[0] // [])' "$out.partial" > "$out.tmp" 2>/dev/null \
    || cp "$out.partial" "$out.tmp"
  mv "$out.tmp" "$out"
  rm -f "$mansarr"
  rm -f "$out.partial" "$paths" "$paths.raw" "$mans"
  _info "$slug  type=$(jq -r .repo_type "$out")  files=$(jq -r .file_count "$out")$(jq -r 'if .truncated then "  TRUNCATED" else "" end' "$out")"
}

TOTAL=$(jq '.repos | length' "$INV")
_log "recon over $TOTAL repositories"

jq -r '.repos[] | [.project_id, .provider, .full_name, .handle, .default_branch, .slug, (.primary_language // ""), .clone_url] | @tsv' "$INV" \
| while IFS="$(printf '\t')" read -r pid provider full handle branch slug lang clone; do
    [ -z "$ONLY" ] || [ "$ONLY" = "$pid" ] || continue
    _recon_one "$pid" "$provider" "$full" "$handle" "$branch" "$slug" "$lang" "$clone" || {
      FAILED=$((FAILED + 1))
      jq -nc --arg pid "$pid" --arg slug "$slug" --arg now "$(_now)" \
        '{project_id: $pid, slug: $slug, harvested_at: $now, failed: true,
          reason: "tree listing or clone failed", signals: {}, counts: {files: 0}}' \
        > "$STATE/recon/$pid.json"
    }
  done

DONE=$(ls -1 "$STATE/recon" 2>/dev/null | wc -l | tr -d ' ')
BAD=$(jq -s '[.[] | select(.failed == true)] | length' "$STATE/recon"/*.json 2>/dev/null || echo 0)
_log "recon complete: $DONE files, $BAD failed"
[ "$BAD" -gt 0 ] && exit $EX_PARTIAL
exit $EX_OK
