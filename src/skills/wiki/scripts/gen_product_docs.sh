#!/bin/sh
# gen_product_docs.sh - generate the computed half of the product altitude.
#
# Usage:
#   gen_product_docs.sh [--wiki DIR] [--product prd.checkout]
#
# Four product documents are arithmetic, not authorship: capability-map, contracts,
# constraints and gaps. Their tables come out of graph.json and capabilities.json, so they are
# reproducible and a reviewer can check them against the inputs.
#
# Running these before any worker writes prose is deliberate. A narrating worker then has the
# computed tables in front of it and is describing something that already exists, rather than
# recalling a system it read about several steps ago - which is where cross-repository
# summaries usually start inventing.
#
# Writes the AUTOGEN block of each computed document, preserving anything outside the fences.
# Exit: 0 ok, 3 missing inputs.

set -eu
. "$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)/lib/common.sh"

ONLY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --wiki) WIKI_ROOT=$2; export WIKI_ROOT; shift 2 ;;
    --wiki=*) WIKI_ROOT=${1#*=}; export WIKI_ROOT; shift ;;
    --product) ONLY=$2; shift 2 ;;
    -h|--help) sed -n '2,20p' "$0"; exit $EX_OK ;;
    *) _die $EX_USAGE "unknown argument: $1" ;;
  esac
done

WIKI=$(_wiki_root); STATE=$(_state_dir)
_need jq
[ -f "$WIKI/graph.json" ] || _die $EX_PRECOND "no graph.json - run join_interfaces.sh first"
CAPS="$STATE/capabilities.json"
[ -f "$CAPS" ] || _die $EX_PRECOND "no capabilities.json - run cluster_capabilities.sh first"

