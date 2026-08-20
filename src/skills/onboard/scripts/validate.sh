#!/bin/sh
# validate.sh - check an onboard run against its own manifest.json.
#
# Usage:
#   validate.sh [--dir DIR] [--json] [--live]     # --dir defaults to ./onboarding
#
# manifest.json claims what was decided and what was written. This checks that claim against the
# filesystem in both directions, checks the manifest's internal arithmetic, and with --live checks
# it against the server it names. Read-only: it never writes, never fixes, and issues only GETs.
#
# Exit codes: 0 clean, 1 internal error, 2 usage, 3 findings.
#
# Requires: jq 1.6+, POSIX awk, POSIX sh. --live also needs curl and BUILDERSOS_TOKEN.

set -u

DIR="onboarding"
JSON=0
LIVE=0

usage() {
    sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
    case "$1" in
        --dir)  [ $# -ge 2 ] || { echo "validate.sh: --dir needs a directory" >&2; exit 2; }
                DIR="$2"; shift 2 ;;
        --json) JSON=1; shift ;;
        --live) LIVE=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "validate.sh: unexpected argument: $1" >&2; usage >&2; exit 2 ;;
    esac
done

command -v jq >/dev/null 2>&1 || { echo "validate.sh: jq is required" >&2; exit 1; }
[ -d "$DIR" ] || {
    echo "validate.sh: no such directory: $DIR (pass --dir DIR if the run lives elsewhere)" >&2
    exit 2
}

# A check that could not run must never read as a check that passed, so a --live without the means
# to do it is an internal error and not a clean exit.
if [ "$LIVE" -eq 1 ]; then
    command -v curl >/dev/null 2>&1 || { echo "validate.sh: --live requires curl" >&2; exit 1; }
    [ -n "${BUILDERSOS_TOKEN:-}" ] || {
        echo "validate.sh: --live requires BUILDERSOS_TOKEN" >&2; exit 1; }
fi

TMP=$(mktemp -d) || { echo "validate.sh: cannot create a temp directory" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT HUP INT TERM

F="$TMP/findings"
: > "$F"

add() { printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$F"; }

# Reads "subject<TAB>message" on stdin and files each line under the given check id. Lets the
# set arithmetic live in jq, which can express it, instead of in shell, which cannot.
emit() {
    while IFS="$(printf '\t')" read -r subject message; do
        [ -n "$subject$message" ] || continue
        add "$1" "$subject" "$message"
    done
}

# jq_check CHECK PROGRAM [jq args...] - run PROGRAM (default over manifest.json) and file each
# emitted "subject<TAB>message" line under CHECK.
#
# A jq failure is reported as a finding rather than discarded. Swallowing it would let a check that
# never ran report the same clean exit as a check that passed, which is the exact class of failure
# every entry in this script exists to catch.
jq_check() {
    _check="$1"; _program="$2"; shift 2
    [ $# -gt 0 ] || set -- "$MAN"
    if jq -r "$_program" "$@" > "$TMP/jqout" 2> "$TMP/jqerr"; then
        emit "$_check" < "$TMP/jqout"
    else
        add "$_check" "(validator)" \
            "jq could not evaluate this check: $(tr '\n' ' ' < "$TMP/jqerr" | cut -c1-160)"
    fi
}

is_uint() {
    case "${1:-}" in
        ''|*[!0-9]*) return 1 ;;
        *) return 0 ;;
    esac
}

report() {
    n=$(awk 'END {print NR+0}' "$F")
    if [ "$JSON" -eq 1 ]; then
        sort -t"$(printf '\t')" -k1,1 -k2,2 "$F" \
        | jq -Rs 'split("\n") | map(select(length > 0) | split("\t")
                  | {check: .[0], subject: .[1], message: .[2]})'
    elif [ "$n" -eq 0 ]; then
        echo "validate.sh: clean - manifest.json and the run on disk agree."
    else
        sort -t"$(printf '\t')" -k1,1 -k2,2 "$F" \
        | awk -F'\t' '{printf "%-4s  %-44s  %s\n", $1, $2, $3}'
        echo ""
        echo "validate.sh: $n finding(s)."
    fi
    [ "$n" -eq 0 ] || exit 3
    exit 0
}

