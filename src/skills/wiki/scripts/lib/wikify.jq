# wikify.jq - the algorithmic core, as a jq module.
#
# Used as:  jq -L <this dir> 'include "wikify"; <filter>'
#
# Everything here is pure: no side effects, no shelling out. That matters because these are
# the functions whose correctness the whole wiki rests on, and pure functions can be tested
# with a literal input and an expected output.

# ---------------------------------------------------------------- string normalization

# decamel - insert an underscore at every lower-to-upper boundary.
# OrderCreated -> Order_Created
def decamel: gsub("(?<a>[a-z0-9])(?<b>[A-Z])"; "\(.a)_\(.b)");

# npath - normalize an HTTP or gRPC path into a comparable form.
#
# The order of these steps is load-bearing. Scheme and host go first, because a host may
# contain digits that the numeric-id rule would otherwise rewrite. Environment templates go
# before parameter collapsing, because ${USER_ID} would otherwise survive as a literal segment.
def npath:
    ascii_downcase
  | gsub("^[a-z][a-z0-9+.-]*://[^/]+"; "")            # scheme://host
  | gsub("\\$\\{[^}]*\\}"; "")                        # ${BASE_URL}
  | gsub("\\$[a-z_][a-z0-9_]*"; "")                   # $BASE_URL
  | gsub("\\{\\{[^}]*\\}\\}"; "")                     # {{template}}
  | gsub("\\{[^}/]*\\}"; "{p}")                       # {id}
  | gsub("<[^>/]*>"; "{p}")                           # <id>
  | gsub("%[sdv]"; "{p}")                             # printf-style
  | gsub("/:[^/]+"; "/{p}")                           # /:id
  | gsub("/[0-9]+(?=/|$)"; "/{p}")                    # hardcoded numeric id
  | gsub("/+"; "/")
  | sub("/$"; "")
  ;

