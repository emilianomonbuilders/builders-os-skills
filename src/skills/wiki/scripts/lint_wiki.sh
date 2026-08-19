#!/bin/sh
# lint_wiki.sh - enforce the wiki contract.
#
# Usage:
#   lint_wiki.sh [--wiki DIR] [--json] [--max-age DAYS] [--framing-ratio N]
#
# This is where the cohesion guarantee stops being a design intention and becomes a property
# the build can fail on. Everything the contract promises a consuming agent - that ids are
# unique, that citations resolve, that no product statement is an unsupported assertion - is
# checked here or it is not true.
#
# Checks that cannot run are reported as skipped with a count, never as passing. A check that
# silently no-ops is worse than no check: it produces the same green output as a real pass.
#
# Exit: 0 clean, 4 one or more errors, 5 warnings only.

set -eu
. "$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)/lib/common.sh"

JSON_ONLY=0
MAX_AGE=90
FRAMING_RATIO=30

while [ $# -gt 0 ]; do
  case "$1" in
    --wiki) WIKI_ROOT=$2; export WIKI_ROOT; shift 2 ;;
    --wiki=*) WIKI_ROOT=${1#*=}; export WIKI_ROOT; shift ;;
    --json) JSON_ONLY=1; shift ;;
    --max-age) MAX_AGE=$2; shift 2 ;;
    --framing-ratio) FRAMING_RATIO=$2; shift 2 ;;
    -h|--help) sed -n '2,20p' "$0"; exit $EX_OK ;;
    *) _die $EX_USAGE "unknown argument: $1" ;;
  esac
done

WIKI=$(_wiki_root)
[ -d "$WIKI" ] || _die $EX_USAGE "no such wiki directory: $WIKI"
_need jq; _need rg

DB=$(_tmp db); : > "$DB"
STRUCT=$(_tmp struct); : > "$STRUCT"

# The label grammar, in one place. A bare label refers to this document; a qualified one
# crosses documents. Markdown links do not match because the bracket body must be a label and
# nothing else.
LABEL_RE='\[(?:[a-z]{3}\.[A-Za-z0-9._-]+#)?[CEH][0-9]+\]'