FILE_ID_GRAMMAR='^onb\.[a-z0-9][a-z0-9-]*$'
RES_ID_GRAMMAR='^(cst|new)\.[a-z0-9-]+\.(agent|skill|workflow|rule)\..+$'

# --------------------------------------------------------------- V01  manifest.json is readable
MAN="$DIR/manifest.json"
if [ ! -f "$MAN" ]; then
    add V01 "manifest.json" "does not exist; the run has no meta model"
    report
fi
if ! jq -e . "$MAN" >/dev/null 2>&1; then
    add V01 "manifest.json" "is not valid JSON; nothing else can be checked"
    report
fi
for key in schema org packages namespace resources review files coverage; do
    jq -e --arg k "$key" 'has($k)' "$MAN" >/dev/null 2>&1 \
        || add V01 "manifest.json" "missing top-level key: $key"
done
jq -e '.files | type == "object"' "$MAN" >/dev/null 2>&1 \
    || { add V01 "manifest.json" ".files must be an object keyed by path"; report; }
jq -e '.resources | type == "object"' "$MAN" >/dev/null 2>&1 \
    || { add V01 "manifest.json" ".resources must be an object with customized and created"; report; }

jq -r '.files | to_entries[] | "\(.key)\t\(.value.id // "")"' "$MAN" > "$TMP/map-files"
jq -r '.files | to_entries[] | .value.id // empty' "$MAN" | sort -u > "$TMP/file-ids"
jq -r '(.clones // [])[] | .slug // empty' "$MAN" | sort -u > "$TMP/clone-slugs"
jq -r '(.packages.allowed // [])[]' "$MAN" | sort -u > "$TMP/allowed"

