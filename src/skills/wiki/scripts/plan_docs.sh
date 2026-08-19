#!/bin/sh
# plan_docs.sh - decide which documents to write, and record why.
#
# Usage:
#   plan_docs.sh [--wiki DIR] [--taxonomy FILE] [--json]
#
# Produces the doc contract: for every project, which core documents apply and which extended
# ones the detected signals justify - with the triggering signal recorded next to each, so a
# reviewer can see why a document exists and, more usefully, why one does not.
#
# This is the review gate. Freezing the plan before generation is also what keeps a long run
# coherent: each worker is handed one plan entry and its own recon slice, so nothing depends
# on what the orchestrator still remembers twenty repositories later.
#
# Writes _state/plan.json
# Exit: 0 ok, 2 a catalog gate references an unknown signal, 3 missing inputs.

set -eu
. "$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)/lib/common.sh"

TAXONOMY=""
JSON_ONLY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --wiki) WIKI_ROOT=$2; export WIKI_ROOT; shift 2 ;;
    --wiki=*) WIKI_ROOT=${1#*=}; export WIKI_ROOT; shift ;;
    --taxonomy) TAXONOMY=$2; shift 2 ;;
    --json) JSON_ONLY=1; shift ;;
    -h|--help) sed -n '2,20p' "$0"; exit $EX_OK ;;
    *) _die $EX_USAGE "unknown argument: $1" ;;
  esac
done

STATE=$(_state_dir)
INV="$STATE/inventory.json"
CATALOG="$SKILL_DIR/catalog.json"
[ -f "$INV" ] || _die $EX_PRECOND "no inventory - run enumerate_repos.sh"
[ -f "$CATALOG" ] || _die $EX_PRECOND "no catalog at $CATALOG"
[ -n "$TAXONOMY" ] || TAXONOMY="$STATE/taxonomy.json"
[ -f "$TAXONOMY" ] || printf '{"schema":1,"products":{},"families":{}}' | _write_json "$TAXONOMY"
_need jq