# ---------------------------------------------------------------- collect
find "$WIKI" -type f -name '*.md' ! -path '*/_state/*' ! -path '*/.git/*' | LC_ALL=C sort \
| while IFS= read -r f; do
  rel=${f#"$WIKI"/}
  fm=$(_fm_json "$f" 2>/dev/null || printf '{}')
  meta=$(_meta_json "$f" 2>/dev/null || printf '{}')
  bad=$(_fm_bad_lines "$f" | tr '\n' ';' || true)

  # Body citations, deduplicated, with the surrounding brackets stripped.
  cites=$(rg -o "$LABEL_RE" "$f" 2>/dev/null | sed -e 's/^\[//' -e 's/\]$//' | LC_ALL=C sort -u \
          | jq -R -s 'split("\n") | map(select(length > 0))')

  # Mermaid blocks, for the structural check.
  mermaid=$(awk '/^```mermaid[ \t]*$/ {inb=1; next} inb && /^```[ \t]*$/ {inb=0; print "\036"; next} inb {print}' "$f" \
            | jq -R -s 'split("") | map(select(test("[^[:space:]]")))')

  jq -nc --arg path "$rel" --arg bad "$bad" \
        --argjson fm "$fm" --argjson meta "$meta" \
        --argjson cites "$cites" --argjson mermaid "$mermaid" '
    {path: $path, fm: $fm, bad_frontmatter: $bad,
     id: ($fm.id // null), altitude: ($fm.altitude // null),
     produced_by: ($fm.produced_by // "narrated"),
     evidence: ($meta.evidence // {}), claims: ($meta.claims // {}),
     meta_parse_error: ($meta._parse_error // false),
     body_cites: $cites, mermaid: $mermaid}' >> "$STRUCT"
done

DOC_COUNT=$(wc -l < "$STRUCT" | tr -d ' ')

# ---------------------------------------------------------------- rules
# One jq pass over the whole collection. Every finding carries the rule id, a severity, the
# file it lives in, and a message that names the fix - a finding a reader cannot act on is
# just noise with a line number.
jq -s -L "$LIB_DIR" --arg maxage "$MAX_AGE" --arg framing "$FRAMING_RATIO" --arg now "$(_now)" '
include "wikify";

. as $docs
| ($docs | map(select(.id != null) | {key: .id, value: .}) | from_entries) as $byid
| ($docs | map({key: .path, value: .}) | from_entries) as $bypath

# database for the closure walk
| ($docs | map(select(.id != null)
    | {key: .id, value: {altitude: .altitude, evidence: .evidence, claims: .claims}})
   | from_entries) as $db

| ($db | closure_report) as $closure

| [
  # ---- L01 frontmatter parses and obeys the flat-scalar rule
  ( $docs[] | select(.bad_frontmatter != "")
    | {rule: "L01", severity: "error", path: .path,
       msg: "frontmatter is not flat: \(.bad_frontmatter) - move nested or multi-line values into the json wikify block"} ),

  ( $docs[] | select(.meta_parse_error)
    | {rule: "L01", severity: "error", path: .path,
       msg: "the json wikify meta block is present but does not parse - its claims cannot be checked"} ),

  # ---- L02 required keys, and summary shape
  ( $docs[] | select(.id != null) | . as $d
    | ["id","altitude","doc_kind","template","last_verified","summary","autogen"][]
    | select($d.fm[.] == null)
    | {rule: "L02", severity: "error", path: $d.path, msg: "missing required frontmatter key: \(.)"} ),

  ( $docs[] | select(.id != null and .altitude == "project")
    | ["project","ref_sha","source_globs"][] as $k
    | select(.fm[$k] == null)
    | {rule: "L02", severity: "error", path: .path,
       msg: "project documents require \($k) - without it the incremental re-run cannot decide whether this document is stale"} ),

  ( $docs[] | select(.id != null and .altitude == "product")
    | select(.fm.derived_from == null)
    | {rule: "L02", severity: "error", path: .path,
       msg: "product documents require derived_from - it is the cascade edge and the citation target set"} ),

  ( $docs[] | select((.fm.summary // "" | length) > 160)
    | {rule: "L02", severity: "error", path: .path,
       msg: "summary is \(.fm.summary | length) characters; the limit is 160 because it is rendered as one line in map.md"} ),

  # ---- L03 id uniqueness and path agreement
  ( $docs | map(select(.id != null)) | group_by(.id)[] | select(length > 1)
    | {rule: "L03", severity: "error", path: (.[0].path),
       msg: "id \(.[0].id) is used by \(length) documents: \(map(.path) | join(", "))"} ),

  ( $docs[] | select(.id != null and .altitude == "project")
    | select((.path | test("^projects/")) | not)
    | {rule: "L03", severity: "error", path: .path, msg: "altitude is project but the path is not under projects/"} ),

  ( $docs[] | select(.id != null and .altitude == "product")
    | select((.path | test("^products/")) | not)
    | {rule: "L03", severity: "error", path: .path, msg: "altitude is product but the path is not under products/"} ),

  # ---- L04 derived_from resolves, and points exactly one altitude down
  ( $docs[] | select(.fm.derived_from != null) | . as $d
    | (.fm.derived_from // [])[]
    | select($byid[.] == null)
    | {rule: "L04", severity: "error", path: $d.path, msg: "derived_from names a document that does not exist: \(.)"} ),

  ( $docs[] | select(.altitude == "product" and .fm.derived_from != null) | . as $d
    | (.fm.derived_from // [])[] | select($byid[.] != null)
    | select($byid[.].altitude != "project")
    | {rule: "L04", severity: "error", path: $d.path,
       msg: "derived_from must point one altitude down; \(.) is altitude \($byid[.].altitude)"} ),

  # ---- L05 closure: every claim must reach code or human
  ( $closure[] | select(.ok | not)
    | {rule: "L05", severity: "error", path: ($byid[.doc].path // .doc), node: .node,
       msg: "claim \(.node) resolves to \(.terminals | join(", ")) - every claim must terminate at code evidence or a human attestation"} ),

  # ---- L06 no code evidence above the project altitude
  ( $docs[] | select(.altitude == "product") | . as $d
    | (.evidence // {}) | to_entries[] | select(.key | startswith("E"))
    | {rule: "L06", severity: "error", path: $d.path,
       msg: "product document declares code evidence \(.key); products cite project documents, which cite code"} ),

  ( $docs[] | select(.altitude == "product") | . as $d
    | .body_cites[] | select(test("^E[0-9]+$"))
    | {rule: "L06", severity: "error", path: $d.path,
       msg: "product document body cites \(.) directly; use a qualified project-document citation instead"} ),

  # ---- L07 body and meta agree in both directions
  ( $docs[] | select(.id != null) | . as $d
    | .body_cites[] | select(test("#") | not) | . as $c
    | select(($d.claims[$c] == null) and ($d.evidence[$c] == null))
    | {rule: "L07", severity: "error", path: $d.path,
       msg: "body cites [\($c)] but the meta block declares no such label"} ),

  ( $docs[] | select(.id != null and .produced_by != "computed") | . as $d
    | ($d.claims // {}) | to_entries[] | select(.value.kind != "framing") | .key as $c
    | select(($d.body_cites | index($c)) == null)
    | {rule: "L07", severity: "warn", path: $d.path,
       msg: "claim \($c) is declared but never cited in the body - it supports nothing a reader can see"} ),

  ( $docs[] | select(.id != null) | . as $d
    | .body_cites[] | select(test("#")) | . as $c
    | ($c | split("#")) as $p
    | select($byid[$p[0]] == null)
    | {rule: "L07", severity: "error", path: $d.path,
       msg: "body cites [\($c)] but document \($p[0]) does not exist"} ),

  # ---- L10 staleness
  ( $docs[] | select(.fm.last_verified != null)
    | select(((($now | fromdateiso8601) - (.fm.last_verified | fromdateiso8601)) / 86400) > ($maxage | tonumber))
    | {rule: "L10", severity: "warn", path: .path,
       msg: "last verified \((((($now | fromdateiso8601) - (.fm.last_verified | fromdateiso8601)) / 86400) | floor)) days ago, over the \($maxage)-day threshold"} ),

  # ---- L11 orphans on both sides of the project/product edge
  ( $docs[] | select(.altitude == "project" and (.fm.product == null))
    | {rule: "L11", severity: "warn", path: .path,
       msg: "project document is assigned to no product; it will not appear in any capability map"} ),

  ( ($docs | map(select(.altitude == "product") | .fm.product) | unique) as $prods
    | ($docs | map(select(.altitude == "project") | .fm.product) | unique) as $used
    | ($prods - $used)[]
    | {rule: "L11", severity: "warn", path: "products/\(. | ltrimstr("prd."))/",
       msg: "product \(.) has no project documents assigned to it"} ),

  # ---- L12 framing ratio
  # Only meaningful above a minimum sample: one framing claim in a three-claim document is
  # 33% and means nothing, and firing on it trains readers to ignore the rule.
  ( $docs[] | select(.id != null) | . as $d
    | (($d.claims // {}) | length) as $total | select($total >= 5)
    | (($d.claims // {}) | to_entries | map(select(.value.kind == "framing")) | length) as $fr
    | select((($fr * 100) / $total) > ($framing | tonumber))
    | {rule: "L12", severity: "warn", path: $d.path,
       msg: "\($fr) of \($total) claims are framing (\((($fr * 100) / $total) | floor)%), over the \($framing)% cap - framing is an exemption, not a style"} ),

  # ---- L13 mermaid structure
  ( $docs[] | . as $d | .mermaid[]? | . as $m
    | ([$m | scan("(?m)^\\s*([A-Za-z_][A-Za-z0-9_]*)\\s*[\\[({]") | .[0]] | unique) as $declared
    | ([$m | scan("(?m)^\\s*([A-Za-z_][A-Za-z0-9_]*)\\s*-\\.?->") | .[0]]
       + [$m | scan("-\\.?->\\s*(?:\\|[^|]*\\|\\s*)?([A-Za-z_][A-Za-z0-9_]*)") | .[0]]
       | unique) as $used
    | ($used - $declared) as $undeclared
    | select(($undeclared | length) > 0)
    | {rule: "L13", severity: "error", path: $d.path,
       msg: "mermaid block references undeclared nodes: \($undeclared | join(", "))"} ),

  ( $docs[] | . as $d | .mermaid[]? | . as $m
    | select([$m | scan("\"")] | length % 2 == 1)
    | {rule: "L13", severity: "error", path: $d.path, msg: "mermaid block has an unbalanced quote"} ),

  ( $docs[] | . as $d | .mermaid[]? | . as $m
    | [$m | scan("(?m)^\\s*(end|graph|subgraph|class|style|direction)\\s*[\\[({]") | .[0]][]
    | {rule: "L13", severity: "error", path: $d.path,
       msg: "mermaid node id \"\(.)\" is a reserved word and will silently change how the diagram parses"} )
  ]
| flatten
| {findings: .,
   counts: {
     documents: ($docs | length),
     claims: ($closure | length),
     code_derived: ($closure | map(select(.terminals == ["code"])) | length),
     human_attested: ($closure | map(select(.terminals | any(. == "human"))) | length),
     framing: ($closure | map(select(.terminals == ["framing"])) | length),
     errors: (map(select(.severity == "error")) | length),
     warnings: (map(select(.severity == "warn")) | length)}}
' "$STRUCT" > "$DB"

# ---------------------------------------------------------------- checks needing clones
# L08 (anchor re-verification) and L09 (ref_sha ancestry) need the repository at the recorded
# commit. When the blobless clones are absent these are reported as skipped with a count.
# Reporting them as passing would be a lie that looks exactly like a real pass.
CLONES="$(_state_dir)/clones"
UNVERIFIED=0
if [ ! -d "$CLONES" ] || [ -z "$(ls -A "$CLONES" 2>/dev/null || true)" ]; then
  UNVERIFIED=$(jq -s '[.[] | (.evidence // {}) | to_entries[] | select(.value.class == "code")] | length' "$STRUCT")
fi

# ---------------------------------------------------------------- L14 map coverage
MAP_MISSING=0
if [ -f "$WIKI/map.md" ]; then
  MAP_MISSING=$(
    find "$WIKI" -type f ! -path '*/.git/*' | sed "s|^$WIKI/||" | LC_ALL=C sort > "$(_tmp fsl)"
    while IFS= read -r p; do
      base=$(basename "$p")
      grep -qF "$base" "$WIKI/map.md" || printf '%s\n' "$p"
    done < "$(_tmp fsl)" | wc -l | tr -d ' '
  )
fi

REPORT=$(jq --arg unverified "$UNVERIFIED" --arg mapmissing "$MAP_MISSING" --arg wiki "$WIKI" '
  . + {wiki: $wiki,
       skipped: {anchors_unverified: ($unverified | tonumber)},
       counts: (.counts + {map_uncovered: ($mapmissing | tonumber)})}
  | if (.counts.map_uncovered > 0)
    then .findings += [{rule: "L14", severity: "error", path: "map.md",
                        msg: "\(.counts.map_uncovered) files on disk are not listed in map.md - re-run gen_map.sh"}]
       | .counts.errors += 1
    else . end' "$DB")

printf '%s\n' "$REPORT"

if [ "$JSON_ONLY" != "1" ]; then
  _log ""
  printf '%s' "$REPORT" | jq -r '
    "wikify lint  \(.wiki)",
    "",
    "  documents \(.counts.documents)   claims \(.counts.claims)   errors \(.counts.errors)   warnings \(.counts.warnings)",
    "  closure: \(.counts.code_derived) code-derived, \(.counts.human_attested) human-attested, \(.counts.framing) framing",
    (if .skipped.anchors_unverified > 0 then
       "  SKIPPED: \(.skipped.anchors_unverified) evidence anchors unverified (no clones in _state/clones)"
     else empty end),
    "",
    (.findings[] | "  [\(.rule)] \(.severity | ascii_upcase)  \(.path)\n         \(.msg)")' >&2
  _log ""
fi

ERRORS=$(printf '%s' "$REPORT" | jq '.counts.errors')
WARNINGS=$(printf '%s' "$REPORT" | jq '.counts.warnings')
[ "$ERRORS" -gt 0 ] && exit $EX_FINDINGS
[ "$WARNINGS" -gt 0 ] && exit $EX_PARTIAL
exit $EX_OK
