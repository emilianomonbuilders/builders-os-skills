#!/bin/sh
# validate.sh - check a wikify wiki against its own map.json.
#
# Usage:
#   validate.sh [--wiki DIR] [--json]      # --wiki defaults to ./wiki
#
# map.json claims what the wiki contains. This checks that claim against the filesystem in both
# directions: nothing in the map is missing from disk, nothing on disk is missing from the map,
# every id agrees with the path it sits at, and every link resolves to something that exists.
#
# It also checks two things about the documents themselves: that every required section is present,
# and that the product-altitude documents are written in the user's vocabulary, not the code's.
#
# Exit codes: 0 clean, 1 internal error, 2 usage, 3 findings.
#
# Requires: jq 1.6+, POSIX awk, POSIX sh.

set -u

WIKI="wiki"
JSON=0

usage() {
    sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
    case "$1" in
        --wiki) [ $# -ge 2 ] || { echo "validate.sh: --wiki needs a directory" >&2; exit 2; }
                WIKI="$2"; shift 2 ;;
        --json) JSON=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "validate.sh: unexpected argument: $1" >&2; usage >&2; exit 2 ;;
    esac
done

command -v jq >/dev/null 2>&1 || { echo "validate.sh: jq is required" >&2; exit 1; }
[ -d "$WIKI" ] || {
    echo "validate.sh: no such directory: $WIKI (pass --wiki DIR if the wiki lives elsewhere)" >&2
    exit 2
}

ROOT=$(dirname "$WIKI")

TMP=$(mktemp -d) || { echo "validate.sh: cannot create a temp directory" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT HUP INT TERM

F="$TMP/findings"
: > "$F"

add() { printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$F"; }

report() {
    n=$(awk 'END {print NR+0}' "$F")
    if [ "$JSON" -eq 1 ]; then
        sort -t"$(printf '\t')" -k1,1 -k2,2 "$F" \
        | jq -Rs 'split("\n") | map(select(length > 0) | split("\t")
                  | {check: .[0], subject: .[1], message: .[2]})'
    elif [ "$n" -eq 0 ]; then
        echo "validate.sh: clean - map.json and the wiki on disk agree."
    else
        sort -t"$(printf '\t')" -k1,1 -k2,2 "$F" \
        | awk -F'\t' '{printf "%-4s  %-48s  %s\n", $1, $2, $3}'
        echo ""
        echo "validate.sh: $n finding(s)."
    fi
    [ "$n" -eq 0 ] || exit 3
    exit 0
}

ID_GRAMMAR='^(wiki|prd|prj)\.[a-z0-9][a-z0-9-]*(\.[a-z0-9-]+)?$'

# ---------------------------------------------------------------- V01  map.json is readable
MAP="$WIKI/map.json"
if [ ! -f "$MAP" ]; then
    add V01 "map.json" "does not exist; the wiki has no meta model"
    report
fi
if ! jq -e . "$MAP" >/dev/null 2>&1; then
    add V01 "map.json" "is not valid JSON; nothing else can be checked"
    report
fi
for key in schema products projects files coverage; do
    jq -e --arg k "$key" 'has($k)' "$MAP" >/dev/null 2>&1 \
        || add V01 "map.json" "missing top-level key: $key"
done
jq -e '.files | type == "object"' "$MAP" >/dev/null 2>&1 \
    || { add V01 "map.json" ".files must be an object keyed by path"; report; }

# Known ids: every document id, plus every product and project entity id.
{
    jq -r '.files | to_entries[] | .value.id // empty' "$MAP"
    jq -r '.products // {} | to_entries[] | .value.id // empty' "$MAP"
    jq -r '.projects // {} | to_entries[] | .value.id // empty' "$MAP"
} | sort -u > "$TMP/known-ids"

jq -r '.projects // {} | to_entries[] | .value.id // empty' "$MAP" | sort -u > "$TMP/project-ids"
jq -r '.files | to_entries[] | "\(.key)\t\(.value.id // "")"' "$MAP" > "$TMP/map-files"

# ------------------------------------------------- V02  every path in the map exists on disk
while IFS="$(printf '\t')" read -r path id; do
    [ -n "$path" ] || continue
    [ -f "$WIKI/$path" ] || add V02 "$path" "listed in map.json .files but not on disk"
done < "$TMP/map-files"

# ---------------------------------------------- V03  every document on disk is in the map
#
# Scanned deliberately narrowly: the four root documents, and every .md under products/ and
# projects/. A README the wiki repository keeps for its own reasons is not this skill's business,
# but a stray document inside a product or project directory is - it is either undeclared output
# or a leftover from a previous shape, and both should be visible.
{
    for r in README.md portfolio.md architecture.md open-questions.md; do
        [ -f "$WIKI/$r" ] && echo "$r"
    done
    for d in products projects; do
        [ -d "$WIKI/$d" ] || continue
        find "$WIKI/$d" -type f -name '*.md' 2>/dev/null \
            | sed "s|^$WIKI/||"
    done
} | sort -u > "$TMP/disk-files"

cut -f1 "$TMP/map-files" | sort -u > "$TMP/map-paths"
comm -23 "$TMP/disk-files" "$TMP/map-paths" | while read -r path; do
    [ -n "$path" ] || continue
    add V03 "$path" "on disk but absent from map.json .files"
done

# ---------------------------------------- V04 grammar  V05 path agreement  V06 uniqueness
expected_id_for() {
    case "$1" in
        README.md)         echo "wiki.readme" ;;
        portfolio.md)      echo "wiki.portfolio" ;;
        architecture.md)   echo "wiki.architecture" ;;
        open-questions.md) echo "wiki.open-questions" ;;
        products/*/*.md)   echo "prd.$(echo "$1" | cut -d/ -f2).$(basename "$1" .md)" ;;
        projects/*/*.md)   echo "prj.$(echo "$1" | cut -d/ -f2).$(basename "$1" .md)" ;;
        *)                 echo "" ;;
    esac
}

