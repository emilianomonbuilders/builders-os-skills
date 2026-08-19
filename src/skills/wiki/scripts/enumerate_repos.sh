#!/bin/sh
# enumerate_repos.sh - list every repository in scope, keyed by an immutable handle.
#
# Usage:
#   enumerate_repos.sh --provider github --scope ORG   [--include-archived] [--limit N]
#   enumerate_repos.sh --provider gitlab --scope GROUP [--include-archived]
#   enumerate_repos.sh --provider azure  --scope ORG_URL [--project NAME]
#   enumerate_repos.sh --merge a.json b.json
#
# Writes _state/inventory.json, or the merged inventory to stdout with --merge.
#
# Two things here are load-bearing. First, the project id comes from the provider's numeric or
# GUID handle, never the name: repositories get renamed, and a name-derived id would orphan
# every citation ever written against that project. Second, a page that fails does not abort
# the run - it is recorded in errors[] and the exit code becomes 5. A single unreadable
# repository must not cost you the other nineteen hundred, but it must also not disappear.
#
# Exit: 0 complete, 3 auth or CLI missing, 5 completed with per-repository errors.

set -eu
. "$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)/lib/common.sh"

PROVIDER=""; SCOPE=""; AZ_PROJECT=""; LIMIT=4000; INCLUDE_ARCHIVED=0; MERGE=0

while [ $# -gt 0 ]; do
  case "$1" in
    --provider) PROVIDER=$2; shift 2 ;;
    --scope) SCOPE=$2; shift 2 ;;
    --project) AZ_PROJECT=$2; shift 2 ;;
    --limit) LIMIT=$2; shift 2 ;;
    --include-archived) INCLUDE_ARCHIVED=1; shift ;;
    --wiki) WIKI_ROOT=$2; export WIKI_ROOT; shift 2 ;;
    --merge) MERGE=1; shift; break ;;
    -h|--help) sed -n '2,20p' "$0"; exit $EX_OK ;;
    *) _die $EX_USAGE "unknown argument: $1" ;;
  esac
done

