#!/bin/sh
# render_conventions.sh - write conventions.md into the wiki.
#
# Usage: render_conventions.sh [--wiki DIR]
#
# The wiki is read by agents that have no access to this skill, so the contract has to travel
# with the output. This renders references/wiki-contract.md into the wiki with a consumer-facing
# preamble, which is why the contract has exactly one source: a copy that drifts is worse than
# no copy, because a reader cannot tell which one is current.

set -eu
. "$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)/lib/common.sh"

while [ $# -gt 0 ]; do
  case "$1" in
    --wiki) WIKI_ROOT=$2; export WIKI_ROOT; shift 2 ;;
    --wiki=*) WIKI_ROOT=${1#*=}; export WIKI_ROOT; shift ;;
    -h|--help) sed -n '2,12p' "$0"; exit $EX_OK ;;
    *) _die $EX_USAGE "unknown argument: $1" ;;
  esac
done

WIKI=$(_wiki_root)
SRC="$SKILL_DIR/references/wiki-contract.md"
[ -f "$SRC" ] || _die $EX_PRECOND "contract source missing: $SRC"

{
  printf -- '---\n'
  printf 'summary: The contract for reading this wiki - identifiers, citations, confidence and staleness.\n'
  printf 'autogen: true\n'
  printf -- '---\n\n'
  printf '# Conventions\n\n'
  printf 'You are reading a generated wiki. This file is its contract: what the identifiers mean,\n'
  printf 'how a statement is supported, and how to check one.\n\n'
  printf '## The one rule that matters\n\n'
  printf '**Projects are the only source of truth.** A document under `products/` never states a\n'
  printf 'fact of its own. Every factual sentence there cites a project document, and every factual\n'
  printf 'sentence in a project document cites a file and a line range at a pinned commit.\n\n'
  printf 'So any product statement can be checked, mechanically, in two hops:\n\n'
  printf '1. Find the bracketed citation after the sentence, for example `[prj.gh1001.arch.overview#C2]`.\n'
  printf '2. Open that document, find `C2` in its `json wikify` block, and read its `support`.\n'
  printf '3. That support names an `E` label whose record gives `path`, `lines` and an `anchor`,\n'
  printf '   resolved against the document `ref_sha`.\n\n'
  printf 'If a statement has no citation, it is either marked `kind: framing` (it asserts no fact)\n'
  printf 'or it is a defect - the linter fails on unsupported claims, so it should not be here.\n\n'
  printf 'Confidence is computed, not asserted. `low` means the code was hard to read statically -\n'
  printf 'usually heavy code generation - not that the statement is probably wrong.\n\n'
  printf 'What is missing is written down too. `open-questions.md` lists what could not be derived\n'
  printf 'from the repositories, with the searches that were tried. Absence of a document is\n'
  printf 'meaningful: `map.md` records which documents were skipped and which signal was absent.\n\n'
  printf 'Machine-readable: `index.json` mirrors `map.md`; `graph.json` holds the cross-project\n'
  printf 'interface and capability graph, including the links that did **not** resolve.\n\n'
  printf -- '---\n\n'
  # Drop the source file's own title and table of contents: they address a skill author, and a
  # consumer arriving here needs the rules rather than the authoring guide.
  awk 'NR > 1 { print }' "$SRC" | awk '/^## 1\. Altitudes/ {p=1} p {print}'
  printf '\n---\n\n_Rendered from the wikify wiki contract, version %s. Do not edit: rebuilt on every run._\n' "$WIKIFY_VERSION"
} | _write "$WIKI/conventions.md"

_log "wrote $WIKI/conventions.md"