while IFS="$(printf '\t')" read -r path id; do
    [ -n "$path" ] || continue
    if [ -z "$id" ]; then
        add V04 "$path" "no id in map.json"
        continue
    fi
    echo "$id" | grep -Eq "$ID_GRAMMAR" \
        || add V04 "$path" "id \"$id\" does not match $ID_GRAMMAR"
    want=$(expected_id_for "$path")
    if [ -n "$want" ] && [ "$want" != "$id" ]; then
        add V05 "$path" "id is \"$id\" but this path requires \"$want\""
    fi
    if [ -z "$want" ]; then
        if [ "$path" = "map.json" ]; then
            add V05 "map.json" "must not list itself in .files; it is the index, not an entry in it"
        else
            add V05 "$path" "path is not one this wiki defines a document for"
        fi
    fi
done < "$TMP/map-files"

for entity in products projects; do
    jq -r --arg e "$entity" '.[$e] // {} | to_entries[] | "\(.key)\t\(.value.id // "")"' "$MAP" \
    | while IFS="$(printf '\t')" read -r slug id; do
        [ -n "$slug" ] || continue
        prefix=prd; [ "$entity" = projects ] && prefix=prj
        want="$prefix.$slug"
        [ "$id" = "$want" ] || add V04 "$entity/$slug" "id is \"$id\"; the slug requires \"$want\""
    done
done

cut -f2 "$TMP/map-files" | sort | uniq -d | while read -r dup; do
    [ -n "$dup" ] || continue
    add V06 "$dup" "id used by more than one file"
done

# --------------------- V07 frontmatter  V09 links resolve  V10 sources at the right altitude
frontmatter() {
    awk '
        NR == 1 && $0 != "---" { exit }
        NR == 1 { next }
        $0 == "---" { exit }
        /^[ \t]/ { print "nested\tyes"; next }
        /^(id|summary|sources):[ \t]*/ {
            key = $0; sub(/:.*$/, "", key)
            val = $0; sub(/^[a-z]+:[ \t]*/, "", val)
            printf "%s\t%s\n", key, val
        }
    ' "$1"
}

