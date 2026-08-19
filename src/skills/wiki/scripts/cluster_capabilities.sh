#!/bin/sh
# cluster_capabilities.sh - resolve capability records from many repositories into one set.
#
# Usage:
#   cluster_capabilities.sh [--wiki DIR] [--mode interactive|auto] [--merge-threshold N]
#
# The problem this solves is naming. A storefront calls it "checkout", the service behind it
# calls it "place order", a mobile client calls it "buy" - three records, one capability, and
# no string comparison will ever reconcile them. Asking a model to reconcile names across
# hundreds of repositories is exactly the unfalsifiable inference the wiki contract forbids.
#
# So the clustering ignores names entirely and unions on interfaces. if.* ids are content
# addressed from the provider-side match key, so a consumer and a provider of the same endpoint
# reference the identical id, and a connected component over shared interface ids is a
# capability - computed, reproducible, and checkable by a reviewer.
#
# Writes: _state/capabilities.json
# Exit: 0 ok, 4 unresolved weak merges in --mode auto with a threshold that rejects them.

set -eu
. "$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)/lib/common.sh"

MODE=interactive
THRESHOLD=2

while [ $# -gt 0 ]; do
  case "$1" in
    --wiki) WIKI_ROOT=$2; export WIKI_ROOT; shift 2 ;;
    --wiki=*) WIKI_ROOT=${1#*=}; export WIKI_ROOT; shift ;;
    --mode) MODE=$2; shift 2 ;;
    --merge-threshold) THRESHOLD=$2; shift 2 ;;
    -h|--help) sed -n '2,22p' "$0"; exit $EX_OK ;;
    *) _die $EX_USAGE "unknown argument: $1" ;;
  esac
done

WIKI=$(_wiki_root)
STATE=$(_state_dir)
ENT="$STATE/entities"
_need jq
[ -f "$WIKI/graph.json" ] || _die $EX_PRECOND "no graph.json - run join_interfaces.sh first"

RECS=$(_tmp caps)
cat "$ENT"/*.capabilities.jsonl 2>/dev/null | jq -s '.' > "$RECS" || printf '[]' > "$RECS"
COUNT=$(jq length "$RECS")
_info "capability records: $COUNT"
[ "$COUNT" -gt 0 ] || { _warn "no capability records found in $ENT"; printf '{"schema":1,"clusters":[]}\n' | _write_json "$STATE/capabilities.json"; exit $EX_OK; }

# Interfaces reached only through a weak edge are tracked separately. Merging two capability
# clusters on the strength of a cost-3 tail match would assert that two things are the same
# thing, which is a worse error than leaving them apart: an over-merged capability map claims
# coverage that does not exist.
WEAK=$(jq -c '[.edges[] | select(.status == "weak") | .iface_id] | unique' "$WIKI/graph.json")

CLUSTERS=$(jq -L "$LIB_DIR" -s --argjson weak "$WEAK" --arg now "$(_now)" '
include "wikify";
.[0] as $recs
| ($recs | capability_clusters) as $groups
| {schema: 1,
   generated_at: $now,
   counts: {records: ($recs | length),
            clusters: ($groups | length),
            multi_project: ($groups | map(select((.projects | length) > 1)) | length),
            held_by_single_record: ($groups | map(select((. | bridge_members | length) > 0)) | length),
            single_project: ($groups | map(select((.projects | length) == 1)) | length)},
   clusters: ($groups | map(
     . as $g
     # The display name comes from the member a user would recognize: a ui surface first,
     # then the highest confidence, then alphabetical so the choice is deterministic.
     | ($g.members
        | sort_by([(if .surface == "ui" then 0 else 1 end),
                   (if .confidence == "high" then 0 elif .confidence == "medium" then 1 else 2 end),
                   (.name // "")])) as $ranked
     | ($g.interfaces | map(select(. as $i | $weak | index($i))) | length) as $weak_ifs
     | ($g | bridge_members) as $bridges
     | {interfaces: $g.interfaces,
        projects: $g.projects,
        name: ($ranked[0].name // "unnamed capability"),
        aliases: ([$g.members[].name] | map(select(. != null)) | unique),
        actor: ($ranked[0].actor // null),
        verb: ($ranked[0].verb // null),
        object: ($ranked[0].object // null),
        surfaces: ([$g.members[].surface] | map(select(. != null)) | unique),
        members: ($g.members | map({project_id, name, surface, evidence})),
        weak_only: ($weak_ifs > 0 and $weak_ifs == ($g.interfaces | length)),
        bridges: $bridges,
        needs_review: (($bridges | length) > 0),
        scope: (if ($g.projects | length) > 1 then "multi-project" else "single-project" end)})
     | sort_by(.name))}
' "$RECS")

# cap.* ids: sha256 over the sorted interface id set, so the same capability found again in a
# later run - even by different workers, even after a repository rename - gets the same id.
# A capability with no interfaces cannot cluster and is keyed on its project and job instead.
IDMAP=$(_tmp idmap)
printf '%s' "$CLUSTERS" | jq -r '.clusters[] | (.interfaces | join("|")) + "\t" + (.projects[0]) + "\t" + ((.verb // "") + "." + (.object // .name))' \
| while IFS="$(printf '\t')" read -r ifs proj job; do
    if [ -n "$ifs" ]; then key="$ifs"; else key="$proj|$job"; fi
    printf '%s\n' "$(_entity_id cap "$key")"
  done | jq -R -s 'split("\n") | map(select(length > 0))' > "$IDMAP"

RESULT=$(printf '%s' "$CLUSTERS" | jq --slurpfile ids "$IDMAP" '
  ($ids[0] // []) as $i
  | .clusters = [range(0; .clusters | length) as $n | .clusters[$n] + {cap_id: $i[$n]}]')

printf '%s' "$RESULT" | _write_json "$STATE/capabilities.json"

printf '%s' "$RESULT" | jq -r '
  "  clusters \(.counts.clusters)   spanning multiple projects \(.counts.multi_project)   single project \(.counts.single_project)",
  (.clusters[] | select(.scope == "multi-project")
   | "    \(.cap_id)  \(.name)  <- \(.projects | join(", "))\(if (.aliases | length) > 1 then "   (also called: " + ((.aliases - [.name]) | join(", ")) + ")" else "" end)")' >&2

# A cluster that falls apart without one record is a merge nobody has confirmed. Interactive
# runs ask; auto runs record it as an open question rather than presenting a guess as fact.
BRIDGED=$(printf '%s' "$RESULT" | jq '[.clusters[] | select(.needs_review)] | length')
if [ "$BRIDGED" -gt 0 ]; then
  _warn "$BRIDGED capability clusters are held together by a single record:"
  printf '%s' "$RESULT" | jq -r '.clusters[] | select(.needs_review)
    | "    \(.name): joined only via \"\(.bridges[0].name)\" in \(.bridges[0].project_id) - without it this splits into \(.bridges[0].splits_into) capabilities"' >&2
  _warn "review these before publishing; an over-merged capability claims coverage that does not exist"
fi

WEAK_ONLY=$(printf '%s' "$RESULT" | jq '[.clusters[] | select(.weak_only)] | length')
if [ "$WEAK_ONLY" -gt 0 ]; then
  _warn "$WEAK_ONLY clusters are joined only through weak interface matches"
  if [ "$MODE" = "auto" ] && [ "$WEAK_ONLY" -gt "$THRESHOLD" ]; then
    _err "in auto mode these must be reviewed; they are recorded in _state/capabilities.json as weak_only"
    exit $EX_FINDINGS
  fi
fi
exit $EX_OK