CST=$(_tmp cst)
cat "$STATE/entities"/*.constraints.jsonl 2>/dev/null | jq -s '.' > "$CST" || printf '[]' > "$CST"

# project id -> product, from the project documents themselves.
PMAP=$(_tmp pmap)
find "$WIKI/projects" -name 'overview.md' -path '*/architecture/*' 2>/dev/null | while IFS= read -r f; do
  pid=$(_fm_raw "$f" project); prod=$(_fm_raw "$f" product)
  slug=$(printf '%s' "${f#"$WIKI"/projects/}" | cut -d/ -f1)
  [ -n "$pid" ] && jq -nc --arg id "$pid" --arg prod "$prod" --arg slug "$slug" \
    '{project_id: $id, product: (if $prod == "" then null else $prod end), slug: $slug}'
done | jq -s '.' > "$PMAP"

PRODUCTS=$(jq -r '.[] | .product // empty' "$PMAP" | LC_ALL=C sort -u)
[ -n "$PRODUCTS" ] || { _warn "no products found in project frontmatter"; exit $EX_OK; }

# _ensure_doc PATH ID KIND TEMPLATE PRODUCT SUMMARY DERIVED_JSON
# Creates the document shell when absent. Never overwrites an existing one: everything outside
# the AUTOGEN fence belongs to whoever wrote it.
_ensure_doc() {
  _p=$1; _id=$2; _kind=$3; _tpl=$4; _prod=$5; _sum=$6; _der=$7; _blk=$8
  if [ -f "$_p" ]; then
    _is_autogen "$_p" || { _warn "skipping hand-written document: ${_p#"$WIKI"/}"; return 1; }
    return 0
  fi
  _fam=$(jq -r --arg p "$_prod" 'first(.[] | select(.product == $p) | .family // "") // ""' "$PMAP" 2>/dev/null || printf '')
  mkdir -p "$(dirname "$_p")"
  {
    printf -- '---\nid: %s\naltitude: product\ndoc_kind: %s\n' "$_id" "$_kind"
    [ -n "$_fam" ] && printf 'family: %s\n' "$_fam"
    printf 'product: %s\ntemplate: %s\nlast_verified: %s\nconfidence: medium\nautogen: true\nsummary: %s\nderived_from: %s\n---\n' \
      "$_prod" "$_tpl" "$(_now)" "$_sum" "$_der"
    printf '```json wikify\n{"evidence":{},"claims":{}}\n```\n\n'
    printf '# %s\n\n' "$(printf '%s' "$_kind" | tr '-' ' ')"
    printf '<!-- AUTOGEN:BEGIN block=%s template=%s key=pending -->\n<!-- AUTOGEN:END block=%s -->\n' "$_blk" "$_tpl" "$_blk"
  } | _write "$_p"
  return 0
}

# A computed document states no prose claims: its body is a deterministic projection of
# graph.json, so its provenance is the pipeline plus derived_from, and anyone can re-run and
# diff to check it. Carrying prose claims forward across a regeneration would leave behind
# claims that cite nothing - true, and useless.
_mark_computed() {
  _set_fm "$1" produced_by computed
  _set_fm "$1" last_verified "$(_now)"
  _set_meta "$1" '{"evidence":{},"claims":{}}'
}

for prod in $PRODUCTS; do
  [ -z "$ONLY" ] || [ "$ONLY" = "$prod" ] || continue
  slug=$(printf '%s' "$prod" | sed 's/^prd\.//')
  dir="$WIKI/products/$slug"
  ids=$(jq -c --arg p "$prod" '[.[] | select(.product == $p) | .project_id]' "$PMAP")
  derived=$(jq -c --arg p "$prod" '[.[] | select(.product == $p) | .project_id + ".prod.capabilities"]' "$PMAP")
  _info "product $prod ($(printf '%s' "$ids" | jq length) projects)"

  # ---------------------------------------------------------------- capability map
  BODY=$(_tmp body)
  jq -r --argjson ids "$ids" --slurpfile g "$WIKI/graph.json" '
    (.clusters | map(select(.projects | any(. as $x | $ids | index($x))))) as $cs
    | ($g[0].nodes | map({key: .id, value: .label}) | from_entries) as $labels
    | ["| Capability | Implemented by | Interfaces | Scope | Review |",
       "|---|---|---|---|---|"]
      + (if ($cs | length) == 0 then ["| _No capabilities recorded for this product._ | | | | |"]
         else ($cs | map(
           "| **\(.name)**\(if (.aliases | length) > 1 then "<br>_also: " + ((.aliases - [.name]) | join(", ")) + "_" else "" end)"
           + " | " + (.projects | map($labels[.] // .) | join(", "))
           + " | " + (if (.interfaces | length) == 0 then "_none_" else (.interfaces | join("<br>")) end)
           + " | " + .scope
           + " | " + (if .needs_review then "**held together by one record: `\(.bridges[0].name)`**" elif .weak_only then "joined on a weak match" else "-" end)
           + " |")) end)
      + ["", "Capabilities are grouped by the interfaces that evidence them, not by name, so a",
         "capability called different things in different repositories appears once.",
         "A row marked for review is a merge no human has confirmed."]
    | .[]' "$CAPS" > "$BODY"
  if _ensure_doc "$dir/capability-map.md" "$prod.capability-map" "capability-map" "capability-map@1" "$prod" \
      "Which projects implement each capability of this product, and how strong the evidence is." \
      "$derived" "capability-map"; then
    _splice "$dir/capability-map.md" "capability-map" "$BODY"
    _mark_computed "$dir/capability-map.md"
  fi

  # ---------------------------------------------------------------- contracts
  jq -r --argjson ids "$ids" '
    (.nodes | map({key: .id, value: .label}) | from_entries) as $L
    | (.edges | map(select((.from | IN($ids[])) or (.to | IN($ids[]))))) as $e
    | ["| From | To | Interface | Kind | Match cost | Confidence |", "|---|---|---|---|---|---|"]
      + (if ($e | length) == 0 then ["| _No inter-project calls detected._ | | | | | |"]
         else ($e | sort_by([.from, .to, .provider_key]) | map(
           "| \($L[.from] // .from) | \($L[.to] // .to) | `\(.provider_key // "?")` | \(.kind) | \(.cost) | \(.confidence)\(if .status == "weak" then " (weak)" else "" end) |")) end)
      + ["", "Cost is how far apart the two sides descriptions were: 0 is an exact match, higher",
         "means a gateway prefix or version difference had to be absorbed. A weak edge is",
         "reported but may not support a claim anywhere in this wiki."]
    | .[]' "$WIKI/graph.json" > "$BODY"
  if _ensure_doc "$dir/contracts.md" "$prod.contracts" "contracts" "contracts@1" "$prod" \
      "Which projects call which, over what interfaces, and how confident each link is." \
      "$(jq -c --arg p "$prod" '[.[] | select(.product == $p) | .project_id + ".arch.interfaces"]' "$PMAP")" "contracts"; then
    if [ -f "$STATE/mermaid/$slug.mmd" ]; then
      { printf '```mermaid\n'; cat "$STATE/mermaid/$slug.mmd"; printf '\n```\n\n'; cat "$BODY"; } > "$BODY.2"
      mv "$BODY.2" "$BODY"
    fi
    _splice "$dir/contracts.md" "contracts" "$BODY"
    _mark_computed "$dir/contracts.md"
  fi

  # ---------------------------------------------------------------- gaps
  # Every row here is derived. None of it is discoverable from inside a single repository,
  # which is the whole reason the product altitude exists.
  jq -r --argjson ids "$ids" --slurpfile c "$CST" '
    (.nodes | map({key: .id, value: .label}) | from_entries) as $L
    | (.dangling | map(select(.from | IN($ids[])))) as $dang
    | (.unclaimed | map(select(.project_id | IN($ids[])))) as $unc
    | (.ambiguous | map(select(.from | IN($ids[])))) as $amb
    | (.opaque | map(select(.from | IN($ids[])))) as $opq
    | ($c[0] // []) as $cst
    | ([$cst[] | select(.project_id | IN($ids[]))] | group_by(.kind)
       | map(select(length > 1))
       | map(select((map(.value) | max) > ((map(.value) | min) * 2)))) as $conflicts
    | ["## Calls that resolve to nothing", ""]
      + (if ($dang | length) == 0 then ["_None._"] else
           ["| From | Target | Reading |", "|---|---|---|"]
           + ($dang | map("| \($L[.from] // .from) | `\(.raw // "?")` | "
               + (if ((.raw // "") | test("^https?://[a-z0-9.-]+\\.[a-z]{2,}"))
                  then "external dependency"
                  else "**no project in scope provides this - broken or undiscovered**" end)
               + " |"))
         end)
      + ["", "## Interfaces nobody calls", ""]
      + (if ($unc | length) == 0 then ["_None._"] else
           ["| Project | Interface | Reading |", "|---|---|---|"]
           + ($unc | map("| \($L[.project_id] // .project_id) | `\(.method // "") \(.path // "?")` | possibly unused; public surfaces are already excluded |"))
         end)
      + ["", "## Ambiguous links", ""]
      + (if ($amb | length) == 0 then ["_None._"] else
           ["| From | Key | Candidates |", "|---|---|---|"]
           + ($amb | map("| \($L[.from] // .from) | `\(.match_key)` | \((.candidates // []) | map($L[.] // .) | join(", ")) |"))
         end)
      + ["", "## Calls that could not be read statically", ""]
      + (if ($opq | length) == 0 then ["_None._"] else
           ($opq | map("- `\(.evidence.path // "?"):\(.evidence.lines // "?")` - target is computed at runtime"))
         end)
      + ["", "## Conflicting limits", ""]
      + (if ($conflicts | length) == 0 then ["_None detected._"] else
           ($conflicts | map("- **\(.[0].kind)** ranges from \((map(.value) | min)) to \((map(.value) | max)) \(.[0].unit // "") across this product; the strictest value governs any path that crosses both"))
         end)
    | .[]' "$WIKI/graph.json" > "$BODY"
  if _ensure_doc "$dir/gaps.md" "$prod.gaps" "gaps" "gaps@1" "$prod" \
      "Where this product does not hold together: broken links, unused surfaces and conflicting limits." \
      "$derived" "gaps"; then
    _splice "$dir/gaps.md" "gaps" "$BODY"
    _mark_computed "$dir/gaps.md"
  fi

  rm -f "$BODY"
done

_log "computed product documents written"
