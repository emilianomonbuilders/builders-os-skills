#!/bin/sh
# common.sh - shared helpers for the wikify scripts.
#
# POSIX sh only. No bash arrays, no [[ ]], no process substitution: /bin/sh on macOS is
# bash 3.2 in posix mode and on many Linux images it is dash, and this library has to behave
# identically on both. Multi-input joins go through jq --slurpfile and real temp files.
#
# Source it, do not execute it:  . "$(dirname "$0")/lib/common.sh"

set -eu

WIKIFY_VERSION="0.1.0"
WIKIFY_SCHEMA=1

# Resolve the skill directory from this file's location, so scripts can find templates,
# references and the jq library regardless of the caller's working directory.
_common_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
SKILL_DIR=${SKILL_DIR:-$(CDPATH='' cd -- "$_common_dir/.." && pwd)}
LIB_DIR="$SKILL_DIR/scripts/lib"

# ---------------------------------------------------------------- exit codes
# Uniform across every script in this skill so a caller can branch on them.
EX_OK=0          # success
EX_INTERNAL=1    # a bug, or an unmet invariant
EX_USAGE=2       # bad arguments
EX_PRECOND=3     # missing tool, missing auth, unwritable target
EX_FINDINGS=4    # completed, but found something blocking
EX_PARTIAL=5     # completed for most units; some failed and are listed in the output

# ---------------------------------------------------------------- logging
# Diagnostics go to stderr; data goes to stdout. Every script keeps stdout pure so its
# output can be piped straight into jq.
_log()  { printf '%s\n' "$*" >&2; }
_info() { [ "${WIKIFY_QUIET:-0}" = "1" ] || printf '  %s\n' "$*" >&2; }
_warn() { printf 'warning: %s\n' "$*" >&2; }
_err()  { printf 'error: %s\n' "$*" >&2; }
_die()  { code=$1; shift; printf 'error: %s\n' "$*" >&2; exit "$code"; }

# ---------------------------------------------------------------- portability probes
# sha256 is spelled differently on macOS and Linux. Probe once, wrap in a function.
#
# A function rather than a variable holding "shasum -a 256": an unquoted variable expansion
# relies on word splitting, which zsh does not do by default. These scripts run under sh, but
# the library is also sourced interactively during development, and a hash helper that works
# in one shell and not another is a trap worth designing out.
if command -v shasum >/dev/null 2>&1; then
  _SHA_IMPL="shasum"
  _sha_run() { shasum -a 256; }
elif command -v sha256sum >/dev/null 2>&1; then
  _SHA_IMPL="sha256sum"
  _sha_run() { sha256sum; }
else
  _SHA_IMPL=""
  _sha_run() { _die "$EX_PRECOND" "no sha256 implementation found (need shasum or sha256sum)"; }
fi

# _sha  - sha256 of stdin, full hex
# _sha12/_sha16 - truncated. 12 hex is used for entity ids (short enough to read in a
# table, long enough that collision across an organization is not a practical concern);
# 16 is used for evidence anchors, where the population is larger.
_sha() { _sha_run | cut -d' ' -f1; }
_sha12() { _sha | cut -c1-12; }
_sha16() { _sha | cut -c1-16; }

# _sha_str - hash a string argument rather than stdin.
_sha_str()   { printf '%s' "$1" | _sha; }
_sha12_str() { printf '%s' "$1" | _sha12; }
_sha16_str() { printf '%s' "$1" | _sha16; }

# awk flavor. onetrue-awk (macOS) has no gensub and no backreferences in gsub, so every awk
# program in this skill is restricted to match/substr/index/split. Recorded for preflight
# to report, not to branch on.
_awk_flavor() {
  if awk --version 2>/dev/null | grep -qi 'gnu awk'; then printf 'gawk'
  elif awk -W version 2>&1 | grep -qi 'mawk'; then printf 'mawk'
  else printf 'onetrue'; fi
}

# UTC timestamp. Always run as a command - never estimate or hardcode a date, because a
# wrong last_verified silently defeats every staleness check downstream.
_now()   { date -u +%Y-%m-%dT%H:%M:%SZ; }
_today() { date -u +%Y-%m-%d; }
_stamp() { date -u +%Y%m%d-%H%M%S; }

