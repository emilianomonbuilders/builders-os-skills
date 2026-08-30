#!/bin/sh
# clone-last.sh - rebuild the snapshot the wiki was last generated from.
#
# Usage:
#   clone-last.sh [--wiki DIR] [--only SLUG] [--json]      # --wiki defaults to ./wiki
#
# The clones under .buildersos/ are gitignored, so nothing on disk is guaranteed to survive
# between runs. <repo-root>/scripts/last-clones-hashes.sh is the committed record of what the
# last run read, and this script is what turns that record back into trees on disk, at
# .buildersos/wikify/clones/last/<slug>.
#
# Idempotent: a clone already sitting at the recorded commit is left alone, so on the machine
# that ran yesterday this does nothing. On a fresh machine it rebuilds the whole baseline.
#
# The record is parsed, never sourced. It is a .sh so a human can read and source it, but this
# script will not execute a file someone may have edited.
#
# A project whose repo.source is "local" is reported and skipped: no remote holds its snapshot,
# so a baseline that is not already on disk cannot be rebuilt from anywhere, and that project
# simply gets a full pass. A local run does not need this script at all.
#
# Exit codes: 0 every recorded commit is on disk, 1 internal error, 2 usage, 3 one or more
# baselines could not be rebuilt.
#
# Requires: git, jq 1.6+.

set -u

WIKI="wiki"; ONLY=""; JSON=0

usage() { sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case "$1" in
        --wiki) [ $# -ge 2 ] || { echo "clone-last.sh: --wiki needs a directory" >&2; exit 2; }
                WIKI="$2"; shift 2 ;;
        --only) [ $# -ge 2 ] || { echo "clone-last.sh: --only needs a project slug" >&2; exit 2; }
                ONLY="$2"; shift 2 ;;
        --json) JSON=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "clone-last.sh: unexpected argument: $1" >&2; usage >&2; exit 2 ;;
    esac
done

command -v git >/dev/null 2>&1 || { echo "clone-last.sh: git is required" >&2; exit 1; }
command -v jq  >/dev/null 2>&1 || { echo "clone-last.sh: jq is required" >&2; exit 1; }

ROOT=$(dirname "$WIKI")
MAP="$WIKI/map.json"
RECORD="$ROOT/scripts/last-clones-hashes.sh"
CLONES="$ROOT/.buildersos/wikify/clones"

if [ ! -f "$RECORD" ]; then
    echo "clone-last.sh: no $RECORD - there is no previous snapshot, so there is no baseline."
    echo "clone-last.sh: this is a first run; every project gets a full pass."
    exit 0
fi
[ -f "$MAP" ] || { echo "clone-last.sh: no $MAP - the record has hashes but nothing has the URLs" >&2; exit 2; }

TMP=$(mktemp -d) || { echo "clone-last.sh: cannot create a temp directory" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT HUP INT TERM
RESULTS="$TMP/results"; : > "$RESULTS"     # slug \t sha \t status \t detail

# Parse, do not source: "<slug> <sha>" lines, whatever wrapper they sit in.
grep -Eo '^[[:space:]]*[a-z0-9][a-z0-9._-]*[[:space:]]+[0-9a-f]{7,40}[[:space:]]*$' "$RECORD" \
    | awk '{printf "%s\t%s\n", $1, $2}' > "$TMP/record"

if [ ! -s "$TMP/record" ]; then
    echo "clone-last.sh: $RECORD holds no \"<project> <sha>\" lines" >&2
    exit 3
fi

while IFS="$(printf '\t')" read -r slug sha; do
    [ -n "$slug" ] || continue
    [ -z "$ONLY" ] || [ "$ONLY" = "$slug" ] || continue

    dest="$CLONES/last/$slug"

    if [ -d "$dest/.git" ] && [ "$(git -C "$dest" rev-parse HEAD 2>/dev/null)" = "$sha" ]; then
        printf '%s\t%s\tready\talready on disk at this commit\n' "$slug" "$sha" >> "$RESULTS"
        continue
    fi

    # A local project's baseline is the previous run's snapshot, rotated into place by
    # record-hashes.sh. There is no remote holding that commit, so there is nothing to rebuild
    # from - and calling that "unreachable" would exit 3 over the ordinary state of a local run.
    # Gone from disk means a full pass for that project, which diff-snapshots.sh already routes.
    if [ "$(jq -r --arg s "$slug" '.projects[$s].repo.source // ""' "$MAP")" = "local" ]; then
        printf '%s\t%s\tlocal-baseline\tsnapshot came from a local folder; nothing to rebuild from\n' \
            "$slug" "$sha" >> "$RESULTS"
        continue
    fi

    url=$(jq -r --arg s "$slug" '.projects[$s].repo.url // ""' "$MAP")
    if [ -z "$url" ]; then
        printf '%s\t%s\tbaseline-unreachable\tno repo.url in map.json\n' "$slug" "$sha" >> "$RESULTS"
        continue
    fi

    rm -rf "$dest"; mkdir -p "$CLONES/last"

    # Cheapest first: one commit, by sha. Servers that refuse a bare sha fall back to a
    # blobless full-history clone, which carries the commit and fetches only the tree read.
    ok=0
    if git init -q "$dest" 2>/dev/null \
        && git -C "$dest" remote add origin "$url" 2>/dev/null \
        && git -C "$dest" fetch -q --depth 1 origin "$sha" 2>/dev/null \
        && git -C "$dest" checkout -q --detach "$sha" 2>/dev/null; then
        ok=1
    else
        rm -rf "$dest"
        if git clone -q --filter=blob:none "$url" "$dest" 2>"$TMP/err" \
            && git -C "$dest" checkout -q --detach "$sha" 2>>"$TMP/err"; then
            ok=1
        fi
    fi

    if [ "$ok" -eq 1 ] && [ "$(git -C "$dest" rev-parse HEAD 2>/dev/null)" = "$sha" ]; then
        printf '%s\t%s\trebuilt\tcloned at the recorded commit\n' "$slug" "$sha" >> "$RESULTS"
    else
        rm -rf "$dest"
        printf '%s\t%s\tbaseline-unreachable\tthe recorded commit is gone from the remote\n' \
            "$slug" "$sha" >> "$RESULTS"
    fi
done < "$TMP/record"

if [ "$JSON" -eq 1 ]; then
    jq -R -s 'split("\n") | map(select(length > 0) | split("\t")
              | {project: .[0], sha: .[1], status: .[2], detail: .[3]})' < "$RESULTS"
else
    awk -F'\t' '{printf "%-28s %-10.10s %-22s %s\n", $1, $2, $3, $4}' "$RESULTS"
fi

lost=$(awk -F'\t' '$3 == "baseline-unreachable"' "$RESULTS" | wc -l | tr -d ' ')
local_n=$(awk -F'\t' '$3 == "local-baseline"' "$RESULTS" | wc -l | tr -d ' ')
[ "$JSON" -eq 1 ] || {
    echo "clone-last.sh: $(awk -F'\t' '$3 != "baseline-unreachable" && $3 != "local-baseline"' "$RESULTS" | wc -l | tr -d ' ') baselines ready, $lost unreachable, $local_n local."
    [ "$lost" -eq 0 ] || echo "clone-last.sh: an unreachable baseline is a full pass for that project, not a silent one."
}
[ "$lost" -eq 0 ] || exit 3