# "[\"a\", \"b\"]" -> one entry per line
unpack_list() {
    printf '%s\n' "$1" \
        | sed -e 's/^[[:space:]]*\[//' -e 's/\][[:space:]]*$//' \
        | tr ',' '\n' \
        | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' \
              -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'\$//" \
        | grep -v '^$'
}

while IFS="$(printf '\t')" read -r path id; do
    [ -n "$path" ] || continue
    [ -f "$WIKI/$path" ] || continue

    frontmatter "$WIKI/$path" > "$TMP/fm"
    if [ ! -s "$TMP/fm" ]; then
        add V07 "$path" "no frontmatter, or it does not open on line 1 with ---"
        continue
    fi
    grep -q '^nested' "$TMP/fm" \
        && add V07 "$path" "frontmatter has an indented line; flat scalars and inline arrays only"

    fm_id=$(awk -F'\t' '$1=="id" {print $2; exit}' "$TMP/fm")
    fm_sum=$(awk -F'\t' '$1=="summary" {print $2; exit}' "$TMP/fm")
    fm_src=$(awk -F'\t' '$1=="sources" {print $2; exit}' "$TMP/fm")

    if [ -z "$fm_id" ]; then
        add V07 "$path" "frontmatter has no id"
    elif [ "$fm_id" != "$id" ]; then
        add V07 "$path" "frontmatter id \"$fm_id\" disagrees with map.json \"$id\""
    fi

    if [ -z "$fm_sum" ]; then
        add V07 "$path" "frontmatter has no summary"
    else
        len=$(printf '%s' "$fm_sum" | wc -c | tr -d ' ')
        [ "$len" -le 160 ] || add V07 "$path" "summary is $len characters; 160 is the maximum"
        map_sum=$(jq -r --arg p "$path" '.files[$p].summary // ""' "$MAP")
        [ -n "$map_sum" ] || add V07 "$path" "map.json .files entry has no summary"
    fi

    if [ -z "$fm_src" ]; then
        add V07 "$path" "frontmatter has no sources"
        continue
    fi

    unpack_list "$fm_src" > "$TMP/src"
    if [ ! -s "$TMP/src" ]; then
        add V07 "$path" "sources is empty; every document is derived from something"
        continue
    fi

    case "$id" in
        prj.*)
            while read -r s; do
                echo "$s" | grep -Eq '^(wiki|prd|prj)\.' \
                    && add V10 "$path" "project sources must be file paths, not ids: $s"
            done < "$TMP/src"
            ;;
        prd.*|wiki.*)
            while read -r s; do
                if echo "$s" | grep -Eq '^(wiki|prd|prj)\.'; then
                    grep -qxF "$s" "$TMP/known-ids" \
                        || add V09 "$path" "sources names an id nothing declares: $s"
                else
                    add V10 "$path" "product and root sources must be document ids, not paths: $s"
                fi
            done < "$TMP/src"
            ;;
    esac
done < "$TMP/map-files"

jq -r '.files | to_entries[] | .key as $p | (.value.links // [])[] | "\($p)\t\(.)"' "$MAP" \
| while IFS="$(printf '\t')" read -r path link; do
    [ -n "$link" ] || continue
    grep -qxF "$link" "$TMP/known-ids" \
        || add V09 "$path" "links names an id nothing declares: $link"
done

# ------------------------------------------------------------- V08  the required doc set
for r in README.md portfolio.md architecture.md open-questions.md; do
    [ -f "$WIKI/$r" ] || add V08 "$r" "required root document is missing"
done

jq -r '.products // {} | keys[]' "$MAP" | while read -r slug; do
    [ -n "$slug" ] || continue
    for doc in overview.md capability-map.md gaps.md; do
        [ -f "$WIKI/products/$slug/$doc" ] \
            || add V08 "products/$slug/$doc" "required product document is missing"
    done
done

jq -r '.projects // {} | keys[]' "$MAP" | while read -r slug; do
    [ -n "$slug" ] || continue
    for doc in overview.md architecture.md interfaces.md product.md; do
        [ -f "$WIKI/projects/$slug/$doc" ] \
            || add V08 "projects/$slug/$doc" "required project document is missing"
    done
done