# ---------------------------------------------------------------- requirements
_have() { command -v "$1" >/dev/null 2>&1; }

_need() {
  _have "$1" || _die "$EX_PRECOND" "required command not found: $1${2:+ (install: $2)}"
}

# _vercmp GOT MIN - true when GOT >= MIN, comparing dotted numeric versions.
# sort -V is not portable and a string compare gets 1.10 vs 1.9 wrong, so this defers to jq:
# comparing arrays of numbers element-wise is exactly semver ordering for numeric components.
_vercmp() {
  jq -ne --arg a "$1" --arg b "$2" \
    '($a|[scan("[0-9]+")|tonumber]) as $x | ($b|[scan("[0-9]+")|tonumber]) as $y | $x >= $y' \
    >/dev/null 2>&1
}

# _version CMD - best-effort version string: the first dotted number anywhere on the first
# line of --version output.
#
# Scanning the whole line rather than splitting on spaces matters more than it looks. The
# tools here announce themselves four different ways - "jq-1.7.1", "git version 2.50.1",
# "ripgrep 15.2.0", "curl 8.7.1 (arm64-apple-darwin)" - and a space-splitting parser silently
# returns nothing for the hyphenated ones, which then reads as "version too old" and blocks a
# machine that is in fact fine.
_version() {
  _vraw=$("$1" --version 2>/dev/null | head -1 || true)
  _vnum=$(printf '%s' "$_vraw" | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -1 || true)
  if [ -n "$_vnum" ]; then printf '%s' "$_vnum"; else printf 'unknown'; fi
}

# ---------------------------------------------------------------- safe writes
# Every write is tmp + mv so an interrupted run never leaves a half-written document that
# the next run would read back as truth.
_tmp() {
  d=${WIKIFY_TMP:-${TMPDIR:-/tmp}}
  mkdir -p "$d"
  printf '%s/wikify.%s.%s' "$d" "$$" "${1:-tmp}"
}

# _write PATH - read stdin, write atomically to PATH, creating parent directories.
_write() {
  _target=$1
  mkdir -p "$(dirname -- "$_target")"
  _t="$_target.wikify-tmp.$$"
  cat > "$_t"
  mv -f "$_t" "$_target"
}

# _write_json PATH - same, but refuses to write invalid JSON. A malformed state file is far
# more expensive to debug later than a failed write is now.
_write_json() {
  _target=$1
  _t=$(_tmp json)
  cat > "$_t"
  if ! jq -e . < "$_t" > /dev/null 2>&1; then
    rm -f "$_t"
    _die "$EX_INTERNAL" "refusing to write invalid JSON to $_target"
  fi
  mkdir -p "$(dirname -- "$_target")"
  mv -f "$_t" "$_target"
}

# ---------------------------------------------------------------- slugs and ids
# _slug STRING - lowercase, non-alphanumerics collapsed to single hyphens, trimmed.
_slug() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' \
    | sed -e 's/[^a-z0-9]\{1,\}/-/g' -e 's/^-*//' -e 's/-*$//'
}

# _prj_id PROVIDER HANDLE - project id from an immutable provider handle.
# Names are never used: repositories get renamed, and a name-derived id would orphan every
# citation ever written against it.
_prj_id() {
  case "$1" in
    github|gh)             _p=gh ;;
    gitlab|gl)             _p=gl ;;
    azure|ado|azuredevops) _p=ado ;;
    *) _die "$EX_USAGE" "unknown provider: $1" ;;
  esac
  _h=$(printf '%s' "$2" | tr -cd '[:alnum:]')
  [ -n "$_h" ] || _die "$EX_USAGE" "empty provider handle for $1"
  printf 'prj.%s%s' "$_p" "$_h"
}

# _entity_id PREFIX NATURAL_KEY - content-addressed id, 12 hex.
_entity_id() { printf '%s.%s' "$1" "$(_sha12_str "$1|$2")"; }

