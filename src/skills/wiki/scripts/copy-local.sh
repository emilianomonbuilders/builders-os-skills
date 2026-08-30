#!/bin/sh
# copy-local.sh - take the snapshot from a folder of local sources instead of from a remote.
#
# Usage:
#   copy-local.sh --from DIR --list [--json]                 # enumerate: what is a project here
#   copy-local.sh --from DIR [--wiki DIR] [--only SLUG] [--exclude PAT]... [--json]
#
# The remote path to a snapshot is clone-next.sh. This is the other one: the user hands over one
# folder holding all the sources, and each project is copied into
# .buildersos/wikify/clones/next/<slug> rather than cloned.
#
# ONLY THE FOLDERS AT THE ROOT OF --from ARE PROJECTS. Enumeration is one level, DIR/*/, with no
# recursion and no descent. Everything inside a project folder is that project's own content,
# however deep and whatever it resembles: a services/ directory holding six subdirectories is one
# project containing six subdirectories, not six projects. A monorepo is one project.
#
# The sources are not expected to be git repositories, so each copy is sealed: git init, add -A,
# one commit. That is what lets diff-snapshots.sh, record-hashes.sh and verify-hashes.sh work
# unchanged - to a tree listing a sealed copy is indistinguishable from a clone, and every file in
# the folder is in it, so there is no tracked/untracked distinction left to lose.
#
# The seal is deterministic: fixed identity, fixed date, fixed message. An unchanged folder yields
# a byte-identical commit sha, so repo.sha stops changing merely because the clock advanced, and
# an unchanged repo.sha becomes a real statement that nothing moved.
#
# Exit codes: 0 all copied, 1 internal error, 2 usage, 3 one or more failures.
#
# Requires: git, jq 1.6+, and tar with --exclude (bsdtar and GNU tar both have it).

set -u

WIKI="wiki"; FROM=""; ONLY=""; JSON=0; LIST=0
EXCLUDES=""            # newline-separated user patterns

usage() { sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case "$1" in
        --from) [ $# -ge 2 ] || { echo "copy-local.sh: --from needs a directory" >&2; exit 2; }
                FROM="$2"; shift 2 ;;
        --wiki) [ $# -ge 2 ] || { echo "copy-local.sh: --wiki needs a directory" >&2; exit 2; }
                WIKI="$2"; shift 2 ;;
        --only) [ $# -ge 2 ] || { echo "copy-local.sh: --only needs a project slug" >&2; exit 2; }
                ONLY="$2"; shift 2 ;;
        --exclude) [ $# -ge 2 ] || { echo "copy-local.sh: --exclude needs a pattern" >&2; exit 2; }
                EXCLUDES="$EXCLUDES$2
"; shift 2 ;;
        --list) LIST=1; shift ;;
        --json) JSON=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "copy-local.sh: unexpected argument: $1" >&2; usage >&2; exit 2 ;;
    esac
done

command -v git >/dev/null 2>&1 || { echo "copy-local.sh: git is required" >&2; exit 1; }
command -v jq  >/dev/null 2>&1 || { echo "copy-local.sh: jq is required" >&2; exit 1; }
command -v tar >/dev/null 2>&1 || { echo "copy-local.sh: tar is required" >&2; exit 1; }

[ -n "$FROM" ] || { echo "copy-local.sh: --from is required" >&2; usage >&2; exit 2; }
[ -d "$FROM" ] || { echo "copy-local.sh: $FROM is not a directory" >&2; exit 2; }

abspath() { # dir -> absolute, symlinks resolved as far as cd can
    (CDPATH='' cd -- "$1" 2>/dev/null && pwd -P)
}

SRC_ROOT=$(abspath "$FROM") || { echo "copy-local.sh: cannot resolve $FROM" >&2; exit 1; }
ROOT_REL=$(dirname "$WIKI")
ROOT=$(abspath "$ROOT_REL") || { echo "copy-local.sh: cannot resolve $ROOT_REL" >&2; exit 1; }
CLONES="$ROOT_REL/.buildersos/wikify/clones"

# The source folder must not be, or contain, the repository the wiki is written into. Copying the
# host repository into itself is unbounded, and it is also the run documenting its own output.
if [ "$SRC_ROOT" = "$ROOT" ]; then
    echo "copy-local.sh: --from is the host repository itself ($ROOT) - refusing." >&2
    exit 2
