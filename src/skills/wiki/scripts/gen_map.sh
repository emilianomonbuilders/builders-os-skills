#!/bin/sh
# gen_map.sh - build map.md and index.json from the wiki on disk.
#
# Usage:
#   gen_map.sh [--wiki DIR] [--check]
#
# map.md is the entrypoint for every agent that will ever read this wiki, and its promise is
# that it lists every file. So the filesystem is the authority here, not any index: this walks
# find(1) and left-joins frontmatter onto the result. An index-driven walk can only ever
# describe the files it already knows about, which is exactly the wrong failure mode - a file
# nobody indexed is precisely the file a reader needs to be told exists.
#
# The count assertion at the end is the teeth. If rows and files disagree the script fails
# rather than emitting a map that quietly under-reports.
#
# --check verifies coverage without writing.
# Exit: 0 ok, 1 coverage assertion failed.

set -eu
. "$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)/lib/common.sh"

CHECK_ONLY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --wiki) WIKI_ROOT=$2; export WIKI_ROOT; shift 2 ;;
    --wiki=*) WIKI_ROOT=${1#*=}; export WIKI_ROOT; shift ;;
    --check) CHECK_ONLY=1; shift ;;
    -h|--help) sed -n '2,20p' "$0"; exit $EX_OK ;;
    *) _die $EX_USAGE "unknown argument: $1" ;;
  esac
done

WIKI=$(_wiki_root)
[ -d "$WIKI" ] || _die $EX_USAGE "no such wiki directory: $WIKI"

_need jq
_need awk

ROWS=$(_tmp rows); : > "$ROWS"

# _describe FILE - a one-line description, in descending order of authority.
#
# The fallback chain exists because a wiki legitimately contains files that carry no
# frontmatter: a hand-written note, an image, a .gitkeep. Those still need a row, because a
# reader who cannot see them cannot ask about them. What they must not do is masquerade as
# documented - hence the needs_description flag rather than a plausible-sounding invention.
_describe() {
  _f=$1
  _s=$(_fm_raw "$_f" summary 2>/dev/null || true)
  if [ -n "$_s" ]; then printf '%s' "$_s"; return; fi
  case "$_f" in
    *.md)
      _h=$(grep -m1 '^# ' "$_f" 2>/dev/null | sed 's/^# *//' || true)
      if [ -n "$_h" ]; then printf '%s' "$_h"; return; fi
      _p=$(awk 'NF && $0 !~ /^[-#`|>]/ { print; exit }' "$_f" 2>/dev/null || true)
      if [ -n "$_p" ]; then printf '%.160s' "$_p"; return; fi
      ;;
    *.json)
      _c=$(jq -r '._comment // empty' "$_f" 2>/dev/null | head -1 || true)
      if [ -n "$_c" ]; then printf '%.160s' "$_c"; return; fi
      ;;
  esac
  printf ''
}