if [ "$MERGE" = "1" ]; then
  jq -s '{schema: 1,
          generated_at: (.[0].generated_at // "unknown"),
          repos: (map(.repos) | add | unique_by(.project_id)),
          errors: (map(.errors // []) | add)}' "$@"
  exit $EX_OK
fi

[ -n "$PROVIDER" ] || _die $EX_USAGE "--provider is required"
[ -n "$SCOPE" ] || _die $EX_USAGE "--scope is required"
_ensure_state
STATE=$(_state_dir)
OUT=$(_tmp repos); : > "$OUT"
ERRS=$(_tmp errs); : > "$ERRS"

_note_err() { jq -nc --arg scope "$1" --arg msg "$2" '{scope: $scope, error: $msg}' >> "$ERRS"; }

case "$PROVIDER" in
  github)
    _have gh || _die $EX_PRECOND "gh is not installed (brew install gh)"
    gh auth status >/dev/null 2>&1 || _die $EX_PRECOND "gh is not authenticated: gh auth login --scopes read:org"
    _info "enumerating github org $SCOPE"
    # --limit must be raised explicitly: the default is 30, and a silent truncation at 30
    # repositories would look exactly like a small organization.
    if ! gh repo list "$SCOPE" --limit "$LIMIT" \
        --json id,name,nameWithOwner,url,description,defaultBranchRef,isArchived,isFork,visibility,pushedAt,diskUsage,primaryLanguage,repositoryTopics \
        > "$OUT.raw" 2>"$OUT.err"; then
      _note_err "$SCOPE" "$(head -3 "$OUT.err" | tr '\n' ' ')"
      printf '[]' > "$OUT.raw"
    fi
    jq --arg archived "$INCLUDE_ARCHIVED" '
      map(select($archived == "1" or (.isArchived | not)))
      | map({provider: "github",
             handle: (.id | tostring),
             full_name: .nameWithOwner,
             slug: .name,
             clone_url: (.url + ".git"),
             web_url: .url,
             description: (.description // ""),
             default_branch: (.defaultBranchRef.name // "main"),
             archived: .isArchived, fork: .isFork,
             visibility: (.visibility | ascii_downcase),
             pushed_at: .pushedAt,
             size_kb: (.diskUsage // 0),
             primary_language: (.primaryLanguage.name // null),
             topics: [(.repositoryTopics // [])[] | .topic.name]})' "$OUT.raw" > "$OUT"
    ;;

  gitlab)
    _have glab || _die $EX_PRECOND "glab is not installed (brew install glab)"
    glab auth status >/dev/null 2>&1 || _die $EX_PRECOND "glab is not authenticated: glab auth login"
    _info "enumerating gitlab group $SCOPE (including subgroups)"
    # include_subgroups defaults to false, which quietly returns only the top level of a
    # nested group structure - the most common way a GitLab traversal under-reports.
    ENC=$(printf '%s' "$SCOPE" | jq -sRr @uri)
    if ! glab api --paginate \
        "groups/$ENC/projects?include_subgroups=true&with_shared=false&archived=$([ "$INCLUDE_ARCHIVED" = 1 ] && echo '' || echo 'false')&per_page=100&order_by=last_activity_at" \
        > "$OUT.raw" 2>"$OUT.err"; then
      _note_err "$SCOPE" "$(head -3 "$OUT.err" | tr '\n' ' ')"
      printf '[]' > "$OUT.raw"
    fi
    jq -s 'flatten
      | map({provider: "gitlab",
             handle: (.id | tostring),
             full_name: .path_with_namespace,
             slug: .path,
             clone_url: .http_url_to_repo,
             web_url: .web_url,
             description: (.description // ""),
             default_branch: (.default_branch // "main"),
             archived: (.archived // false), fork: (.forked_from_project != null),
             visibility: .visibility,
             pushed_at: .last_activity_at,
             size_kb: ((.statistics.repository_size // 0) / 1024 | floor),
             primary_language: null,
             topics: (.topics // [])})' "$OUT.raw" > "$OUT"
    ;;

  azure)
    _have az || _die $EX_PRECOND "az is not installed (brew install azure-cli)"
    az extension show --name azure-devops >/dev/null 2>&1 || _die $EX_PRECOND "run: az extension add --name azure-devops"
    _info "enumerating azure devops org $SCOPE"
    # az repos list is per-project and has no pagination flags, so projects are enumerated
    # first and iterated. A project that fails is recorded and the loop continues.
    if [ -n "$AZ_PROJECT" ]; then PROJECTS="$AZ_PROJECT"
    else PROJECTS=$(az devops project list --org "$SCOPE" --query '[].name' -o tsv 2>/dev/null || true); fi
    [ -n "$PROJECTS" ] || _die $EX_PRECOND "no Azure DevOps projects visible; check AZURE_DEVOPS_EXT_PAT (needs vso.project)"
    printf '[]' > "$OUT"
    printf '%s\n' "$PROJECTS" | while IFS= read -r proj; do
      [ -n "$proj" ] || continue
      if ! az repos list --org "$SCOPE" --project "$proj" -o json > "$OUT.p" 2>"$OUT.err"; then
        _note_err "$proj" "$(head -3 "$OUT.err" | tr '\n' ' ')"; continue
      fi
      jq --arg org "$SCOPE" --arg proj "$proj" '
        map({provider: "azure",
             handle: .id,
             full_name: ($proj + "/" + .name),
             slug: .name,
             clone_url: .remoteUrl,
             web_url: .webUrl,
             description: "",
             default_branch: ((.defaultBranch // "refs/heads/main") | sub("^refs/heads/"; "")),
             archived: (.isDisabled // false), fork: (.isFork // false),
             visibility: "private",
             pushed_at: null,
             size_kb: ((.size // 0) / 1024 | floor),
             primary_language: null,
             topics: []})' "$OUT.p" > "$OUT.p2"
      jq -s 'add' "$OUT" "$OUT.p2" > "$OUT.merged" && mv "$OUT.merged" "$OUT"
    done
    ;;

  *) _die $EX_USAGE "unknown provider: $PROVIDER (github, gitlab, azure)" ;;
esac

# Project ids are minted here rather than in jq, because they hash a provider handle and jq
# has no hash builtin. The handle, not the name, is what makes an id survive a rename.
IDS=$(_tmp ids)
jq -r '.[] | .provider + "\t" + .handle' "$OUT" | while IFS="$(printf '\t')" read -r prov handle; do
  _prj_id "$prov" "$handle"; printf '\n'
done | jq -R -s 'split("\n") | map(select(length > 0))' > "$IDS"

INV=$(jq --slurpfile ids "$IDS" --arg now "$(_now)" --slurpfile errs "$ERRS" '
  ($ids[0] // []) as $i
  | {schema: 1, generated_at: $now,
     repos: [range(0; length) as $n | .[$n] + {project_id: $i[$n]}],
     errors: ($errs // [])}
  | .counts = {repos: (.repos | length), errors: (.errors | length)}' "$OUT")

printf '%s' "$INV" | _write_json "$STATE/inventory.json"
printf '%s' "$INV" | jq -r '"  \(.counts.repos) repositories, \(.counts.errors) errors -> _state/inventory.json"' >&2

ERRC=$(printf '%s' "$INV" | jq '.counts.errors')
[ "$ERRC" -gt 0 ] && { _warn "$ERRC scopes failed; they are listed in inventory.json errors[] and are NOT in the repo list"; exit $EX_PARTIAL; }
exit $EX_OK