fi
case "$SRC_ROOT/" in
    "$ROOT"/*) echo "copy-local.sh: --from is inside the host repository ($ROOT) - refusing." >&2
               echo "  The wiki would be built from the repository it is being written into." >&2
               exit 2 ;;
esac

TMP=$(mktemp -d) || { echo "copy-local.sh: cannot create a temp directory" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT HUP INT TERM

# A slug has to satisfy validate.sh V04: ^[a-z0-9][a-z0-9-]*$. Anything else is one more thing
# that is valid on disk and invalid in map.json, discovered forty documents later.
slugify() { # name
    printf '%s' "$1" \
        | tr '[:upper:]' '[:lower:]' \
        | sed -e 's/[^a-z0-9-]/-/g' -e 's/--*/-/g' -e 's/^-*//' -e 's/-*$//'
}

# Why a candidate is not a project. Empty output means it is one.
refusal() { # dir name
    d="$1"; n="$2"
    [ "$(abspath "$d")" = "$ROOT" ] && { echo "is the host repository this wiki is written into"; return; }
    [ "$n" = "buildersos-helper-skills" ] && { echo "is this skill's own source repository"; return; }
    [ -f "$d/wiki/map.json" ] && { echo "holds a wiki/map.json - it is a wiki, not a source"; return; }
    [ -d "$d/.claude/skills/wikify" ] && { echo "holds an installed copy of this skill"; return; }
    [ -d "$d/.github/skills/wikify" ] && { echo "holds an installed copy of this skill"; return; }
    return
}

# Files and bytes under a directory, ignoring VCS metadata. Two numbers the census needs and the
# copy reports, so "how big is this" is answered before anything is written rather than after.
count_files() { # dir
    find "$1" -name .git -prune -o -type f -print 2>/dev/null | wc -l | tr -d ' '
}
count_bytes() { # dir
    du -sk "$1" 2>/dev/null | awk '{print $1 * 1024; exit}'
}

# ---------------------------------------------------------------- enumerate: DIR/*/ and no deeper
#
# One level. No find, no -maxdepth, no descent - there is deliberately no code path here by which a
# nested folder could be promoted to a project of its own.
CANDIDATES="$TMP/candidates"; : > "$CANDIDATES"    # slug \t path \t files \t bytes \t status \t detail

for d in "$SRC_ROOT"/*/; do
    [ -d "$d" ] || continue                        # an empty --from leaves the glob unexpanded
    d=${d%/}
    name=$(basename "$d")
    slug=$(slugify "$name")

    if [ -z "$slug" ]; then
        printf '\t%s\t0\t0\trefused\tname yields no usable slug\n' "$d" >> "$CANDIDATES"
        continue
    fi

    why=$(refusal "$d" "$name")
    if [ -n "$why" ]; then
        printf '%s\t%s\t0\t0\trefused\t%s\n' "$slug" "$d" "$why" >> "$CANDIDATES"
        continue
    fi

    n=$(count_files "$d")
    b=$(count_bytes "$d")
    if [ "$n" -eq 0 ]; then
        printf '%s\t%s\t0\t%s\tempty\tno files - an empty project is a finding, not a document\n' \
            "$slug" "$d" "$b" >> "$CANDIDATES"
        continue
    fi
    printf '%s\t%s\t%s\t%s\tproject\t\n' "$slug" "$d" "$n" "$b" >> "$CANDIDATES"
done

# Two folders that slug to one name would silently document one of them and lose the other.
DUPES=$(awk -F'\t' '$5 == "project" {print $1}' "$CANDIDATES" | sort | uniq -d)
if [ -n "$DUPES" ]; then
    echo "copy-local.sh: two source folders map to the same slug:" >&2
    for s in $DUPES; do
        echo "  $s" >&2
        awk -F'\t' -v s="$s" '$1 == s && $5 == "project" {print "    " $2}' "$CANDIDATES" >&2
    done
    echo "copy-local.sh: rename one of them, or document them one at a time with --only." >&2
    exit 3
fi

if [ "$LIST" -eq 1 ]; then
    if [ "$JSON" -eq 1 ]; then
        jq -R -s 'split("\n") | map(select(length > 0) | split("\t")
                  | {slug: .[0], path: .[1], files: (.[2] | tonumber),
                     bytes: (.[3] | tonumber), status: .[4], detail: .[5]})' < "$CANDIDATES"
    else
        awk -F'\t' '{printf "%-28s %-9s %-12s %-9s %s\n", $1, $3 " files", $4 " bytes", $5, $2}' \
            "$CANDIDATES"
        echo ""
        awk -F'\t' '
            $5 == "project" { p++ } $5 == "refused" { r++ } $5 == "empty" { e++ }
            END { printf "copy-local.sh: %d project(s), %d refused, %d empty.\n", p+0, r+0, e+0 }
        ' "$CANDIDATES"
        awk -F'\t' '$5 == "refused" || $5 == "empty" {printf "  %-28s %s\n", $1, $6}' "$CANDIDATES"
    fi
    exit 0
fi

# --------------------------------------------------------------------------------- copy and seal
MAP="$WIKI/map.json"
[ -f "$MAP" ] || { echo "copy-local.sh: no $MAP - write the map skeleton first" >&2; exit 2; }
jq -e . "$MAP" >/dev/null 2>&1 || { echo "copy-local.sh: $MAP is not valid JSON" >&2; exit 1; }

grep -qx '.buildersos/' "$ROOT_REL/.gitignore" 2>/dev/null || {
    echo "copy-local.sh: .buildersos/ is not in $ROOT_REL/.gitignore - refusing to copy." >&2
    echo "  A copy puts another team's source in this repository; a commit vendors it forever." >&2
    exit 3
}

RESULTS="$TMP/results"; : > "$RESULTS"     # slug \t files \t dropped \t status \t detail
WARN="$TMP/warn"; : > "$WARN"
BACK="$TMP/back"; : > "$BACK"              # slug \t url \t upstream_sha

# The seal's fixed inputs. Identity, date and message are constants so that the commit sha is a
# function of the tree alone: an unchanged folder produces the same sha next run, and a changed
# repo.sha therefore means the content changed rather than that time passed.
SEAL_MSG="wikify snapshot"
SEAL_DATE="1970-01-01T00:00:00Z"
git_seal() { # dir
    git -c user.name=wikify -c user.email=wikify@localhost \
        -c init.defaultBranch=main -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"
}

# .git is metadata, never content - at the project root or nested. Dropping it keeps a nested
# checkout's files visible as ordinary files instead of collapsing them into a gitlink the seal
# would record and no agent could read.
build_excludes() {
    set -- --exclude=.git --exclude=./.git --exclude='*/.git'
    if [ -n "$EXCLUDES" ]; then
        while IFS= read -r pat; do
            [ -n "$pat" ] || continue
            set -- "$@" --exclude="$pat"
        done <<EOF
