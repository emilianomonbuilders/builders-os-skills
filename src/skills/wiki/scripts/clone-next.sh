#!/bin/sh
# clone-next.sh - clone every project at the tip of its default branch.
#
# Usage:
#   clone-next.sh [--wiki DIR] [--only SLUG] [--json]      # --wiki defaults to ./wiki
#
# Reads wiki/map.json for each project's repo.url, discovers that repository's default branch
# rather than assuming one, and clones its tip into .buildersos/wikify/clones/next/<slug>.
# The discovered branch is written back into map.json as repo.default_branch.
#
# A project whose repo.source is "local" is skipped, not failed: its snapshot is copied from a
# folder by copy-local.sh, and there is no remote here to clone.
#
# Assuming "main" is how a repository whose default is master, develop or trunk gets cloned at
# a branch that does not exist - or, worse, at one that does and is stale.
#
# --depth 1 is deliberate and sufficient: diff-snapshots.sh compares two independent clones by
# tree listing, so neither side needs history.
#
# Exit codes: 0 all cloned, 1 internal error, 2 usage, 3 one or more failures.
#
# Requires: git, jq 1.6+.

set -u

WIKI="wiki"; ONLY=""; JSON=0

usage() { sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case "$1" in
        --wiki) [ $# -ge 2 ] || { echo "clone-next.sh: --wiki needs a directory" >&2; exit 2; }
                WIKI="$2"; shift 2 ;;
        --only) [ $# -ge 2 ] || { echo "clone-next.sh: --only needs a project slug" >&2; exit 2; }
                ONLY="$2"; shift 2 ;;
        --json) JSON=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "clone-next.sh: unexpected argument: $1" >&2; usage >&2; exit 2 ;;
    esac
done

command -v git >/dev/null 2>&1 || { echo "clone-next.sh: git is required" >&2; exit 1; }
command -v jq  >/dev/null 2>&1 || { echo "clone-next.sh: jq is required" >&2; exit 1; }

MAP="$WIKI/map.json"
[ -f "$MAP" ] || { echo "clone-next.sh: no $MAP - write the map skeleton first" >&2; exit 2; }
jq -e . "$MAP" >/dev/null 2>&1 || { echo "clone-next.sh: $MAP is not valid JSON" >&2; exit 1; }

ROOT=$(dirname "$WIKI")
CLONES="$ROOT/.buildersos/wikify/clones"

grep -qx '.buildersos/' "$ROOT/.gitignore" 2>/dev/null || {
    echo "clone-next.sh: .buildersos/ is not in $ROOT/.gitignore - refusing to clone." >&2
    echo "  A clone puts another team's source in this repository; a commit vendors it forever." >&2
    exit 3
}

TMP=$(mktemp -d) || { echo "clone-next.sh: cannot create a temp directory" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT HUP INT TERM
RESULTS="$TMP/results"; : > "$RESULTS"     # slug \t branch \t sha \t status \t detail

# Default branch, from the remote itself - provider-agnostic, and only git credentials needed.
discover_branch() { # url
    git ls-remote --symref "$1" HEAD 2>/dev/null \
        | awk '$1 == "ref:" { sub(/^refs\/heads\//, "", $2); print $2; exit }'
}

# Fallback for a server that does not answer symrefs.
discover_branch_via_cli() { # provider slug
    case "$1" in
        github) command -v gh   >/dev/null 2>&1 && gh repo view "$2" --json defaultBranchRef -q .defaultBranchRef.name 2>/dev/null ;;
        gitlab) command -v glab >/dev/null 2>&1 && glab repo view "$2" -F json 2>/dev/null | jq -r '.default_branch // empty' ;;
        azure)  command -v az   >/dev/null 2>&1 && az repos show --repository "$2" --query defaultBranch -o tsv 2>/dev/null | sed 's|^refs/heads/||' ;;
    esac
}