# Walk every regular file. -print0 is not portable to all find implementations, and wiki paths
# are generator-controlled, so a newline-delimited walk is safe here; a path containing a
# newline is rejected rather than silently mangled.
find "$WIKI" -type f ! -path '*/.git/*' | LC_ALL=C sort | while IFS= read -r f; do
  rel=${f#"$WIKI"/}
  # A path containing a newline is already split by read, so the fragment will not resolve to
  # a file; the same test also catches a file deleted while the walk was in progress. Either
  # way the map would be wrong, so stop rather than emit a row that does not describe reality.
  [ -f "$f" ] || _die $EX_INTERNAL "cannot read path (newline in filename, or removed mid-run): $rel"

  fm='{}'
  case "$rel" in
    *.md) fm=$(_fm_json "$f" 2>/dev/null || printf '{}') ;;
  esac
  desc=$(_describe "$f")
  size=$(wc -c < "$f" | tr -d ' ')

  jq -nc --arg path "$rel" --arg desc "$desc" --arg size "$size" --argjson fm "$fm" '
    {path: $path,
     bytes: ($size | tonumber),
     section: ($path | split("/")[0]),
     id: ($fm.id // null),
     altitude: ($fm.altitude // null),
     doc_kind: ($fm.doc_kind // null),
     family: ($fm.family // null),
     product: ($fm.product // null),
     project: ($fm.project // null),
     template: ($fm.template // null),
     confidence: ($fm.confidence // null),
     last_verified: ($fm.last_verified // null),
     ref_sha: ($fm.ref_sha // null),
     autogen: ($fm.autogen // false),
     summary: (if ($desc | length) > 0 then $desc else "(no description)" end),
     needs_description: (($desc | length) == 0)}' >> "$ROWS"
done

FILE_COUNT=$(find "$WIKI" -type f ! -path '*/.git/*' | wc -l | tr -d ' ')
ROW_COUNT=$(wc -l < "$ROWS" | tr -d ' ')

if [ "$FILE_COUNT" != "$ROW_COUNT" ]; then
  _die $EX_INTERNAL "coverage assertion failed: $FILE_COUNT files on disk but $ROW_COUNT rows produced"
fi
_info "coverage: $ROW_COUNT/$FILE_COUNT files"

if [ "$CHECK_ONLY" = "1" ]; then
  _log "map coverage ok: $ROW_COUNT files"
  exit $EX_OK
fi

# ---------------------------------------------------------------- index.json
jq -s --arg generated "$(_now)" --arg version "$WIKIFY_VERSION" '
  {schema: 1, generated_at: $generated, wikify: $version,
   counts: {files: length,
            documented: (map(select(.id != null)) | length),
            undescribed: (map(select(.needs_description)) | length),
            projects: (map(select(.altitude == "project") | .project) | map(select(. != null)) | unique | length),
            products: (map(select(.product != null) | .product) | unique | length)},
   files: .}' "$ROWS" | _write_json "$WIKI/index.json"

# ---------------------------------------------------------------- map.md
TREE=$(_tmp tree)
INDEXES=$(_tmp indexes)

# The tree renderer. Files are grouped into a nested object keyed by path segment, then walked
# with box-drawing prefixes. Keys carry a "d_" prefix so a directory named like a file cannot
# collide with the leaf marker, and everything is sorted so a re-run with no changes produces a
# byte-identical map - otherwise every run shows a diff and reviewers stop reading them.
_render_tree() {
  jq -s -r --arg skip "$1" '
    def walk($node; $prefix):
      ([$node | to_entries[] | select(.key | startswith("d_"))]
       | sort_by((if .value.__leaf__ then 1 else 0 end), .key)) as $es
      | range(0; $es | length) as $i
      | ($es[$i]) as $e
      | ($i == (($es | length) - 1)) as $last
      | (if $last then "└── " else "├── " end) as $branch
      | (if $last then "    " else "│   " end) as $cp
      | ($e.key | ltrimstr("d_")) as $name
      | if $e.value.__leaf__ then
          ($prefix + $branch + $name),
          ($prefix + $cp + "  > " + ($e.value.__leaf__.summary))
        else
          ($prefix + $branch + $name + "/"),
          walk($e.value; $prefix + $cp)
        end;
    map(select(if $skip == "state" then (.section != "_state") else (.section == "_state") end))
    | if length == 0 then empty
      else
        map(. + {parts: (.path | split("/"))})
        | reduce .[] as $f ({}; setpath(($f.parts | map("d_" + .)); {"__leaf__": $f}))
        | walk(.; "")
      end' "$ROWS"
}

_render_tree state > "$TREE"
_render_tree only_state > "$TREE.state"

jq -s -r '
  def row($f): "| `\($f.path)` | \($f.id // "-") | \($f.confidence // "-") | \($f.last_verified // "-") |";
  "### By product", "",
  ( [.[] | select(.product != null)] | group_by(.product) | sort_by(.[0].product)
    | if length == 0 then "_No product documents yet._" else
      (.[] | "- **\(.[0].product)** — \(length) documents across \([.[] | .project] | map(select(. != null)) | unique | length) projects")
      end ),
  "", "### By project", "",
  ( [.[] | select(.project != null)] | group_by(.project) | sort_by(.[0].project)
    | if length == 0 then "_No project documents yet._" else
      (.[] | "- **\(.[0].project)** (\(.[0].family // "no family")) — \(length) documents")
      end ),
  "", "### Freshness", "",
  "| Document | Id | Confidence | Last verified |",
  "|---|---|---|---|",
  ( [.[] | select(.id != null)] | sort_by(.last_verified // "")
    | if length == 0 then "| _none_ | - | - | - |" else (.[] | row(.)) end )
  ' "$ROWS" > "$INDEXES"

{
  cat <<'HEADER'
# Wiki map

This file is the entrypoint. It lists **every file in this wiki** with a description of what
is in it, so an agent can decide what to read without reading everything.

## How to read this wiki

The wiki has two altitudes, and which one you want depends on the question:

| You are asking | Read |
|---|---|
| What does the organization offer, and which systems deliver it? | `products/` |
| Which projects implement a given capability? | `products/<product>/capability-map.md` |
| What will this change touch, and what does it cost? | `products/<product>/contracts.md` and `constraints.md` |
| Where is this promise not actually implemented? | `products/<product>/gaps.md` |
| How does one system actually work? | `projects/<project>/architecture/` |
| What does one system do for users, and what limits does it impose? | `projects/<project>/product/` |

**Projects are the only source of truth.** Everything in `products/` is derived from
`projects/`, which is derived from source code. A product document never states a fact of its
own: it cites project documents, which cite files and line numbers at a pinned commit.

To verify any product-altitude statement, follow its citation down. `conventions.md` is the
full contract — identifiers, citation format, confidence, staleness, and the exact procedure
for tracing a claim to code. Read it before relying on anything here.

Machine-readable equivalents: `index.json` mirrors this file, and `graph.json` holds the
cross-project interface and capability graph.

Anything marked `(no description)` is a file with no frontmatter summary — usually
hand-written or a non-document asset. It is listed because a reader who cannot see a file
cannot ask about it.

HEADER

  printf '## Coverage\n\n'
  jq -s -r '
    "- Files: \(length)",
    "- Documented (carry an id): \(map(select(.id != null)) | length)",
    "- Without a description: \(map(select(.needs_description)) | length)",
    "- Projects: \(map(select(.project != null) | .project) | unique | length)",
    "- Products: \(map(select(.product != null) | .product) | unique | length)"' "$ROWS"

  printf '\n## Scaffolding\n\n```\n'
  cat "$TREE"
  printf '```\n\n'

  if [ -s "$TREE.state" ]; then
    printf '## Machine state\n\n'
    printf 'Generator-private. Consumers can ignore all of it; it is listed here because this\n'
    printf 'map promises to account for every file.\n\n```\n'
    cat "$TREE.state"
    printf '```\n\n'
  fi

  printf '## Indexes\n\n'
  cat "$INDEXES"
  printf '\n\n---\n\n_Generated by wikify %s at %s. Do not edit: this file is rebuilt on every run._\n' \
    "$WIKIFY_VERSION" "$(_now)"
} | _write "$WIKI/map.md"

rm -f "$TREE" "$TREE.state" "$INDEXES" "$ROWS"
_log "wrote $WIKI/map.md and $WIKI/index.json ($ROW_COUNT files)"