RECON=$(_tmp recon)
cat "$STATE/recon"/*.json 2>/dev/null | jq -s '.' > "$RECON" || printf '[]' > "$RECON"
[ "$(jq length "$RECON")" -gt 0 ] || _die $EX_PRECOND "no recon output - run recon.sh"

# A gate that references a signal recon never sets is silently always-false, which reads as
# "this project has no data model" rather than "this rule has a typo". Validate first.
BAD=$(jq -L "$LIB_DIR" -r '
  include "wikify";
  (.signals.boolean + .signals.counts + ["repo_type"]) as $proj_known
  | (.product_signals.counts) as $prod_known
  | [ (.project[] | select(.when != null) | . as $d | (.when | when_fields)[]
        | select(IN($proj_known[]) | not) | "project/\($d.doc_kind): unknown signal \(.)"),
      (.product[] | select(.when != null) | . as $d | (.when | when_fields)[]
        | select(IN($prod_known[]) | not) | "product/\($d.doc_kind): unknown signal \(.)") ]
  | .[]' "$CATALOG")
if [ -n "$BAD" ]; then
  printf '%s\n' "$BAD" >&2
  _die $EX_USAGE "catalog.json references signals recon never sets; fix the gate or add the signal"
fi

PLAN=$(jq -L "$LIB_DIR" -n \
  --slurpfile inv "$INV" --slurpfile recon "$RECON" \
  --slurpfile cat "$CATALOG" --slurpfile tax "$TAXONOMY" \
  --arg now "$(_now)" --arg version "$WIKIFY_VERSION" '
include "wikify";

($inv[0].repos // []) as $repos
| ($recon[0] // []) as $recons
| ($cat[0]) as $catalog
| ($tax[0] // {}) as $taxonomy
| ($recons | map({key: .project_id, value: .}) | from_entries) as $byid

| [ $repos[]
    | . as $r
    | ($byid[$r.project_id] // {signals: {}, counts: {}, repo_type: "generic"}) as $rc
    # Product assignment comes from the curated taxonomy. Nothing is inferred here: a product
    # boundary guessed from code is exactly the unfalsifiable claim the contract forbids, so an
    # unassigned project is reported as unassigned rather than filed somewhere plausible.
    | ($taxonomy.products[$r.project_id] // null) as $product
    | ($taxonomy.families[$r.project_id] // null) as $family
    | { project_id: $r.project_id,
        slug: $r.slug,
        full_name: $r.full_name,
        provider: $r.provider,
        clone_url: $r.clone_url,
        default_branch: $r.default_branch,
        repo_type: ($rc.repo_type // "generic"),
        product: $product,
        family: $family,
        recon_failed: ($rc.failed // false),
        truncated: ($rc.truncated // false),
        docs: [ $catalog.project[]
                | . as $d
                | ($d.when | eval_when($rc)) as $applies
                | select($d.tier == "core" or $applies)
                | { doc_kind: $d.doc_kind,
                    id: ($r.project_id + "." + (if ($d.path | startswith("architecture/")) then "arch" else "prod" end) + "." + ($d.path | split("/") | last | rtrimstr(".md"))),
                    path: ("projects/" + $r.slug + "/" + $d.path),
                    template: $d.template,
                    tier: $d.tier,
                    reason: (if $d.tier == "core" then "core" else "signal: " + $d.when end),
                    emits: ($d.emits // []),
                    source_globs: ($d.source_globs // ["**"]),
                    evidence_budget: ($d.evidence_budget // {max_files: 25, max_bytes: 120000}) } ] } ] as $projects

| ($projects | map(.product) | map(select(. != null)) | unique) as $products

| { schema: 1, generated_at: $now, wikify: $version,
    versions: {catalog: $catalog.schema,
               templates: ([$catalog.project[].template] | unique)},
    counts: {
      repos: ($repos | length),
      projects_planned: ($projects | map(select(.recon_failed | not)) | length),
      projects_failed_recon: ($projects | map(select(.recon_failed)) | length),
      projects_unassigned: ($projects | map(select(.product == null)) | length),
      products: ($products | length),
      project_docs: ($projects | map(.docs | length) | add // 0),
      core_docs: ($projects | map(.docs | map(select(.tier == "core")) | length) | add // 0),
      extended_docs: ($projects | map(.docs | map(select(.tier == "extended")) | length) | add // 0),
      truncated_trees: ($projects | map(select(.truncated)) | length)
    },
    projects: $projects,
    products: [ $products[] as $p
                | { product: $p,
                    projects: [$projects[] | select(.product == $p) | .project_id],
                    docs: [ $catalog.product[]
                            | {doc_kind: .doc_kind,
                               id: ($p + "." + (.path | rtrimstr(".md"))),
                               path: ("products/" + ($p | ltrimstr("prd.")) + "/" + .path),
                               template: .template, tier: .tier,
                               produced_by: .produced_by,
                               derives_from_kinds: (.derives_from_kinds // [])} ] } ] }

# A rough cost signal so the reviewer approving this plan knows its size. Deliberately a plain
# multiplier rather than a precise model: the useful distinction is between a run costing tens
# of thousands of tokens and one costing millions, and precision beyond that is false comfort.
| .counts.est_tokens = ((.counts.project_docs * 9000) + (.counts.products * 4 * 6000))
')

printf '%s' "$PLAN" | _write_json "$STATE/plan.json"

if [ "$JSON_ONLY" = "1" ]; then printf '%s\n' "$PLAN"; exit $EX_OK; fi

printf '%s' "$PLAN" | jq -r '
  "",
  "  Doc plan  (review before generation)",
  "",
  "    repositories        \(.counts.repos)",
  "    projects planned    \(.counts.projects_planned)\(if .counts.projects_failed_recon > 0 then "   (\(.counts.projects_failed_recon) failed recon and are excluded)" else "" end)",
  "    unassigned          \(.counts.projects_unassigned)\(if .counts.projects_unassigned > 0 then "   <- no product; they will not appear in any capability map" else "" end)",
  "    products            \(.counts.products)",
  "    project documents   \(.counts.project_docs)  (\(.counts.core_docs) core, \(.counts.extended_docs) signal-gated)",
  "    truncated trees     \(.counts.truncated_trees)\(if .counts.truncated_trees > 0 then "   <- coverage for these is a lower bound" else "" end)",
  "    rough cost          ~\((.counts.est_tokens / 1000) | floor)k tokens",
  "",
  "  Per project:",
  (.projects[] | "    \(.slug)  [\(.repo_type)]  \(.docs | length) docs  -> \(.product // "UNASSIGNED")"),
  ""' >&2

exit $EX_OK
