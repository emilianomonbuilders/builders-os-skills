#!/bin/sh
# join_interfaces.sh - connect what each project consumes to what another project provides.
#
# Usage:
#   join_interfaces.sh [--wiki DIR] [--strict] [--max-nodes N] [--max-edges N]
#
# This is the step no single-repository tool can do, and the reason the wiki describes an
# organization rather than a pile of repositories. Workers emit normalized provides/consumes
# records; this joins them arithmetically. No language model is involved in deciding whether
# repository A calls repository B - that decision is a string match on a normalized key, so it
# is reproducible and can be wrong in ways a reviewer can check.
#
# The residue is the valuable part. A consumer that matches nothing is either an external
# dependency or a broken integration; a provider nobody calls may be dead code. Neither is
# discoverable from inside one repository.
#
# Writes: <wiki>/graph.json (consumer-facing) and _state/mermaid/<product>.mmd
# Exit: 0 ok, 4 ambiguous edges present and --strict was given.

set -eu
. "$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)/lib/common.sh"

STRICT=0
MAX_NODES=60
MAX_EDGES=120

while [ $# -gt 0 ]; do
  case "$1" in
    --wiki) WIKI_ROOT=$2; export WIKI_ROOT; shift 2 ;;
    --wiki=*) WIKI_ROOT=${1#*=}; export WIKI_ROOT; shift ;;
    --strict) STRICT=1; shift ;;
    --max-nodes) MAX_NODES=$2; shift 2 ;;
    --max-edges) MAX_EDGES=$2; shift 2 ;;
    -h|--help) sed -n '2,22p' "$0"; exit $EX_OK ;;
    *) _die $EX_USAGE "unknown argument: $1" ;;
  esac
done

WIKI=$(_wiki_root)
STATE=$(_state_dir)
IF_DIR="$STATE/interfaces"
[ -d "$IF_DIR" ] || _die $EX_PRECOND "no interface records at $IF_DIR - run the project workers first"
_need jq

