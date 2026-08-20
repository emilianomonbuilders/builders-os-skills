#!/bin/sh
# diff-snapshots.sh - what moved between the last snapshot and the next one.
#
# Usage:
#   diff-snapshots.sh [--wiki DIR] [--only SLUG] [--json]   # --wiki defaults to ./wiki
#
# Compares .buildersos/wikify/clones/last/<slug> against .../next/<slug> and writes one report
# per project to .buildersos/wikify/diff/<slug>.json, plus a run summary.
#
# The comparison is a tree listing on each side, not a git diff: the two snapshots are
# independent shallow clones with no shared objects, and `git ls-tree -r HEAD` needs none.
# Same path, different blob sha is a modification; present on one side only is an add or a
# delete. Renames are reported as an add plus a delete, which carries the same consequence for
# a citation as a rename would.
#
# stale_sources is the part that earns this script: the `sources` frontmatter of the documents
# already written for that project, filtered down to the entries pointing into files that moved.
# Nothing else in the system can produce that list, and without it a stale citation survives
# every refresh looking perfectly well-formed.
#
# Exit codes: 0 report written for every project, 1 internal error, 2 usage.
#
# Requires: git, jq 1.6+, POSIX awk.

set -u

WIKI="wiki"; ONLY=""; JSON=0

usage() { sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case "$1" in
        --wiki) [ $# -ge 2 ] || { echo "diff-snapshots.sh: --wiki needs a directory" >&2; exit 2; }
                WIKI="$2"; shift 2 ;;
        --only) [ $# -ge 2 ] || { echo "diff-snapshots.sh: --only needs a project slug" >&2; exit 2; }
                ONLY="$2"; shift 2 ;;
        --json) JSON=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "diff-snapshots.sh: unexpected argument: $1" >&2; usage >&2; exit 2 ;;
    esac
done

command -v git >/dev/null 2>&1 || { echo "diff-snapshots.sh: git is required" >&2; exit 1; }
command -v jq  >/dev/null 2>&1 || { echo "diff-snapshots.sh: jq is required" >&2; exit 1; }

MAP="$WIKI/map.json"
[ -f "$MAP" ] || { echo "diff-snapshots.sh: no $MAP" >&2; exit 2; }

ROOT=$(dirname "$WIKI")
CLONES="$ROOT/.buildersos/wikify/clones"
DIFFDIR="$ROOT/.buildersos/wikify/diff"
RECORD="$ROOT/scripts/last-clones-hashes.sh"
mkdir -p "$DIFFDIR"

TMP=$(mktemp -d) || { echo "diff-snapshots.sh: cannot create a temp directory" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT HUP INT TERM
SUMMARY="$TMP/summary"; : > "$SUMMARY"

MANIFESTS='package.json package-lock.json yarn.lock pnpm-lock.yaml go.mod go.sum pom.xml
build.gradle build.gradle.kts Cargo.toml Cargo.lock pyproject.toml requirements.txt Pipfile
Gemfile Gemfile.lock composer.json mix.exs pubspec.yaml Podfile Package.swift'

is_manifest() { # path
    base=$(basename "$1")
    case "$base" in *.csproj|*.fsproj) return 0 ;; esac
    for m in $MANIFESTS; do [ "$base" = "$m" ] && return 0; done
    return 1
}