# ------------------------------- V16  the product altitude is written in the user's vocabulary
#
# At project altitude the vocabulary is the code's: a route, a handler, a line range are what make a
# citation checkable. At product altitude it is the user's - what a person can do, why, and whether
# it works today. A product document written in verbs and paths is a component inventory with the
# product taken out, and every sentence in it can be true, which is what makes it survive review.
#
# Scope is deliberately narrow. architecture.md is meant to be technical, and README.md quotes
# project summaries verbatim; including either would make this check noise instead of a signal.
# The list is a floor, not the standard - a document can pass this and still be an inventory.
code_vocab_hits() {   # $1 = file; prints the distinct offending terms, comma separated
    awk '
        function note(t) { if (!(t in seen)) { seen[t] = 1; order[++n] = t } }
        {
            low = tolower($0)

            # Whole words only: collapse everything that is not a letter, then match with spaces
            # around it. POSIX awk has no \b, and a substring match would flag "reroute" or
            # "shorthanded".
            w = " " low " "
            gsub(/[^a-z]/, " ", w)
            if (w ~ / endpoint /)   note("endpoint")
            if (w ~ / endpoints /)  note("endpoints")
            if (w ~ / route /)      note("route")
            if (w ~ / routes /)     note("routes")
            if (w ~ / handler /)    note("handler")
            if (w ~ / handlers /)   note("handlers")
            if (w ~ / middleware /) note("middleware")
            if (w ~ / crud /)       note("CRUD")

            # Constructions. Counts need no rule of their own: "51 HTTP routes" is caught by
            # "routes", which is the failure with a number in front of it.
            if (low ~ /(get|post|put|patch|delete) +\//)                                  note("an HTTP verb with a path")
            if (low ~ /\/v[0-9]/)                                                         note("a versioned path fragment")
            if (low ~ /\.(ts|tsx|js|jsx|go|py|rb|java|sql|ya?ml|svelte|vue)([^a-z0-9]|$)/) note("a source file path")
        }
        END { s = ""; for (i = 1; i <= n; i++) s = s (i > 1 ? ", " : "") order[i]; print s }
    ' "$1"
}

{
    [ -f "$WIKI/portfolio.md" ] && echo "portfolio.md"
    if [ -d "$WIKI/products" ]; then
        find "$WIKI/products" -type f -name '*.md' 2>/dev/null | sed "s|^$WIKI/||"
    fi
} | sort -u > "$TMP/product-docs"

while read -r path; do
    [ -n "$path" ] || continue
    hits=$(code_vocab_hits "$WIKI/$path")
    [ -z "$hits" ] || add V16 "$path" "code vocabulary at product altitude: $hits"
done < "$TMP/product-docs"

# ------------------------------------------------------- V17  every required section is present
#
# The doc set is fixed so that "nothing to report" and "nobody got to it" cannot look the same, and
# V08 enforces that for files. This does the same for the sections inside them, which is where the
# same failure recurs: the first thing an agent drops under context pressure is a section nothing
# checks. A section with nothing in it states the absence and what was searched; it is not deleted.
required_headings_for() {
    case "$1" in
        README.md)
            printf '%s\n' "How to read this wiki" "Products" "Projects" "Coverage and limits" ;;
        portfolio.md)
            printf '%s\n' "What this organization offers" "Who each product serves" \
                          "Where products overlap" "Where this is heading" \
                          "What this cannot tell you" ;;
        architecture.md)
            printf '%s\n' "Landscape" "Edges" "Unresolved calls" "What this cannot show" ;;
        open-questions.md)
            printf '%s\n' "Open questions" "Answered" ;;
        products/*/overview.md)
            printf '%s\n' "What this product is" "Who it is for" "How it is used" \
                          "The language of the domain" "Where it is today" \
                          "Projects that deliver it" "What it is not" ;;
        products/*/capability-map.md)
            printf '%s\n' "Capabilities" "Reading this table" ;;
        products/*/gaps.md)
            printf '%s\n' "Promises the product does not keep" \
                          "Broken or unresolved integrations" "Conflicting limits" \
                          "Surface nobody calls" "What none of this proves" ;;
        projects/*/overview.md)
            printf '%s\n' "What this is" "Stack" "Entrypoints" "Ownership" \
                          "Where it contradicts itself" ;;
        projects/*/architecture.md)
            printf '%s\n' "Modules" "Runtime units" "Data" "How a request moves through" \
                          "What this cannot show" ;;
        projects/*/interfaces.md)
            printf '%s\n' "Provided" "Consumed" "Every field that crosses" "Shared types" \
                          "Surfaces and what they show" "Dynamic or unresolved" \
                          "What is offered and what is used" \
                          "What this means for the graph" ;;
        projects/*/product.md)
            printf '%s\n' "What this is for" "Domain language" "Capabilities" "Journeys" \
                          "Constraints" "Direction the code implies" ;;
    esac
}

while IFS="$(printf '\t')" read -r path id; do
    [ -n "$path" ] || continue
    [ -f "$WIKI/$path" ] || continue
    required_headings_for "$path" > "$TMP/want-headings"
    [ -s "$TMP/want-headings" ] || continue
    while read -r h; do
        [ -n "$h" ] || continue
        grep -qxF "## $h" "$WIKI/$path" \
            || add V17 "$path" "required section is missing: ## $h"
    done < "$TMP/want-headings"
done < "$TMP/map-files"

# ------------------------------------------------ V11  products and projects agree with each other
jq -r '.products // {} | to_entries[] | .key as $p | (.value.projects // [])[] | "\($p)\t\(.)"' "$MAP" \
| while IFS="$(printf '\t')" read -r product project; do
    [ -n "$project" ] || continue
    jq -e --arg s "$project" '.projects | has($s)' "$MAP" >/dev/null 2>&1 \
        || add V11 "products/$product" "claims project \"$project\", which map.json .projects does not have"
done

jq -r '.projects // {} | to_entries[] | "\(.key)\t\(.value.product // "")"' "$MAP" \
| while IFS="$(printf '\t')" read -r project product; do
    [ -n "$project" ] || continue
    if [ -n "$product" ]; then
        jq -e --arg p "$product" '.products | has($p)' "$MAP" >/dev/null 2>&1 \
            || add V11 "projects/$project" "names product \"$product\", which map.json .products does not have"
        jq -e --arg p "$product" --arg s "$project" \
            '(.products[$p].projects // []) | index($s) != null' "$MAP" >/dev/null 2>&1 \
            || add V11 "projects/$project" "names product \"$product\", but that product does not list it"
    else
        jq -e --arg s "$project" '(.unassigned // []) | index($s) != null' "$MAP" >/dev/null 2>&1 \
            || add V11 "projects/$project" "has no product and is not in .unassigned; excluded and overlooked must not look the same"
    fi
done

jq -r '(.unassigned // [])[]' "$MAP" | while read -r project; do
    [ -n "$project" ] || continue
    jq -e --arg s "$project" '.projects | has($s)' "$MAP" >/dev/null 2>&1 \
        || add V11 "unassigned" "lists \"$project\", which map.json .projects does not have"
done

# ------------------------------------------------------- V12  relationship endpoints exist
jq -r '(.relationships // [])[] | "\(.from // "")\t\(.to // "")\t\(.confidence // "")"' "$MAP" \
| while IFS="$(printf '\t')" read -r from to conf; do
    [ -n "$from$to" ] || continue
    for end in "$from" "$to"; do
        [ -n "$end" ] || { add V12 "relationships" "an entry is missing an endpoint"; continue; }
        grep -qxF "$end" "$TMP/project-ids" \
            || add V12 "relationships" "endpoint \"$end\" is not a project in map.json"
    done
    case "$conf" in
        high|low) ;;
        *) add V12 "relationships" "$from -> $to has confidence \"$conf\"; expected high or low" ;;
    esac
done

# ------------------------------------------- V14 the hash record exists  V15 and agrees with the map
#
# The clones are gitignored, so this file is the only committed route back to the commits the
# wiki cites. Two records of one fact are worth keeping only if something compares them.
RECORD="$ROOT/scripts/last-clones-hashes.sh"

if [ ! -f "$RECORD" ]; then
    add V14 "scripts/last-clones-hashes.sh" \
        "does not exist; the commits this wiki cites cannot be obtained by anyone"
else
    grep -Eo '^[[:space:]]*[a-z0-9][a-z0-9._-]*[[:space:]]+[0-9a-f]{7,40}[[:space:]]*$' "$RECORD" \
        | awk '{printf "%s\t%s\n", $1, $2}' | sort > "$TMP/record"

    if [ ! -s "$TMP/record" ]; then
        add V14 "scripts/last-clones-hashes.sh" "holds no \"<project> <sha>\" lines"
    else
        while IFS="$(printf '\t')" read -r slug sha; do
            [ -n "$slug" ] || continue
            if ! jq -e --arg s "$slug" '.projects | has($s)' "$MAP" >/dev/null 2>&1; then
                add V15 "$slug" "in the hash record but not in map.json .projects"
                continue
            fi
            map_sha=$(jq -r --arg s "$slug" '.projects[$s].repo.sha // ""' "$MAP")
            if [ -z "$map_sha" ]; then
                add V15 "$slug" "map.json has no repo.sha to corroborate the hash record"
            elif [ "$map_sha" != "$sha" ]; then
                add V15 "$slug" "hash record says $sha, map.json repo.sha says $map_sha"
            fi
        done < "$TMP/record"

        jq -r '.projects // {} | keys[]' "$MAP" | while read -r slug; do
            [ -n "$slug" ] || continue
            cut -f1 "$TMP/record" | grep -qxF "$slug" \
                || add V15 "$slug" "in map.json .projects but absent from the hash record"
        done
    fi
fi

# ------------------------------------------------------------------- V13  coverage adds up
n_projects=$(jq -r '.projects // {} | length' "$MAP")
in_scope=$(jq -r '.coverage.repos_in_scope // -1' "$MAP")
documented=$(jq -r '.coverage.repos_documented // -1' "$MAP")
skipped=$(jq -r '.coverage.repos_skipped // -1' "$MAP")

if [ "$in_scope" -lt 0 ] || [ "$documented" -lt 0 ] || [ "$skipped" -lt 0 ]; then
    add V13 "coverage" "needs repos_in_scope, repos_documented and repos_skipped"
else
    [ "$documented" -eq "$n_projects" ] \
        || add V13 "coverage" "repos_documented is $documented but map.json has $n_projects projects"
    [ $((documented + skipped)) -eq "$in_scope" ] \
        || add V13 "coverage" "repos_documented + repos_skipped is $((documented + skipped)), not repos_in_scope $in_scope"
fi

# ------------------------------------------------- V18  every project declares what kind it is
#
# kind routes which half of interfaces.md a project is mainly there to fill, and it is the only
# thing that tells a legitimate stated absence from a dropped section: a backend with no page
# inventory is correct, a frontend with none is a section nobody wrote. Absent, both read the same.
jq -r '.projects // {} | to_entries[] | "\(.key)\t\(.value.kind // "")"' "$MAP" \
| while IFS="$(printf '\t')" read -r slug kind; do
    [ -n "$slug" ] || continue
    case "$kind" in
        backend|frontend|fullstack|library|infra) ;;
        "") add V18 "projects/$slug" "has no kind; backend, frontend, fullstack, library or infra" ;;
        *)  add V18 "projects/$slug" "kind is \"$kind\"; not one of backend, frontend, fullstack, library, infra" ;;
    esac
done

# --------------------------------------------- V19  nothing is still waiting on the wave-4b join
#
# Wave 4a writes "pending join" into the fields only the cross-repository join can settle, and wave
# 4b is what replaces them. A document that still says it at step 7 was never amended, and it reads
# as an honest unknown rather than as a wave that did not run - which is why the review prompt has
# been carrying this as a manual item.
while IFS="$(printf '\t')" read -r path id; do
    [ -n "$path" ] || continue
    [ -f "$WIKI/$path" ] || continue
    case "$path" in
        projects/*/interfaces.md) ;;
        *) continue ;;
    esac
    if grep -qF 'pending join' "$WIKI/$path"; then
        add V19 "$path" "still reads \"pending join\"; wave 4b never amended it from the join"
    fi
done < "$TMP/map-files"

report