# Every resource entry, flattened: id, kind, package, namespace, verdict, the four ids, active.
jq -r '
    ((.resources.customized // []) | map(. + {_group: "customized"}))
  + ((.resources.created    // []) | map(. + {_group: "created", verdict: "created"}))
  | .[]
  | [ (.id // ""), (.kind // ""), (.package // ""), (.namespace // ""), (.verdict // ""),
      (.item_id // "null"), (.version_id // "null"), (.revision // "null"),
      (.forked_from_version_id // "null"), ((.active // false) | tostring), ._group ]
  | @tsv' "$MAN" > "$TMP/resources" 2> "$TMP/reserr" || {
        add V01 "manifest.json" \
            ".resources could not be read: $(tr '\n' ' ' < "$TMP/reserr" | cut -c1-160)"
        report
    }

cut -f1 "$TMP/resources" | grep -v '^$' | sort -u > "$TMP/resource-ids"

# ---------------------------------------------------- V02  every path in the manifest is on disk
while IFS="$(printf '\t')" read -r path id; do
    [ -n "$path" ] || continue
    [ -f "$DIR/$path" ] || add V02 "$path" "listed in manifest.json .files but not on disk"
done < "$TMP/map-files"

# --------------------------------------------------- V03  every document on disk is in the manifest
#
# Scanned narrowly: every .md directly under the onboarding directory. A stray document there is
# either undeclared output or a leftover from a previous shape, and both are invisible to a reader
# who starts at README.md.
find "$DIR" -maxdepth 1 -type f -name '*.md' 2>/dev/null \
    | sed "s|^$DIR/||" | sort -u > "$TMP/disk-files"
cut -f1 "$TMP/map-files" | sort -u > "$TMP/map-paths"

comm -23 "$TMP/disk-files" "$TMP/map-paths" | while read -r path; do
    [ -n "$path" ] || continue
    add V03 "$path" "on disk but absent from manifest.json .files"
done

# --------------------------------------- V04 grammar  V05 path agreement  V06 uniqueness
expected_id_for() {
    case "$1" in
        README.md)         echo "onb.readme" ;;
        decisions.md)      echo "onb.decisions" ;;
        resources.md)      echo "onb.resources" ;;
        open-questions.md) echo "onb.open-questions" ;;
        review.md)         echo "onb.review" ;;
        *)                 echo "" ;;
    esac
}

while IFS="$(printf '\t')" read -r path id; do
    [ -n "$path" ] || continue
    if [ -z "$id" ]; then
        add V04 "$path" "no id in manifest.json"
        continue
    fi
    echo "$id" | grep -Eq "$FILE_ID_GRAMMAR" \
        || add V04 "$path" "id \"$id\" does not match $FILE_ID_GRAMMAR"
    want=$(expected_id_for "$path")
    if [ -n "$want" ] && [ "$want" != "$id" ]; then
        add V05 "$path" "id is \"$id\" but this path requires \"$want\""
    fi
    if [ -z "$want" ]; then
        if [ "$path" = "manifest.json" ]; then
            add V05 "manifest.json" \
                "must not list itself in .files; it is the index, not an entry in it"
        else
            add V05 "$path" "path is not one this skill defines a document for"
        fi
    fi
done < "$TMP/map-files"

cut -f2 "$TMP/map-files" | grep -v '^$' | sort | uniq -d | while read -r dup; do
    [ -n "$dup" ] || continue
    add V06 "$dup" "id used by more than one file"
done

cut -f1 "$TMP/resources" | grep -v '^$' | sort | uniq -d | while read -r dup; do
    [ -n "$dup" ] || continue
    add V06 "$dup" "id used by more than one resource entry"
done

# ------------------------------------------------------------- V08  the required doc set
for r in README.md decisions.md resources.md open-questions.md review.md; do
    [ -f "$DIR/$r" ] || add V08 "$r" "required document is missing"
done

# ------------------------------------------- V07 frontmatter  V14 sources resolve (documents)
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
    [ -f "$DIR/$path" ] || continue
    case "$path" in *.md) ;; *) continue ;; esac

    frontmatter "$DIR/$path" > "$TMP/fm"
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
        add V07 "$path" "frontmatter id \"$fm_id\" disagrees with manifest.json \"$id\""
    fi

    if [ -z "$fm_sum" ]; then
        add V07 "$path" "frontmatter has no summary"
    else
        len=$(printf '%s' "$fm_sum" | wc -c | tr -d ' ')
        [ "$len" -le 160 ] || add V07 "$path" "summary is $len characters; 160 is the maximum"
        map_sum=$(jq -r --arg p "$path" '.files[$p].summary // ""' "$MAN")
        [ -n "$map_sum" ] || add V07 "$path" "manifest.json .files entry has no summary"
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

    while read -r s; do
        [ -n "$s" ] || continue
        case "$s" in
            onb.*)
                grep -qxF "$s" "$TMP/file-ids" \
                    || add V14 "$path" "sources names a document id nothing declares: $s" ;;
            cst.*|new.*)
                grep -qxF "$s" "$TMP/resource-ids" \
                    || add V14 "$path" "sources names a resource id nothing declares: $s" ;;
            */*)
                slug=${s%%/*}
                grep -qxF "$slug" "$TMP/clone-slugs" \
                    || add V14 "$path" "sources cites \"$slug\", which manifest.json .clones does not have" ;;
            *)
                add V14 "$path" "sources entry is not a document id, a resource id, or <clone-slug>/<path>: $s" ;;
        esac
    done < "$TMP/src"
done < "$TMP/map-files"

# ------------------------------------------ V09 packages partition  V10 allowed within universe
jq_check V09 '
    (.packages.universe // []) as $u
  | (.packages.allowed  // []) as $a
  | (.packages.declined // []) as $d
  | (.packages.mode     // "")  as $m
  | [
      (if ($u | length) == 0 then "packages\tuniverse is empty; nothing was offered, so nothing was decided" else empty end),
      (if ($m != "all" and $m != "restricted") then "packages\tmode is \"\($m)\"; expected all or restricted" else empty end),
      (if ($m == "restricted" and ($a | length) == 0)
         then "packages\tmode is restricted with an empty allowed list; on this server an empty list is allow-all, so this records a lockdown that is a full-access grant"
         else empty end),
      (if ($m == "all" and ($a | length) > 0)
         then "packages\tmode is all but allowed lists \($a | length) package(s); the two contradict each other"
         else empty end),
      (($a - ($a | unique)) | if length > 0 then "packages\tallowed repeats a package" else empty end),
      (($d - ($d | unique)) | if length > 0 then "packages\tdeclined repeats a package" else empty end),
      ((($a | map(select(. as $x | $d | index($x)))) | unique)[]
         | "packages\t\"\(.)\" is in both allowed and declined"),
      ((($u | map(select(. as $x | ($a + $d) | index($x) | not)))| unique)[]
         | "packages\t\"\(.)\" is in universe but neither allowed nor declined; declined and never-offered must not look the same")
    ][]'

jq_check V10 '
    (.packages.universe // []) as $u
  | ((.packages.allowed // []) | map(select(. as $x | $u | index($x) | not)) | unique)[]
  | "packages\t\"\(.)\" is allowed but absent from universe; the server never validates a package name, so a typo entitles the org to nothing"'

jq_check V09 '
    (.packages.universe // []) as $u
  | ((.packages.declined // []) | map(select(. as $x | $u | index($x) | not)) | unique)[]
  | "packages\t\"\(.)\" is declined but absent from universe"'

# --------------------------------------------------- V11  authored content is licensed to be served
while IFS="$(printf '\t')" read -r id kind package namespace verdict item ver rev anchor active group; do
    [ -n "$id" ] || continue
    # Only content that was actually written can be stranded by entitlement.
    [ "$item" != "null" ] || continue
    [ -n "$package" ] || continue
    grep -qxF "$package" "$TMP/allowed" \
        || add V11 "$id" "package \"$package\" is not in packages.allowed; the write succeeded and is never served"
done < "$TMP/resources"

# ------------------------------------------------------------ V12  the namespace and the chain
jq_check V12 '
    (.namespace.chain // []) as $c
  | (.namespace.target // "") as $t
  | (.org.namespace // "") as $own
  | [
      (if ($c | length) == 0 then "namespace\tchain is empty; the server refuses an empty chain" else empty end),
      (if (($c | length) != ($c | unique | length)) then "namespace\tchain repeats a namespace; the server refuses that" else empty end),
      (if ($own == "") then "namespace\torg.namespace is missing; nothing can confirm the head of the chain" else empty end),
      (if (($c | length) > 0 and $own != "" and $c[0] != $own)
         then "namespace\tchain head is \"\($c[0])\" but the own namespace of the org is \"\($own)\"; the server requires it at position 0"
         else empty end),
      (if ($t == "") then "namespace\ttarget is missing; forks and creations have no recorded destination" else empty end),
      (if ($t != "" and ($c | index($t)) == null)
         then "namespace\ttarget \"\($t)\" is not in the chain; content written there is invisible to the org"
         else empty end),
      (if ((.namespace.kind // "") | (. != "org" and . != "platform"))
         then "namespace\tkind is \"\(.namespace.kind // "")\"; expected org or platform"
         else empty end)
    ][]'

# ----------------------------------------------------- V13  each resource entry is self-consistent
TARGET_NS=$(jq -r '.namespace.target // ""' "$MAN")

while IFS="$(printf '\t')" read -r id kind package namespace verdict item ver rev anchor active group; do
    [ -n "$id" ] || continue

    echo "$id" | grep -Eq "$RES_ID_GRAMMAR" \
        || add V04 "$id" "resource id does not match $RES_ID_GRAMMAR"

    case "$group" in
        customized) case "$id" in cst.*) ;; *) add V04 "$id" "a considered resource must carry a cst. id" ;; esac ;;
        created)    case "$id" in new.*) ;; *) add V04 "$id" "a created resource must carry a new. id" ;; esac ;;
    esac

    case "$kind" in
        agent|skill|workflow|rule) ;;
        *) add V13 "$id" "kind is \"$kind\"; expected agent, skill, workflow or rule" ;;
    esac

    [ -n "$package" ] || add V13 "$id" "has no package"

    if [ -n "$TARGET_NS" ] && [ -n "$namespace" ] && [ "$namespace" != "$TARGET_NS" ]; then
        add V13 "$id" "namespace is \"$namespace\" but the run targets \"$TARGET_NS\""
    fi

    if [ "$active" = "true" ] && [ "$ver" = "null" ]; then
        add V13 "$id" "active is true with no version_id; activation returns a version id"
    fi

    case "$group" in
    created)
        [ "$item" != "null" ] || add V13 "$id" "created with no item_id"
        [ "$ver"  != "null" ] || add V13 "$id" "created with no version_id"
        # Tested as a string first: `[ "$rev" -lt 1 ]` on a non-numeric value is a shell error,
        # not a false, so a revision of "two" would otherwise slip through as if it had passed.
        if [ "$rev" = "null" ]; then
            add V13 "$id" "created with no revision"
        elif ! is_uint "$rev"; then
            add V13 "$id" "revision is \"$rev\"; expected a positive integer"
        elif [ "$rev" -lt 1 ]; then
            add V13 "$id" "revision is $rev; a created item starts at 1"
        fi
        [ "$anchor" = "null" ] \
            || add V13 "$id" "created but carries forked_from_version_id $anchor; a creation has no anchor"
        ;;
    customized)
        case "$verdict" in
        unchanged)
            for pair in "item_id:$item" "version_id:$ver" "revision:$rev" "forked_from_version_id:$anchor"; do
                field=${pair%%:*}; value=${pair#*:}
                [ "$value" = "null" ] \
                    || add V13 "$id" "verdict is unchanged but $field is $value; nothing was written"
            done
            [ "$active" = "false" ] \
                || add V13 "$id" "verdict is unchanged but active is true"
            ;;
        customized)
            for pair in "item_id:$item" "version_id:$ver" "revision:$rev" "forked_from_version_id:$anchor"; do
                field=${pair%%:*}; value=${pair#*:}
                [ "$value" != "null" ] \
                    || add V13 "$id" "verdict is customized but $field is missing; the four calls each return one"
            done
            ;;
        heavy)
            # Applied or declined, but not half of either: a heavy verdict carries the full set of
            # ids or none of them.
            n_set=0
            for value in "$item" "$ver" "$rev" "$anchor"; do
                [ "$value" = "null" ] || n_set=$((n_set + 1))
            done
            if [ "$n_set" -ne 0 ] && [ "$n_set" -ne 4 ]; then
                add V13 "$id" "verdict is heavy with $n_set of 4 ids set; applied or declined, never half"
            fi
            ;;
        *)
            add V13 "$id" "verdict is \"$verdict\"; expected unchanged, customized or heavy"
            ;;
        esac
        ;;
    esac
done < "$TMP/resources"

# ---------------------------------------------------- V14  resource sources resolve to a clone
if ! jq -r '
    ((.resources.customized // []) + (.resources.created // []))[]
  | . as $r | (.sources // [])[] | "\($r.id // "")\t\(.)"' "$MAN" > "$TMP/res-src" 2>&1
then
    add V14 "(validator)" "jq could not list resource sources: $(tr '\n' ' ' < "$TMP/res-src" | cut -c1-160)"
    : > "$TMP/res-src"
fi

while IFS="$(printf '\t')" read -r id src; do
    [ -n "$src" ] || continue
    case "$src" in
        */*) slug=${src%%/*}
             grep -qxF "$slug" "$TMP/clone-slugs" \
                || add V14 "$id" "sources cites \"$slug\", which manifest.json .clones does not have" ;;
        *)   add V14 "$id" "sources entry is not <clone-slug>/<path>: $src" ;;
    esac
done < "$TMP/res-src"

jq_check V14 '(.clones // [])[] | select((.sha // "") == "") | "\(.slug // "?")\thas no sha; every citation into it is unverifiable once the clone is gone"'

# ------------------------------------------------------- V16  the review happened and is readable
jq_check V16 '
    [
      (if (.review | type) != "object"
         then "review\tis absent or not an object; the step 8 review is part of the run, and \"skipped\" must not read the same as \"clean\""
         else empty end),
      (if (.review | type) == "object" and ((.review.ran // false) != true)
         then "review\tran is \((.review.ran // "absent") | tostring); the review is not optional"
         else empty end),
      (if (.review | type) == "object" and ((.review.findings | type) != "array")
         then "review\tfindings is not an array; a review with no readable record is a review nobody can audit"
         else empty end),
      (if (.review | type) == "object" and ((.review.dropped // null) | type) != "number"
         then "review\tdropped is not a number; findings filtered for having no failure scenario are counted, never dropped silently"
         else empty end)
    ][]'

# ------------------------------------- V17  every finding was judged, and every rejection explained
#
# This is the check that makes "think critically about the report" mechanical. A reviewer told to
# argue the run is wrong produces findings that are plausible and false; the orchestrator is required
# to say which is which, on the record. An unjudged finding is the work not done, and a rejection
# with no reason is a dismissal wearing a judgement's clothes - and nothing downstream can tell it
# apart from a real one.
jq_check V17 '
    (.review.findings // [])[]
  | . as $f
  | (.id // "") as $id
  | (.adjudication // "") as $adj
  | [
      (if ($id | test("^rev\\.[0-9]{2,}$") | not)
         then "\($id)\tid does not match ^rev\\.[0-9]{2,}$" else empty end),
      (if ($adj == "")
         then "\($id)\thas no adjudication; every finding is judged confirmed, rejected or deferred - leaving one unjudged is the critical thinking not done"
       elif ([$adj] | inside(["confirmed","rejected","deferred"]) | not)
         then "\($id)\tadjudication is \"\($adj)\"; expected confirmed, rejected or deferred"
         else empty end),
      (if $adj == "confirmed" and (($f.action // "") | gsub("\\s";"") == "")
         then "\($id)\tis confirmed with no action; a confirmed finding says what was done about it"
         else empty end),
      (if (($adj == "rejected") or ($adj == "deferred")) and (($f.reason // "") | gsub("\\s";"") == "")
         then "\($id)\tis \($adj) with no reason; an unexplained dismissal is how a real finding gets buried alongside the noise"
         else empty end),
      (if ($adj == "rejected") and (($f.action // "") != "")
         then "\($id)\tis rejected but carries an action; nothing is done about a finding that does not hold"
         else empty end),
      (if (($f.claim // "") | gsub("\\s";"") == "")
         then "\($id)\thas no claim; the finding cannot be judged or re-checked later"
         else empty end),
      (if (($f.subject // "") | gsub("\\s";"") == "")
         then "\($id)\thas no subject; nothing says which resource or document the claim is against"
         else empty end)
    ][]'

# ------------------------------------------------------------------- V15  coverage adds up
jq_check V15 '
    (.coverage // {}) as $c
  | ((.resources.customized // []) | length) as $n_cst
  | ((.resources.created    // []) | length) as $n_new
  | ((.packages.allowed     // []) | length) as $n_allowed
  | ((.packages.universe    // []) | length) as $n_universe
  | ((.clones               // []) | length) as $n_clones
  | ((.resources.customized // []) | map(select(.verdict == "customized")) | length) as $v_cst
  | ((.resources.customized // []) | map(select(.verdict == "unchanged"))  | length) as $v_unc
  | ((.resources.customized // []) | map(select(.verdict == "heavy"))      | length) as $v_hvy
  | ((.review.findings // []) | length) as $n_find
  | ((.review.findings // []) | map(select(.adjudication == "confirmed")) | length) as $a_con
  | ((.review.findings // []) | map(select(.adjudication == "rejected"))  | length) as $a_rej
  | ((.review.findings // []) | map(select(.adjudication == "deferred"))  | length) as $a_def
  | [ "resources_in_scope", "resources_customized", "resources_unchanged", "resources_heavy",
      "resources_created", "packages_allowed", "packages_offered", "repos_analyzed",
      "review_findings", "review_confirmed", "review_rejected", "review_deferred",
      "review_dropped" ]
    as $required
  | [
      ($required[] as $k | select(($c | has($k)) | not) | "coverage\tis missing \($k)"),
      (if ($c.resources_in_scope? // -1) >= 0 and ($c.resources_in_scope != $n_cst)
         then "coverage\tresources_in_scope is \($c.resources_in_scope) but resources.customized has \($n_cst) entr(ies)" else empty end),
      (if ($c.resources_customized? // -1) >= 0 and ($c.resources_customized != $v_cst)
         then "coverage\tresources_customized is \($c.resources_customized) but \($v_cst) entr(ies) carry that verdict" else empty end),
      (if ($c.resources_unchanged? // -1) >= 0 and ($c.resources_unchanged != $v_unc)
         then "coverage\tresources_unchanged is \($c.resources_unchanged) but \($v_unc) entr(ies) carry that verdict" else empty end),
      (if ($c.resources_heavy? // -1) >= 0 and ($c.resources_heavy != $v_hvy)
         then "coverage\tresources_heavy is \($c.resources_heavy) but \($v_hvy) entr(ies) carry that verdict" else empty end),
      (if ($c.resources_created? // -1) >= 0 and ($c.resources_created != $n_new)
         then "coverage\tresources_created is \($c.resources_created) but resources.created has \($n_new) entr(ies)" else empty end),
      (if ($c.packages_allowed? // -1) >= 0 and ($c.packages_allowed != $n_allowed)
         then "coverage\tpackages_allowed is \($c.packages_allowed) but packages.allowed has \($n_allowed)" else empty end),
      (if ($c.packages_offered? // -1) >= 0 and ($c.packages_offered != $n_universe)
         then "coverage\tpackages_offered is \($c.packages_offered) but packages.universe has \($n_universe)" else empty end),
      (if ($c.repos_analyzed? // -1) >= 0 and ($c.repos_analyzed != $n_clones)
         then "coverage\trepos_analyzed is \($c.repos_analyzed) but clones has \($n_clones)" else empty end),
      (if (($c.resources_customized? // 0) + ($c.resources_unchanged? // 0) + ($c.resources_heavy? // 0))
          != ($c.resources_in_scope? // -1)
         then "coverage\tthe three verdict counts sum to \(($c.resources_customized? // 0) + ($c.resources_unchanged? // 0) + ($c.resources_heavy? // 0)), not resources_in_scope \($c.resources_in_scope? // "absent")" else empty end),
      (if ($c.review_findings? // -1) >= 0 and ($c.review_findings != $n_find)
         then "coverage\treview_findings is \($c.review_findings) but review.findings has \($n_find) entr(ies)" else empty end),
      (if ($c.review_confirmed? // -1) >= 0 and ($c.review_confirmed != $a_con)
         then "coverage\treview_confirmed is \($c.review_confirmed) but \($a_con) finding(s) are confirmed" else empty end),
      (if ($c.review_rejected? // -1) >= 0 and ($c.review_rejected != $a_rej)
         then "coverage\treview_rejected is \($c.review_rejected) but \($a_rej) finding(s) are rejected" else empty end),
      (if ($c.review_deferred? // -1) >= 0 and ($c.review_deferred != $a_def)
         then "coverage\treview_deferred is \($c.review_deferred) but \($a_def) finding(s) are deferred" else empty end),
      (if ($c.review_dropped? // -1) >= 0 and ($c.review_dropped != (.review.dropped // -1))
         then "coverage\treview_dropped is \($c.review_dropped) but review.dropped is \(.review.dropped // "absent")" else empty end),
      (if (($c.review_confirmed? // 0) + ($c.review_rejected? // 0) + ($c.review_deferred? // 0))
          != ($c.review_findings? // -1)
         then "coverage\tthe three adjudication counts sum to \(($c.review_confirmed? // 0) + ($c.review_rejected? // 0) + ($c.review_deferred? // 0)), not review_findings \($c.review_findings? // "absent")" else empty end)
    ][]' 

# ------------------------------------------------------------------ L01..L05  against the server
if [ "$LIVE" -eq 1 ]; then
    BASE=$(jq -r '.server.base_url // ""' "$MAN" | sed 's|/*$||')
    ORG_ID=$(jq -r '.org.id // ""' "$MAN")

    if [ -z "$BASE" ] || [ -z "$ORG_ID" ]; then
        add L01 "server" "manifest.json has no server.base_url or org.id; --live has nothing to call"
    else
        get() {   # $1 = path; body to stdout, non-2xx swallowed and reported by the caller
            curl -sS --fail-with-body -m 30 \
                 -H "Authorization: Bearer $BUILDERSOS_TOKEN" "$BASE$1" 2>/dev/null
        }

        # L01  the manifest was written against this tenant
        if get /auth/me > "$TMP/me" 2>/dev/null; then
            live_org=$(jq -r '.org.id // ""' "$TMP/me")
            [ "$live_org" = "$ORG_ID" ] \
                || add L01 "auth/me" "the token's org is $live_org but the manifest records $ORG_ID"
        else
            add L01 "auth/me" "could not be read; the token may be expired or the server unreachable"
        fi

        # L02  entitlement matches
        if get "/admin/org-packages?org_id=$ORG_ID" > "$TMP/pkg" 2>/dev/null; then
            jq_check L02 '
                ($m[0].packages.allowed // [] | sort) as $want
              | ($m[0].packages.mode // "") as $wmode
              | (.packages // [] | sort) as $have
              | [ (if $have != $want then "org-packages\tserver serves \($have) but the manifest records \($want)" else empty end),
                  (if (.mode // "") != $wmode then "org-packages\tserver mode is \(.mode // "") but the manifest records \($wmode)" else empty end)
                ][]' --slurpfile m "$MAN" "$TMP/pkg"
        else
            add L02 "org-packages" "could not be read"
        fi

        # L04  the chain matches
        if get "/admin/orgs/$ORG_ID/chain" > "$TMP/chain" 2>/dev/null; then
            jq_check L04 '
                ($m[0].namespace.chain // []) as $want
              | ([.[] | .slug]) as $have
              | if $have != $want
                then "chain\tserver serves \($have) but the manifest records \($want)"
                else empty end' --slurpfile m "$MAN" "$TMP/chain"
        else
            add L04 "chain" "could not be read (editing or reading a chain may need platform_admin)"
        fi

        # L03  every recorded active version is the one being served
        jq -r '
            ((.resources.customized // []) + (.resources.created // []))[]
          | select((.active // false) and (.kind // "") != "" and (.version_id // null) != null)
          | [ (.id // ""), .kind, .package, .slug, (.namespace // ""), (.version_id | tostring) ]
          | @tsv' "$MAN" > "$TMP/live-active" 2> "$TMP/liveerr" \
            || add L03 "(validator)" "jq could not list active resources: $(tr '\n' ' ' < "$TMP/liveerr" | cut -c1-160)"

        while IFS="$(printf '\t')" read -r id kind package slug namespace want; do
            [ -n "$id" ] || continue
            if get "/admin/items/$kind/$package/$slug?namespace=$namespace" > "$TMP/item" 2>/dev/null
            then
                have=$(jq -r '.active_version_id // "null"' "$TMP/item")
                [ "$have" = "$want" ] \
                    || add L03 "$id" "server serves version $have but the manifest records $want as active"
            else
                add L03 "$id" "could not be read at $kind/$package/$slug in namespace \"$namespace\""
            fi
        done < "$TMP/live-active"

        # L05  accidental shadowing
        if get "/admin/orgs/$ORG_ID/collisions" > "$TMP/coll" 2>/dev/null; then
            jq_check L05 '.[] | "\(.kind)/\(.package)/\(.slug)\tshadows \(.collides_with | join(", ")) without a fork anchor; serving=\(.serving)"' \
                "$TMP/coll"
        else
            add L05 "collisions" "could not be read"
        fi

        # L06  nothing this run wrote is sitting in the platform namespace
        #
        # Matched on item_id, never on (kind, package, slug): a fork deliberately shares that triple
        # with the item it shadows, so a slug comparison would fire on every correct customization.
        # Item ids are unique across namespaces, which makes them the only sound key here.
        if get "/admin/items?namespace=builders" > "$TMP/builders" 2>/dev/null; then
            jq -r '[.[] | .id] | map(tostring) | .[]' "$TMP/builders" 2>/dev/null \
                | sort -u > "$TMP/builders-ids"
            jq -r '
                ((.resources.customized // []) + (.resources.created // []))[]
              | select((.item_id // null) != null)
              | "\(.id // "")\t\(.item_id)"' "$MAN" 2>/dev/null \
            | while IFS="$(printf '\t')" read -r id item; do
                [ -n "$item" ] || continue
                grep -qxF "$item" "$TMP/builders-ids" \
                    && add L06 "$id" "item $item is served from the builders namespace; a write meant for \"$TARGET_NS\" landed in the platform namespace, which every org is served"
            done
        else
            add L06 "builders" "could not be read; cannot confirm nothing landed in the platform namespace"
        fi

        # Drift is information, not a finding: a fork falling behind upstream is expected.
        if get "/admin/orgs/$ORG_ID/drift" > "$TMP/drift" 2>/dev/null; then
            behind=$(jq -r '[.[] | select((.base.behind // 0) > 0)] | length' "$TMP/drift" 2>/dev/null)
            if is_uint "$behind" && [ "$behind" -gt 0 ]; then
                echo "validate.sh: note - $behind fork(s) are behind their upstream base (GET /admin/orgs/$ORG_ID/drift)."
            fi
        fi
    fi
fi

report