# ---------------------------------------------------------------- frontmatter parsing
# Frontmatter is restricted to flat scalars and inline arrays (references/wiki-contract.md
# section 4). That restriction exists precisely so this parser can be correct: general YAML
# is not parseable in POSIX awk, and a parser that silently mis-reads a value is worse than
# one that refuses to read it.
#
# The awk program emits raw key/value text delimited by US (octal 037) and RS (octal 036).
# It performs no quoting of its own - jq does all the JSON escaping - so a value containing
# quotes, backslashes, ampersands or angle brackets cannot corrupt the output.

_FM_AWK='
BEGIN { n = 0; fm = 0 }
/^---[ \t]*$/ {
  n++
  if (n == 1) { fm = 1; next }
  else { fm = 0; exit }
}
fm && match($0, /^[A-Za-z_][A-Za-z0-9_]*:/) {
  k = substr($0, 1, RLENGTH - 1)
  v = substr($0, RLENGTH + 1)
  sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v)
  printf "%s\037%s\036", k, v
}
'

# _fm_json FILE - frontmatter as a JSON object. Values that parse as JSON (inline arrays,
# booleans, numbers, quoted strings) become that type; everything else stays a string.
_fm_json() {
  awk "$_FM_AWK" "$1" | jq -R -s '
    split("\u001e") | map(select(length > 0)) | map(split("\u001f"))
    | map({key: .[0], value: (.[1] as $v | (try ($v | fromjson) catch $v))})
    | from_entries'
}

# _fm_raw FILE KEY - one frontmatter value as raw text, no JSON round-trip. Used where the
# value is known to be a plain scalar and the caller wants it verbatim.
_fm_raw() {
  awk "$_FM_AWK" "$1" | tr '\036' '\n' \
    | awk -F'\037' -v k="$2" '$1 == k { print $2; exit }'
}

# _fm_bad_lines FILE - print any frontmatter line violating the flat-scalar rule.
# Empty output means the file conforms.
_fm_bad_lines() {
  awk '
    BEGIN { n = 0 }
    /^---[ \t]*$/ { n++; if (n == 2) exit; next }
    n == 1 {
      if ($0 ~ /^[ \t]+[^ \t]/) { print NR ": indented (nested map or block scalar): " $0; next }
      if ($0 ~ /:[ \t]*[>|][ \t]*$/) { print NR ": multi-line scalar: " $0; next }
    }
  ' "$1"
}

# ---------------------------------------------------------------- meta block parsing
# The fenced json wikify block carries everything frontmatter cannot. Anchoring on the
# exact info string means an unrelated json fence later in the document is ignored.
_META_AWK='
BEGIN { n = 0; inb = 0 }
/^---[ \t]*$/ { if (inb == 0) { n++; next } }
n == 2 && inb == 0 && /^```json wikify[ \t]*$/ { inb = 1; next }
inb == 1 && /^```[ \t]*$/ { inb = 0; exit }
inb == 1 { print }
'

# _meta_json FILE - the meta block as JSON, {} when absent, or a flagged object when the
# block is present but malformed. Silently returning {} for a corrupt block would hide a
# document whose claims can no longer be checked.
_meta_json() {
  _out=$(awk "$_META_AWK" "$1")
  if [ -z "$_out" ]; then
    printf '{}'
  else
    printf '%s' "$_out" | jq -c . 2>/dev/null || printf '{"_parse_error": true}'
  fi
}

# ---------------------------------------------------------------- AUTOGEN fences
# Splice generated content into a named fence, preserving everything outside it.
#
# The replacement is read from a FILE rather than passed through awk -v. That is not
# stylistic: awk -v expands backslash escapes in the value, so generated markdown containing
# a Windows path, a regex, or a literal backslash-n would be silently corrupted on the way in.
_splice() {
  _doc=$1; _blk=$2; _content=$3
  [ -f "$_doc" ] || _die "$EX_INTERNAL" "_splice: no such document: $_doc"
  [ -f "$_content" ] || _die "$EX_INTERNAL" "_splice: no such content file: $_content"
  _t=$(_tmp splice)
  awk -v blk="$_blk" '
    FNR == NR { buf[++nb] = $0; next }
    index($0, "<!-- AUTOGEN:BEGIN block=" blk " ") == 1 {
      print
      for (i = 1; i <= nb; i++) print buf[i]
      inb = 1
      next
    }
    inb && index($0, "<!-- AUTOGEN:END block=" blk) == 1 { inb = 0; print; next }
    inb { next }
    { print }
  ' "$_content" "$_doc" > "$_t"
  mv -f "$_t" "$_doc"
}