# Fields are separated by US (\037), not by a tab: a tab is IFS whitespace, so `read` collapses
# runs of them and an empty field in the middle silently shifts every field after it left.
jq -r '.projects // {} | to_entries[]
       | [.key, (.value.repo.url // ""), (.value.repo.provider // ""), (.value.repo.source // "")]
       | join("\u001f")' "$MAP" \
| while IFS="$(printf '\037')" read -r slug url provider source; do
    [ -n "$slug" ] || continue
    [ -z "$ONLY" ] || [ "$ONLY" = "$slug" ] || continue

    # A project whose snapshot came from a local folder has no remote to clone. copy-local.sh
    # owns it, and reporting it as a failure here would exit 3 over a project that is fine.
    if [ "$source" = "local" ]; then
        printf '%s\t\t\tlocal\tsnapshot comes from a local folder; copy-local.sh owns it\n' \
            "$slug" >> "$RESULTS"
        continue
    fi

    if [ -z "$url" ]; then
        printf '%s\t\t\tclone-failed\tno repo.url in map.json\n' "$slug" >> "$RESULTS"
        continue
    fi

    branch=$(discover_branch "$url")
    via="ls-remote"
    if [ -z "$branch" ]; then
        branch=$(discover_branch_via_cli "$provider" "$slug")
        via="provider-cli"
    fi
    if [ -z "$branch" ]; then
        printf '%s\t\t\tclone-failed\tdefault branch not discoverable\n' "$slug" >> "$RESULTS"
        continue
    fi

    dest="$CLONES/next/$slug"
    rm -rf "$dest"
    mkdir -p "$CLONES/next"
    if ! git clone -q --depth 1 --branch "$branch" "$url" "$dest" 2>"$TMP/err"; then
        printf '%s\t%s\t\tclone-failed\t%s\n' "$slug" "$branch" \
            "$(tr '\n' ' ' < "$TMP/err" | cut -c1-160)" >> "$RESULTS"
        continue
    fi
    sha=$(git -C "$dest" rev-parse HEAD)
    printf '%s\t%s\t%s\tcloned\tbranch via %s\n' "$slug" "$branch" "$sha" "$via" >> "$RESULTS"
done

# One atomic map.json update: the discovered branch per project.
awk -F'\t' '$2 != "" { printf "%s\t%s\n", $1, $2 }' "$RESULTS" > "$TMP/branches"
if [ -s "$TMP/branches" ]; then
    jq -R -s --slurpfile map "$MAP" '
        ($map[0]) as $m
        | (split("\n") | map(select(length > 0) | split("\t")) | map({(.[0]): .[1]}) | add) as $b
        | $m | .projects |= with_entries(
            if ($b[.key] // null) != null
            then .value.repo.default_branch = $b[.key]
            else . end)
    ' < "$TMP/branches" > "$TMP/map.json" && mv "$TMP/map.json" "$MAP" \
        || { echo "clone-next.sh: failed to update $MAP" >&2; exit 1; }
fi

if [ "$JSON" -eq 1 ]; then
    jq -R -s 'split("\n") | map(select(length > 0) | split("\t")
              | {project: .[0], branch: .[1], sha: .[2], status: .[3], detail: .[4]})' < "$RESULTS"
else
    awk -F'\t' '{printf "%-28s %-16s %-10.10s %-13s %s\n", $1, $2, $3, $4, $5}' "$RESULTS"
fi

failed=$(awk -F'\t' '$4 == "clone-failed"' "$RESULTS" | wc -l | tr -d ' ')
cloned=$(awk -F'\t' '$4 == "cloned"' "$RESULTS" | wc -l | tr -d ' ')
local_n=$(awk -F'\t' '$4 == "local"' "$RESULTS" | wc -l | tr -d ' ')
[ "$JSON" -eq 1 ] || echo "clone-next.sh: $cloned cloned, $failed failed, $local_n local."
[ "$failed" -eq 0 ] || exit 3