# `sources: ["a.go:1-2", "b.go"]` from a document's frontmatter, one entry per line.
doc_sources() { # file
    awk '
        NR == 1 && $0 != "---" { exit }
        NR == 1 { next }
        $0 == "---" { exit }
        /^sources:[ \t]*/ { sub(/^sources:[ \t]*/, ""); print; exit }
    ' "$1" \
    | sed -e 's/^[[:space:]]*\[//' -e 's/\][[:space:]]*$//' \
    | tr ',' '\n' \
    | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/^"//' -e 's/"$//' \
    | grep -v '^$'
}

jq -r '.projects // {} | keys[]' "$MAP" | while read -r slug; do
    [ -n "$slug" ] || continue
    [ -z "$ONLY" ] || [ "$ONLY" = "$slug" ] || continue

    next_dir="$CLONES/next/$slug"
    last_dir="$CLONES/last/$slug"
    out="$DIFFDIR/$slug.json"

    if [ ! -d "$next_dir/.git" ]; then
        jq -n --arg p "$slug" '{project: $p, status: "clone-failed", last: null, next: null,
            counts: {added: 0, modified: 0, deleted: 0}, manifests_changed: [],
            changed: [], stale_sources: []}' > "$out"
        printf '%s\tclone-failed\t0\n' "$slug" >> "$SUMMARY"
        continue
    fi

    next_sha=$(git -C "$next_dir" rev-parse HEAD)

    if [ ! -d "$last_dir/.git" ]; then
        # No baseline. Whether that is a first run or a lost one is a real distinction.
        if grep -Eq "^[[:space:]]*$slug[[:space:]]+[0-9a-f]{7,40}" "$RECORD" 2>/dev/null; then
            status="baseline-unreachable"
        else
            status="first-run"
        fi
        jq -n --arg p "$slug" --arg s "$status" --arg n "$next_sha" \
            '{project: $p, status: $s, last: null, next: $n,
              counts: {added: 0, modified: 0, deleted: 0}, manifests_changed: [],
              changed: [], stale_sources: []}' > "$out"
        printf '%s\t%s\t0\n' "$slug" "$status" >> "$SUMMARY"
        continue
    fi

    last_sha=$(git -C "$last_dir" rev-parse HEAD)

    git -C "$last_dir" ls-tree -r HEAD | awk -F'\t' '{split($1, f, " "); print f[3] "\t" $2}' \
        | sort -t"$(printf '\t')" -k2,2 > "$TMP/last.list"
    git -C "$next_dir" ls-tree -r HEAD | awk -F'\t' '{split($1, f, " "); print f[3] "\t" $2}' \
        | sort -t"$(printf '\t')" -k2,2 > "$TMP/next.list"

    awk -F'\t' '
        FNR == NR { old[$2] = $1; next }
        { new[$2] = $1 }
        END {
            for (p in new) {
                if (!(p in old))            printf "A\t%s\n", p
                else if (old[p] != new[p])  printf "M\t%s\n", p
            }
            for (p in old) if (!(p in new)) printf "D\t%s\n", p
        }
    ' "$TMP/last.list" "$TMP/next.list" | sort -t"$(printf '\t')" -k2,2 > "$TMP/changed"

    : > "$TMP/manifests"
    while IFS="$(printf '\t')" read -r st path; do
        [ -n "$path" ] || continue
        is_manifest "$path" && echo "$path" >> "$TMP/manifests"
    done < "$TMP/changed"

    # Citations pointing into files that moved.
    : > "$TMP/stale"
    if [ -d "$WIKI/projects/$slug" ]; then
        cut -f2 "$TMP/changed" | sort -u > "$TMP/changed.paths"
        for doc in "$WIKI/projects/$slug"/*.md; do
            [ -f "$doc" ] || continue
            rel="projects/$slug/$(basename "$doc")"
            doc_sources "$doc" | while read -r src; do
                [ -n "$src" ] || continue
                file=${src%%:*}
                grep -qxF "$file" "$TMP/changed.paths" \
                    && printf '%s\t%s\n' "$rel" "$src" >> "$TMP/stale"
            done
        done
    fi

    added=$(awk -F'\t' '$1 == "A"' "$TMP/changed" | wc -l | tr -d ' ')
    modified=$(awk -F'\t' '$1 == "M"' "$TMP/changed" | wc -l | tr -d ' ')
    deleted=$(awk -F'\t' '$1 == "D"' "$TMP/changed" | wc -l | tr -d ' ')
    total=$((added + modified + deleted))
    [ "$total" -eq 0 ] && status="unchanged" || status="changed"

    {
        printf '{"project":%s,"status":%s,"last":%s,"next":%s,' \
            "$(printf '%s' "$slug"   | jq -Rs .)" \
            "$(printf '%s' "$status" | jq -Rs .)" \
            "$(printf '%s' "$last_sha" | jq -Rs .)" \
            "$(printf '%s' "$next_sha" | jq -Rs .)"
        printf '"counts":{"added":%s,"modified":%s,"deleted":%s},' "$added" "$modified" "$deleted"
        printf '"manifests_changed":%s,' \
            "$(jq -R -s 'split("\n") | map(select(length > 0))' < "$TMP/manifests")"
        printf '"changed":%s,' \
            "$(jq -R -s 'split("\n") | map(select(length > 0) | split("\t") | {status: .[0], path: .[1]})' < "$TMP/changed")"
        printf '"stale_sources":%s}' \
            "$(jq -R -s 'split("\n") | map(select(length > 0) | split("\t") | {doc: .[0], source: .[1]})' < "$TMP/stale")"
    } | jq . > "$out" || { echo "diff-snapshots.sh: failed to write $out" >&2; exit 1; }

    printf '%s\t%s\t%s\n' "$slug" "$status" "$total" >> "$SUMMARY"
done

jq -R -s 'split("\n") | map(select(length > 0) | split("\t")
          | {project: .[0], status: .[1], changed: (.[2] | tonumber)})
          | {projects: ., totals: (reduce .[] as $p ({}; .[$p.status] = ((.[$p.status] // 0) + 1)))}' \
    < "$SUMMARY" > "$DIFFDIR/summary.json"

if [ "$JSON" -eq 1 ]; then
    cat "$DIFFDIR/summary.json"
else
    awk -F'\t' '{printf "%-28s %-22s %s changed\n", $1, $2, $3}' "$SUMMARY"
    echo ""
    echo "diff-snapshots.sh: reports in $DIFFDIR/, summary in $DIFFDIR/summary.json"
fi