PROV=$(_tmp prov); CONS=$(_tmp cons)
cat "$IF_DIR"/*.provides.jsonl 2>/dev/null | jq -s '.' > "$PROV" || printf '[]' > "$PROV"
cat "$IF_DIR"/*.consumes.jsonl 2>/dev/null | jq -s '.' > "$CONS" || printf '[]' > "$CONS"

_info "providers: $(jq length "$PROV")  consumers: $(jq length "$CONS")"

# Project metadata for node labels, taken from whatever project documents exist. A project
# with records but no documents still becomes a node, labelled by its id - dropping it would
# hide a real participant in the graph.
NODES=$(_tmp nodes)
if [ -d "$WIKI/projects" ]; then
  find "$WIKI/projects" -name 'overview.md' -path '*/architecture/*' 2>/dev/null | while IFS= read -r f; do
    id=$(_fm_raw "$f" project); prod=$(_fm_raw "$f" product); fam=$(_fm_raw "$f" family)
    slug=$(printf '%s' "${f#"$WIKI"/projects/}" | cut -d/ -f1)
    [ -n "$id" ] && jq -nc --arg id "$id" --arg label "$slug" --arg product "$prod" --arg family "$fam" \
      '{id: $id, label: $label, product: (if $product == "" then null else $product end),
        family: (if $family == "" then null else $family end)}'
  done | jq -s '.' > "$NODES"
else
  printf '[]' > "$NODES"
fi

# ---------------------------------------------------------------- interface ids
# if.* ids are sha256 over the provider-side match key, and jq has no hash builtin, so the
# hashing happens here and is fed back in as a lookup table. Deriving the id from the
# canonical provider key is what lets two workers, in two repositories, that never
# communicate, arrive at the same identifier for the same endpoint.
KEYMAP=$(_tmp keymap)
jq -L "$LIB_DIR" -r 'include "wikify"; .[] | (keys_for | .[0].key // empty)' "$PROV" \
  | LC_ALL=C sort -u \
  | while IFS= read -r k; do
      [ -n "$k" ] || continue
      printf '%s\t%s\n' "$k" "$(_entity_id if "$k")"
    done \
  | jq -R -s 'split("\n") | map(select(length > 0)) | map(split("\t"))
              | map({key: .[0], value: .[1]}) | from_entries' > "$KEYMAP"

_info "distinct provided interfaces: $(jq 'length' "$KEYMAP")"

# ---------------------------------------------------------------- the join
GRAPH=$(jq -L "$LIB_DIR" -n \
  --slurpfile prov "$PROV" --slurpfile cons "$CONS" --slurpfile nodes "$NODES" \
  --slurpfile keymap "$KEYMAP" \
  --arg generated "$(_now)" --arg version "$WIKIFY_VERSION" '
include "wikify";

($prov[0] // []) as $providers
| ($cons[0] // []) as $consumers
| ($nodes[0] // []) as $declared
| ($keymap[0] // {}) as $ids

| ($providers | map(
    . as $p
    | ($p | keys_for | .[0].key // null) as $k
    | $p + {match_key: $k, iface_id: (if $k == null then null else $ids[$k] end)})) as $prov_ided

| ($prov_ided | provider_index) as $pmap
| ($consumers | join_edges($pmap) | map(. + {iface_id: (if .provider_key then $ids[.provider_key] else null end)})) as $edges

# Every project mentioned anywhere becomes a node, declared or not.
| (($declared | map(.id)) + ($providers | map(.project_id)) + ($consumers | map(.project_id))
   | unique | map(select(. != null))) as $all_ids
| ($declared | map({key: .id, value: .}) | from_entries) as $decl_by_id
| ($all_ids | map($decl_by_id[.] // {id: ., label: ., product: null, family: null})) as $all_nodes

| ($edges | map(select(.status == "matched" or .status == "weak"))) as $real_edges
| ($edges | map(select(.status == "dangling"))) as $dangling
| ($edges | map(select(.status == "ambiguous"))) as $ambiguous
| ($edges | map(select(.status == "generic"))) as $generic
| ($edges | map(select(.status == "opaque"))) as $opaque

# An unclaimed provider is one whose match key no consumer resolved to. Public surfaces are
# excluded: external consumers are invisible to this traversal, so reporting every public
# endpoint as dead code would make the finding class worthless.
| ($real_edges | map(.provider_key) | map(select(. != null)) | unique) as $claimed_keys
| ($prov_ided
   | map(select((.match_key | IN($claimed_keys[])) | not))
   | map(select((.auth // "") != "public"))) as $unclaimed

| {schema: 1,
   generated_at: $generated,
   wikify: $version,
   counts: {projects: ($all_nodes | length),
            provides: ($providers | length),
            consumes: ($consumers | length),
            matched: ($real_edges | map(select(.status == "matched")) | length),
            weak: ($real_edges | map(select(.status == "weak")) | length),
            ambiguous: ($ambiguous | length),
            dangling: ($dangling | length),
            generic: ($generic | length),
            opaque: ($opaque | length),
            unclaimed: ($unclaimed | length)},
   nodes: $all_nodes,
   interfaces: ($prov_ided | map({iface_id, project_id, kind, method, path, auth,
                                  match_key, evidence})),
   edges: $real_edges,
   ambiguous: $ambiguous,
   dangling: $dangling,
   generic: $generic,
   opaque: $opaque,
   unclaimed: ($unclaimed | map({iface_id, project_id, kind, method, path, evidence}))}
')

printf '%s' "$GRAPH" | _write_json "$WIKI/graph.json"

# ---------------------------------------------------------------- mermaid
# Rendered from graph.json by a fixed emitter, never written by a model. One diagram per
# product rather than one for the organization: a 200-node flowchart is not a diagram, it is
# a wall.
mkdir -p "$STATE/mermaid"
printf '%s' "$GRAPH" | jq -r '[.nodes[].product] | map(select(. != null)) | unique | .[]' \
| while IFS= read -r prod; do
  [ -n "$prod" ] || continue
  slug=$(printf '%s' "$prod" | sed 's/^prd\.//')
  printf '%s' "$GRAPH" | jq -L "$LIB_DIR" -r --arg p "$prod" '
    include "wikify";
    ([.nodes[] | select(.product == $p) | .id]) as $ids
    | {nodes: [.nodes[] | select(.product == $p) | {id, label}],
       edges: [.edges[] | select((.from | IN($ids[])) and (.to | IN($ids[])))
               | {from, to, label: (.match_key // ""), status}]}
    | mermaid_flowchart('"$MAX_NODES"'; '"$MAX_EDGES"')' > "$STATE/mermaid/$slug.mmd"
done

printf '%s' "$GRAPH" | jq -r '
  "  matched \(.counts.matched)   weak \(.counts.weak)   ambiguous \(.counts.ambiguous)",
  "  dangling \(.counts.dangling)   unclaimed \(.counts.unclaimed)   generic \(.counts.generic)   opaque \(.counts.opaque)"' >&2

AMB=$(printf '%s' "$GRAPH" | jq '.counts.ambiguous')
if [ "$STRICT" = "1" ] && [ "$AMB" -gt 0 ]; then
  _err "$AMB ambiguous edges; resolve them in _state/taxonomy.json or drop --strict"
  exit $EX_FINDINGS
fi
exit $EX_OK