# segs - path as a list of non-empty normalized segments.
def segs: (.path // "" | npath) | ltrimstr("/") | split("/") | map(select(length > 0));

# toks - normalize a topic, queue, table or package name into dotted tokens.
#
# Version and noise tokens are dropped so that OrderCreated.v2, order_created,
# ORDER-CREATED-V2 and OrderCreatedEvent all collapse to order.created. Without this, the
# same event under four naming conventions produces four unrelated interfaces.
def toks:
    (. // "")
  | decamel
  | ascii_downcase
  | gsub("[^a-z0-9]+"; " ")
  | split(" ")
  | map(select(length > 0))
  | map(select(test("^v[0-9]+$") | not))
  | map(select(IN("event", "events", "topic", "queue", "msg", "message") | not))
  ;

# ---------------------------------------------------------------- the suffix ladder

# keys_for - candidate match keys for one interface record, most specific first.
#
# Tier 0 is the full key; each subsequent tier drops one leading segment or token. A match's
# cost is provider_tier + consumer_tier, so an exact match costs 0 and a gateway prefix on one
# side costs 1. This is what absorbs /api prefixes and version bumps without anyone
# maintaining an alias table.
def keys_for:
  . as $r
  | if ($r.kind == "http" or $r.kind == "grpc") then
      (($r.method // "-") | ascii_downcase) as $m
      | ($r | segs) as $s
      | [ range(0; ($s | length)) as $i
          | {tier: $i, key: ($r.kind + "|" + $m + "|/" + ($s[$i:] | join("/")))} ]
    else
      (($r.path // $r.name // "") | toks) as $t
      | [ range(0; ($t | length)) as $i
          | {tier: $i, key: ($r.kind + "|" + ($t[$i:] | join(".")))} ]
    end
  ;

# Operational endpoints every service exposes. They carry no integration meaning, and left in
# the index they match every service against every other service.
def operational_names:
  ["health", "healthz", "healthcheck", "livez", "liveness", "readyz", "readiness",
   "metrics", "ping", "status", "version", "info", "ready", "alive", "debug",
   "favicon.ico", "robots.txt", "openapi.json", "swagger"];

# specific_enough - reject keys too generic to be evidence of anything.
#
# A plain segment count is the obvious rule and it is wrong: it drops POST /charges, a real
# business route, for the same reason it drops GET /health. What actually makes a key useless
# is that its name is operational or that it carries no name at all - so the test is on the
# names, after discarding parameter and version segments.
#
# Short-but-real keys are safe here because they are not the last line of defence: a key that
# matches providers in two projects is reported as ambiguous rather than silently resolved,
# and any match at cost 3 or above is marked weak and barred from supporting a claim.
def significant_tokens:
  (.key | split("|") | last) as $tail
  | (if (.key | startswith("http|") or startswith("grpc|"))
     then ($tail | split("/"))
     else ($tail | split(".")) end)
  | map(select(length > 0))
  | map(select(. != "{p}"))
  | map(select(test("^v[0-9]+$") | not))
  ;

def specific_enough:
  significant_tokens as $t
  | ($t | length) > 0
    and (($t | length) > 1 or ($t[0] | IN(operational_names[]) | not))
  ;

# provider_index - build the lookup from provider records to candidate keys.
def provider_index:
  [ .[] | . as $p | ($p | keys_for)[] | select(specific_enough) | {key, tier, prov: $p} ]
  | reduce .[] as $e ({}; .[$e.key] += [$e])
  ;

# match_cost_confidence - cost to a confidence label. Anything at cost 3 or above is a
# coincidental tail match as often as a real one, so it is marked weak and barred from
# supporting a product claim.
def match_cost_confidence:
  if . == 0 then "high" elif . <= 2 then "medium" else "low" end;

# join_edges - match consumer records against a provider index.
#
# $pmap is the provider index. Returns one record per consumer: matched, ambiguous, weak or
# dangling. Nothing is dropped - a consumer the system cannot resolve is a finding, and
# hiding it would make coverage look better than it is.
def join_edges($pmap):
  [ .[]
    | . as $c
    | ( [ ($c | keys_for)[] | select(specific_enough) ] ) as $ckeys
    | ( [ $ckeys[] | . as $ck
          | ($pmap[$ck.key] // [])[]
          | {p: .prov, cost: (.tier + $ck.tier), key: $ck.key} ]
        | sort_by(.cost) ) as $hits
    | if ($hits | length) == 0 then
        # A consumer with no eligible keys is an operational call - a health probe, a metrics
        # scrape. Reporting it as dangling would file every liveness check in the organization
        # as a broken integration, and the finding class would become noise reviewers ignore.
        {edge_id: $c.edge_id, from: $c.project_id, to: null,
         status: (if ($c.status == "opaque") then "opaque"
                  elif (($ckeys | length) == 0) then "generic"
                  else "dangling" end),
         raw: $c.path, kind: $c.kind, evidence: $c.evidence}
      else
        ($hits[0].cost) as $best
        | ([$hits[] | select(.cost == $best)] | unique_by(.p.project_id)) as $tied
        | if ($tied | length) > 1 then
            {edge_id: $c.edge_id, from: $c.project_id, to: null, status: "ambiguous",
             cost: $best, candidates: [$tied[] | .p.project_id],
             match_key: $hits[0].key, kind: $c.kind, evidence: $c.evidence}
          else
            # provider_key is the provider's own tier-0 key, which is not necessarily the key
            # the match happened on: a consumer may have matched a lower tier of the provider's
            # ladder. Recording only the matched key makes an endpoint look unclaimed even
            # though something calls it, because the claimed-key set would never contain the
            # provider's canonical form.
            ($hits[0].p | keys_for | .[0].key) as $pk
            | {edge_id: $c.edge_id, from: $c.project_id, to: $hits[0].p.project_id,
               match_key: $hits[0].key, provider_key: $pk, cost: $best,
               status: (if $best >= 3 then "weak" else "matched" end),
               confidence: ($best | match_cost_confidence),
               kind: $c.kind, evidence: $c.evidence}
          end
      end ]
  ;

# ---------------------------------------------------------------- glob compilation

# g2re - compile a glob into a regex.
#
# Written as a character-wise reduce rather than chained gsub calls. Chained gsubs corrupt
# each other: the regex fragment emitted by an earlier substitution is re-scanned by a later
# one, so "**/" produces a pattern containing "[^/]*" which the single-star rule then rewrites
# again. The reduce consumes each character exactly once.
def g2re:
  . as $g
  | ($g | explode | map([.] | implode)) as $ch
  | reduce range(0; $ch | length) as $i ({out: "", skip: 0};
      if .skip > 0 then .skip -= 1
      elif $ch[$i] == "*" and $ch[$i + 1] == "*" and $ch[$i + 2] == "/" then
        .out += "(?:[^/]+/)*" | .skip = 2
      elif $ch[$i] == "*" and $ch[$i + 1] == "*" then
        .out += ".*" | .skip = 1
      elif $ch[$i] == "*" then .out += "[^/]*"
      elif $ch[$i] == "?" then .out += "[^/]"
      elif ($ch[$i] | test("[A-Za-z0-9_/-]")) then .out += $ch[$i]
      else .out += ("\\" + $ch[$i])
      end)
  | "^" + .out + "$"
  ;

# globs_match($globs) - true when the input path matches any glob.
def globs_match($globs): . as $p | any($globs[]; . as $g | $p | test($g | g2re));

# ---------------------------------------------------------------- closure walk

# closure_terminals - resolve one claim to the set of terminals its support chains reach.
#
# $db maps doc-id to {layer, evidence, claims}. Returns a list of terminal labels:
#   "code"       supported by a code evidence record
#   "human"      supported by a human attestation
#   "framing"    the claim asserts no fact and is exempt
#   "unsupported" a claim with empty support and no framing marker
#   "dangling"   support names a document or label that does not exist
#   "cycle"      the support graph loops
#
# The $seen guard is required, not defensive: a product document citing a project document
# that was regenerated to cite back would otherwise recurse forever.
def closure_terminals($db; $doc; $tok; $seen):
  ($doc + "#" + $tok) as $node
  | if ($seen | index($node)) then ["cycle"]
    elif ($tok | startswith("E")) or ($tok | startswith("H")) then
      [ $db[$doc].evidence[$tok].class // "dangling" ]
    else
      ($db[$doc].claims[$tok]) as $c
      | if $c == null then ["dangling"]
        elif ($c.kind == "framing") then ["framing"]
        elif (($c.support // []) | length) == 0 then ["unsupported"]
        else [ $c.support[]
               | if test("#") then
                   (split("#")) as $p
                   | closure_terminals($db; $p[0]; $p[1]; $seen + [$node])
                 else
                   closure_terminals($db; $doc; .; $seen + [$node])
                 end ]
             | flatten
        end
    end
  ;

# closure_report - every claim in the database with its terminals and a verdict.
def closure_report:
  . as $db
  | [ $db | to_entries[]
      | .key as $d
      | (.value.claims // {}) | to_entries[]
      | { node: ($d + "#" + .key),
          doc: $d,
          altitude: ($db[$d].altitude // "unknown"),
          terminals: (closure_terminals($db; $d; .key; []) | unique) } ]
  | map(. + {ok: ((.terminals | any(IN("unsupported", "dangling", "cycle"))) | not)})
  ;

# computed_confidence - derive a document's confidence from its claim terminals.
# Authored confidence would be an opinion; this is a measurement.
def computed_confidence($terminals; $codegen_risk; $has_weak):
  if $codegen_risk or $has_weak then "low"
  elif ($terminals | any(. == "human")) then "medium"
  elif ($terminals | all(IN("code", "framing"))) then "high"
  else "medium"
  end;

# ---------------------------------------------------------------- mermaid

# mmid - sanitize a string into a safe Mermaid node identifier.
#
# Three real parse failures are handled: non-alphanumerics, identifiers starting with a digit,
# and Mermaid's reserved words. "end" as a node id is the classic one - it silently terminates
# the enclosing subgraph and the diagram renders as something else entirely.
def mmid:
    gsub("[^A-Za-z0-9]"; "_")
  | if test("^[0-9]") then "n_" + . else . end
  | if (ascii_downcase | IN("end", "graph", "subgraph", "class", "click", "style",
                            "linkstyle", "classdef", "direction", "flowchart"))
    then . + "_n" else . end
  ;

# mmlab - sanitize a label. Brackets, braces, pipes and quotes all terminate a node
# declaration early; truncation keeps one long label from making a diagram unreadable.
def mmlab:
    (. // "")
  | gsub("\\{p\\}"; ":id")                            # keep parameters readable before braces go
  | gsub("\\|"; " ")                                  # the key separator, not a table pipe
  | gsub("[\"\\[\\]{}()<>;#]"; " ")
  | gsub("  +"; " ")
  | .[0:60]
  | ltrimstr(" ") | rtrimstr(" ")
  ;

# mermaid_flowchart($max_nodes; $max_edges) - render nodes and edges deterministically.
#
# Input: {nodes: [{id, label}], edges: [{from, to, label, status}]}
# Sorted and deduplicated so that a run with no changes produces a byte-identical diagram -
# otherwise every re-run shows a diff and reviewers stop reading them.
def mermaid_flowchart($max_nodes; $max_edges):
  (.nodes | unique_by(.id) | sort_by(.id)) as $n
  | (.edges | unique_by([.from, .to, .label]) | sort_by([.from, .to, .label])) as $e
  | ($n | length) as $nc | ($e | length) as $ec
  | [ "flowchart LR" ]
    + (if $nc > $max_nodes then ["  %% TRUNCATED: \($nc) nodes, showing \($max_nodes). Full graph in graph.json"] else [] end)
    + (if $ec > $max_edges then ["  %% TRUNCATED: \($ec) edges, showing \($max_edges). Full graph in graph.json"] else [] end)
    + [ $n[0:$max_nodes][] | "  \(.id | mmid)[\"\(.label | mmlab)\"]" ]
    + [ $e[0:$max_edges][]
        | . as $x
        | ($x.label // "" | mmlab) as $l
        | (if $x.status == "weak" then "-.->" else "-->" end) as $arrow
        | if ($l | length) > 0
          then "  \($x.from | mmid) \($arrow)|\($l)| \($x.to | mmid)"
          else "  \($x.from | mmid) \($arrow) \($x.to | mmid)" end ]
  | join("\n")
  ;

# ---------------------------------------------------------------- capability clustering

# capability_clusters - group capability records into connected components over the
# interfaces they reference.
#
# Names cannot be the key: a web app calls it "checkout", the service behind it calls it
# "place order", a mobile client calls it "buy". But if.* ids are content-addressed from the
# provider-side match key, so a consumer and a provider of the same endpoint reference the
# identical id. Union over shared interface ids therefore joins capabilities across
# repositories without any coordination between the workers that found them.
#
# Records with no interfaces cannot cluster and stay project-scoped. That is the correct
# answer, not a limitation: a batch job with no external contract genuinely is single-project.
def capability_clusters:
  . as $recs
  | reduce range(0; $recs | length) as $i ({groups: [], assigned: {}};
      . as $st
      | ($recs[$i].interfaces // []) as $ifs
      | if ($ifs | length) == 0 then
          .groups += [[$i]]
        else
          # indices of existing groups sharing any interface with this record
          ([ range(0; $st.groups | length) as $g
             | select( any($st.groups[$g][]; ($recs[.].interfaces // []) | any(IN($ifs[]))) )
             | $g ] | unique) as $hit
          | if ($hit | length) == 0 then .groups += [[$i]]
            else
              # merge every touched group plus this record into one
              ([ $hit[] as $g | $st.groups[$g][] ] + [$i] | unique) as $merged
              | .groups = ([ range(0; $st.groups | length)
                             | select(IN($hit[]) | not)
                             | $st.groups[.] ] + [$merged])
            end
        end)
  | .groups
  | map(  . as $idx
        | ([ $idx[] | $recs[.].interfaces // [] ] | flatten | unique | sort) as $ifs
        | { members: [ $idx[] | $recs[.] ],
            interfaces: $ifs,
            projects: ([ $idx[] | $recs[.].project_id ] | unique | sort) } )
  ;

# bridge_members - members whose removal would split the cluster into separate capabilities.
#
# Connected components merge transitively, and that is the algorithm's one sharp edge: a
# single record that references two unrelated endpoints silently collapses two distinct
# capabilities into one. Over-merging is the worse error, because the resulting capability map
# claims coverage that does not exist and nothing downstream can tell.
#
# Rather than guess a threshold on interface count - a capability legitimately can span three
# endpoints - this identifies the records the merge actually depends on. Removing each member
# in turn and re-clustering the rest is exact, and clusters are small enough that the cost is
# irrelevant. A cluster held together by one record is reported, not silently accepted.
def bridge_members:
  . as $cluster
  | ($cluster.members) as $ms
  | if ($ms | length) < 3 then []
    else
      [ range(0; $ms | length) as $i
        | ([ $ms[range(0; $ms | length)] ] | del(.[$i])) as $rest
        | ($rest | capability_clusters | length) as $parts
        | select($parts > 1)
        | {index: $i, name: ($ms[$i].name // "unnamed"),
           project_id: $ms[$i].project_id,
           interfaces: ($ms[$i].interfaces // []),
           splits_into: $parts} ]
    end
  ;

# ---------------------------------------------------------------- signal expressions

# The gating grammar for catalog.json "when" clauses, deliberately tiny:
#
#   expr  := term (" or " term)*
#   term  := factor (" and " factor)*
#   factor:= ["not "] field | field " > " number | field " == " json-literal
#
# No parentheses, no arbitrary nesting. A larger grammar would need a real parser, and the
# catalog would become a place where unreviewable logic accumulates. Anything that cannot be
# said in this grammar belongs in a script, where it can be read and tested.

def when_fields:
  if . == null then []
  else [ splits(" or | and ") ]
       | map(ltrimstr("not ") | split(">")[0] | split("==")[0] | ltrimstr(" ") | rtrimstr(" "))
       | map(select(test("^[a-z_]+(\\.[a-z_]+)*$")))
       | unique
  end;

def _when_factor($sig):
  . as $t
  | ($t | startswith("not ")) as $neg
  | ($t | ltrimstr("not ")) as $body
  | ( if ($body | test("[^=><]>[^=]") or ($body | test(" > "))) then
        ($body | split(">") | map(ltrimstr(" ") | rtrimstr(" "))) as $p
        | ((($sig | getpath($p[0] | split("."))) // 0) > ($p[1] | tonumber))
      elif ($body | test("==")) then
        ($body | split("==") | map(ltrimstr(" ") | rtrimstr(" "))) as $p
        | ((($sig | getpath($p[0] | split("."))) // null) == ($p[1] | (try fromjson catch .)))
      else
        ((($sig | getpath($body | split("."))) // false) == true)
      end ) as $v
  | if $neg then ($v | not) else $v end;

def eval_when($sig):
  if . == null or . == "" then true
  else
    [ split(" or ")[]
      | [ split(" and ")[] | ltrimstr(" ") | rtrimstr(" ") | _when_factor($sig) ]
      | all ]
    | any
  end;