# _fence_content DOC BLOCK - current content inside a named fence, for digest comparison.
_fence_content() {
  awk -v blk="$2" '
    index($0, "<!-- AUTOGEN:BEGIN block=" blk " ") == 1 { inb = 1; next }
    inb && index($0, "<!-- AUTOGEN:END block=" blk) == 1 { exit }
    inb { print }
  ' "$1"
}

# _is_autogen FILE - true when the document declares autogen: true. A document that does not
# is hand-written, and is never opened for writing.
_is_autogen() { [ "$(_fm_raw "$1" autogen)" = "true" ]; }

# ---------------------------------------------------------------- wiki layout
_wiki_root() { printf '%s' "${WIKI_ROOT:-$PWD}"; }
_state_dir() { printf '%s/_state' "$(_wiki_root)"; }

_ensure_state() {
  d=$(_state_dir)
  mkdir -p "$d/recon" "$d/interfaces" "$d/entities" "$d/clones" "$d/attic"
  if [ ! -f "$d/versions.json" ]; then
    printf '{"schema":%s,"wikify":"%s","templates":{},"join":1}\n' \
      "$WIKIFY_SCHEMA" "$WIKIFY_VERSION" | _write_json "$d/versions.json"
  fi
}

# _is_self PATH - true when PATH is inside the wiki, carries an AUTOGEN marker, or belongs to
# a repository that marks itself as generated output. Traversal must never read its own
# product, or every re-run starts documenting the documentation.
_is_self() {
  _wr=$(_wiki_root)
  case "$1" in
    "$_wr"|"$_wr"/*) return 0 ;;
  esac
  [ -f "$1/.wikify/marker.json" ] && return 0
  if [ -f "$1" ] && head -40 "$1" 2>/dev/null | grep -q 'AUTOGEN:BEGIN'; then return 0; fi
  return 1
}

# ---------------------------------------------------------------- json helpers
# _jq - jq with the wikify jq library on the search path.
_jq() { jq -L "$LIB_DIR" "$@"; }

# _json_get FILE FILTER DEFAULT
_json_get() {
  jq -r --arg d "${3:-}" "$2 // \$d" "$1" 2>/dev/null || printf '%s' "${3:-}"
}

# ---------------------------------------------------------------- document rewriting
# _set_meta FILE JSON - replace the contents of the json wikify block.
#
# Needed because a computed document's body is a projection of graph.json, so regenerating it
# invalidates any prose claims the previous version declared. Leaving them behind produces
# claims nothing cites - true, and useless.
_set_meta() {
  _f=$1; _json=$2
  _t=$(_tmp meta)
  printf '%s\n' "$_json" > "$_t"
  _o=$(_tmp metaout)
  awk -v ins="$_t" '
    BEGIN { n = 0; inb = 0 }
    /^---[ \t]*$/ { if (inb == 0) n++ }
    n == 2 && inb == 0 && /^```json wikify[ \t]*$/ { print; inb = 1; while ((getline line < ins) > 0) print line; next }
    inb == 1 && /^```[ \t]*$/ { inb = 0; print; next }
    inb == 1 { next }
    { print }
  ' "$_f" > "$_o"
  mv -f "$_o" "$_f"
  rm -f "$_t"
}

# _set_fm FILE KEY VALUE - set or replace one flat frontmatter key, preserving order and
# appending at the end of the block when the key is new.
_set_fm() {
  _f=$1; _k=$2; _v=$3
  _o=$(_tmp fmout)
  awk -v k="$_k" -v v="$_v" '
    BEGIN { n = 0; done = 0 }
    /^---[ \t]*$/ {
      n++
      if (n == 2 && !done) { print k ": " v; done = 1 }
      print; next
    }
    n == 1 && index($0, k ":") == 1 { print k ": " v; done = 1; next }
    { print }
  ' "$_f" > "$_o"
  mv -f "$_o" "$_f"
}
