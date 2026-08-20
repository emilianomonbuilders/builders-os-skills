#!/bin/sh
# verify-hashes.sh - prove the recorded hashes are real commits, without re-cloning.
#
# Usage:
#   verify-hashes.sh [--wiki DIR] [--json]           # --wiki defaults to ./wiki
#
# A separate script from record-hashes.sh on purpose: a writer that verifies its own output
# proves nothing. This one re-reads <repo-root>/scripts/last-clones-hashes.sh from disk and, for
# every entry, checks three things that a fabricated or half-updated hash cannot survive:
#
#   1. the commit exists in the clone on disk         git rev-parse --verify <sha>^{commit}
#   2. it is the commit that clone is sitting at      git rev-parse HEAD
#   3. it agrees with map.json repo.sha
#
# plus that the project sets in the record and in map.json match, in both directions.
#
# No network and no clone: it verifies what is there. A project whose baseline is not on disk is
# reported unverified rather than passed, because silence and success must not look the same -
# run clone-last.sh first.
#
# Exit codes: 0 every hash verified, 1 internal error, 2 usage, 3 findings.
#
# Requires: git, jq 1.6+.

set -u

WIKI="wiki"; JSON=0

usage() { sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case "$1" in
        --wiki) [ $# -ge 2 ] || { echo "verify-hashes.sh: --wiki needs a directory" >&2; exit 2; }
                WIKI="$2"; shift 2 ;;
        --json) JSON=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "verify-hashes.sh: unexpected argument: $1" >&2; usage >&2; exit 2 ;;
    esac
done

command -v git >/dev/null 2>&1 || { echo "verify-hashes.sh: git is required" >&2; exit 1; }
command -v jq  >/dev/null 2>&1 || { echo "verify-hashes.sh: jq is required" >&2; exit 1; }

ROOT=$(dirname "$WIKI")
MAP="$WIKI/map.json"
RECORD="$ROOT/scripts/last-clones-hashes.sh"
CLONES="$ROOT/.buildersos/wikify/clones"

TMP=$(mktemp -d) || { echo "verify-hashes.sh: cannot create a temp directory" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT HUP INT TERM
F="$TMP/findings"; : > "$F"
add() { printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$F"; }

report() {
    n=$(awk 'END {print NR+0}' "$F")
    if [ "$JSON" -eq 1 ]; then
        sort -t"$(printf '\t')" -k1,1 -k2,2 "$F" \
        | jq -Rs 'split("\n") | map(select(length > 0) | split("\t")
                  | {check: .[0], subject: .[1], message: .[2]})'
    elif [ "$n" -eq 0 ]; then
        echo "verify-hashes.sh: clean - every recorded hash is a real commit and agrees with map.json."
    else
        sort -t"$(printf '\t')" -k1,1 -k2,2 "$F" \
        | awk -F'\t' '{printf "%-4s  %-30s  %s\n", $1, $2, $3}'
        echo ""
        echo "verify-hashes.sh: $n finding(s). The run does not publish on a finding."
    fi
    [ "$n" -eq 0 ] || exit 3
    exit 0
}

[ -f "$MAP" ] || { echo "verify-hashes.sh: no $MAP" >&2; exit 2; }
if [ ! -f "$RECORD" ]; then
    add H01 "scripts/last-clones-hashes.sh" "does not exist; the snapshot the wiki cites cannot be rebuilt"
    report
fi

grep -Eo '^[[:space:]]*[a-z0-9][a-z0-9._-]*[[:space:]]+[0-9a-f]{7,40}[[:space:]]*$' "$RECORD" \
    | awk '{printf "%s\t%s\n", $1, $2}' | sort > "$TMP/record"

if [ ! -s "$TMP/record" ]; then
    add H01 "scripts/last-clones-hashes.sh" "holds no \"<project> <sha>\" lines"
    report
fi

dups=$(cut -f1 "$TMP/record" | uniq -d)
for d in $dups; do add H01 "$d" "listed more than once in the record"; done

while IFS="$(printf '\t')" read -r slug sha; do
    [ -n "$slug" ] || continue

    if ! jq -e --arg s "$slug" '.projects | has($s)' "$MAP" >/dev/null 2>&1; then
        add H02 "$slug" "in the record but not in map.json .projects"
        continue
    fi

    map_sha=$(jq -r --arg s "$slug" '.projects[$s].repo.sha // ""' "$MAP")
    if [ -z "$map_sha" ]; then
        add H02 "$slug" "map.json has no repo.sha, so nothing corroborates the record"
    elif [ "$map_sha" != "$sha" ]; then
        add H02 "$slug" "record says $sha, map.json says $map_sha"
    fi

    d="$CLONES/last/$slug"
    if [ ! -d "$d/.git" ]; then
        add H03 "$slug" "no clone at $d - unverified, not verified. Run clone-last.sh first"
        continue
    fi
    if ! git -C "$d" rev-parse --verify -q "${sha}^{commit}" >/dev/null 2>&1; then
        add H03 "$slug" "$sha is not a commit in the clone on disk"
        continue
    fi
    head=$(git -C "$d" rev-parse HEAD 2>/dev/null)
    [ "$head" = "$sha" ] || add H03 "$slug" "clone is at $head, the record says $sha"
done < "$TMP/record"

jq -r '.projects // {} | keys[]' "$MAP" | while read -r slug; do
    [ -n "$slug" ] || continue
    cut -f1 "$TMP/record" | grep -qxF "$slug" \
        || add H04 "$slug" "in map.json .projects but absent from the record"
done

report