$EXCLUDES
EOF
    fi
    printf '%s\n' "$@"
}

jq -r '.projects // {} | to_entries[]
       | select((.value.repo.local_path // "") != "")
       | [.key, .value.repo.local_path] | @tsv' "$MAP" \
| while IFS="$(printf '\t')" read -r slug local_path; do
    [ -n "$slug" ] || continue
    [ -z "$ONLY" ] || [ "$ONLY" = "$slug" ] || continue

    case "$local_path" in
        /*) src="$local_path" ;;
        *)  src="$SRC_ROOT/$local_path" ;;
    esac
    if [ ! -d "$src" ]; then
        printf '%s\t0\t0\tcopy-failed\tno such directory: %s\n' "$slug" "$local_path" >> "$RESULTS"
        continue
    fi
    src=$(abspath "$src")

    # map.json is generated, but it is also a file a human edits. A local_path outside --from is
    # how a run quietly reads something nobody put in scope.
    case "$src/" in
        "$SRC_ROOT"/*) ;;
        *) printf '%s\t0\t0\tcopy-failed\t%s is outside --from %s\n' \
               "$slug" "$src" "$SRC_ROOT" >> "$RESULTS"; continue ;;
    esac

    total=$(count_files "$src")
    if [ "$total" -eq 0 ]; then
        printf '%s\t0\t0\tempty\tno files to copy\n' "$slug" >> "$RESULTS"
        continue
    fi

    dest="$CLONES/next/$slug"
    rm -rf "$dest"
    mkdir -p "$dest"

    build_excludes > "$TMP/ex"
    set --
    while IFS= read -r a; do set -- "$@" "$a"; done < "$TMP/ex"

    if ! ( cd "$src" && tar -cf - "$@" . ) 2>"$TMP/err" | ( cd "$dest" && tar -xf - ) 2>>"$TMP/err"
    then
        rm -rf "$dest"
        printf '%s\t0\t0\tcopy-failed\t%s\n' "$slug" \
            "$(tr '\n' ' ' < "$TMP/err" | cut -c1-160)" >> "$RESULTS"
        continue
    fi

    copied=$(find "$dest" -name .git -prune -o -type f -print 2>/dev/null | wc -l | tr -d ' ')
    dropped=$((total - copied))

    if ! git_seal init -q "$dest" 2>"$TMP/err" \
        || ! git_seal -C "$dest" add -A 2>>"$TMP/err" \
        || ! GIT_AUTHOR_DATE="$SEAL_DATE" GIT_COMMITTER_DATE="$SEAL_DATE" \
             git_seal -C "$dest" commit -q --no-verify -m "$SEAL_MSG" 2>>"$TMP/err"
    then
        rm -rf "$dest"
        printf '%s\t%s\t%s\tseal-failed\t%s\n' "$slug" "$copied" "$dropped" \
            "$(tr '\n' ' ' < "$TMP/err" | cut -c1-160)" >> "$RESULTS"
        continue
    fi

    # Free provenance: these folders are not expected to be repositories, but when one is, its
    # origin and HEAD are worth recording. The copy still took the working tree either way.
    url=""; upstream=""
    if [ -d "$src/.git" ]; then
        url=$(git -C "$src" remote get-url origin 2>/dev/null || echo "")
        upstream=$(git -C "$src" rev-parse HEAD 2>/dev/null || echo "")
    fi
    printf '%s\t%s\t%s\n' "$slug" "$url" "$upstream" >> "$BACK"

    bytes=$(count_bytes "$dest")
    if [ "$copied" -gt 20000 ] || [ "$bytes" -gt 209715200 ]; then
        {
            echo "  $slug: $copied files, $bytes bytes. Largest directories in the source:"
            du -sk "$src"/*/ 2>/dev/null | sort -rn | head -5 | awk '{printf "    %8s KB  %s\n", $1, $2}'
        } >> "$WARN"
    fi

    printf '%s\t%s\t%s\tcopied\tsealed at %s\n' "$slug" "$copied" "$dropped" \
        "$(git -C "$dest" rev-parse --short HEAD)" >> "$RESULTS"
done

# One atomic map.json update for the whole run. Never `jq ... map.json > map.json`: the redirect
# truncates the file before jq reads it, and what is lost is the entire index.
EXJSON=$(printf '%s' "$EXCLUDES" | jq -R -s 'split("\n") | map(select(length > 0))')
if [ -s "$BACK" ]; then
    jq -R -s --slurpfile map "$MAP" --argjson excluded "$EXJSON" '
        ($map[0]) as $m
        | (split("\n") | map(select(length > 0) | split("\t"))
           | map({(.[0]): {url: .[1], upstream: .[2]}}) | add) as $b
        | $m | .projects |= with_entries(
            if ($b[.key] // null) != null
            then .value.repo.source = "local"
               | .value.repo.excluded = $excluded
               | (if ($b[.key].url // "") != "" then .value.repo.url = $b[.key].url else . end)
               | (if ($b[.key].upstream // "") != "" then .value.repo.upstream_sha = $b[.key].upstream else . end)
            else . end)
    ' < "$BACK" > "$TMP/map.json" && mv "$TMP/map.json" "$MAP" \
        || { echo "copy-local.sh: failed to update $MAP" >&2; exit 1; }
fi

if [ "$JSON" -eq 1 ]; then
    jq -R -s 'split("\n") | map(select(length > 0) | split("\t")
              | {project: .[0], files: (.[1] | tonumber), dropped: (.[2] | tonumber),
                 status: .[3], detail: .[4]})' < "$RESULTS"
else
    awk -F'\t' '{printf "%-28s %-9s %-11s %-13s %s\n", $1, $2 " files", $3 " dropped", $4, $5}' "$RESULTS"
fi

copied=$(awk -F'\t' '$4 == "copied"' "$RESULTS" | wc -l | tr -d ' ')
failed=$(awk -F'\t' '$4 == "copy-failed" || $4 == "seal-failed"' "$RESULTS" | wc -l | tr -d ' ')
empty=$(awk -F'\t' '$4 == "empty"' "$RESULTS" | wc -l | tr -d ' ')
dropped=$(awk -F'\t' '{d += $3} END {print d+0}' "$RESULTS")

if [ "$JSON" -eq 0 ]; then
    echo ""
    echo "copy-local.sh: $copied copied, $failed failed, $empty empty."
    if [ "$dropped" -gt 0 ]; then
        echo "copy-local.sh: $dropped file(s) not copied, excluded by:"
        printf '%s' "$EXCLUDES" | sed 's/^/  /'
        echo "  (.git is always left behind - it is metadata, not content)"
        echo "copy-local.sh: every document derived from these snapshots is missing that much source."
    fi
    if [ -s "$WARN" ]; then
        echo ""
        echo "copy-local.sh: these projects are large enough that something unwanted is probably in them:"
        cat "$WARN"
        echo "  Re-run with --exclude PAT to leave a directory out - it will be counted and recorded."
    fi
    [ "$empty" -eq 0 ] || echo "copy-local.sh: an empty project has no snapshot and gets no documents."
fi

[ "$failed" -eq 0 ] || exit 3
