#!/usr/bin/env bash
# builders-os-skills installer (macOS/Linux). See README.md for usage.
set -euo pipefail

OWNER="emilianomonbuilders"
REPO="builders-os-skills"
API_BASE="https://api.github.com/repos/$OWNER/$REPO"
CODELOAD_BASE="https://codeload.github.com/$OWNER/$REPO"

BRANCH="main"
DEV_MODE=0
TMP=""
SKILLS_ROOT=""

# --- output -----------------------------------------------------------------
if [ -t 2 ] && [ -z "${NO_COLOR:-}" ]; then
  BOLD=$'\033[1m'; DIM=$'\033[2m'; CYAN=$'\033[36m'; GREEN=$'\033[32m'
  YELLOW=$'\033[33m'; RED=$'\033[31m'; RESET=$'\033[0m'
else
  BOLD=''; DIM=''; CYAN=''; GREEN=''; YELLOW=''; RED=''; RESET=''
fi

log()  { printf '  %s\n' "$*" >&2; }
ok()   { printf '  %s✓%s %s\n' "$GREEN" "$RESET" "$*" >&2; }
warn() { printf '  %s✗%s %s\n' "$YELLOW" "$RESET" "$*" >&2; }
die()  { printf '\n%serror:%s %s\n' "$RED" "$RESET" "$*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "missing dependency: $1"; }
step() { printf '\n%s%s%s\n' "$BOLD" "$1" "$RESET" >&2; }

cleanup() { [ -z "$TMP" ] || rm -rf "$TMP"; }
trap cleanup EXIT

usage() { printf 'See README.md for usage.\n'; }

require_git_repository_root() {
  local inside root current
  inside="$(git rev-parse --is-inside-work-tree 2>/dev/null || true)"
  [ "$inside" = true ] || die "the current directory is not a valid git repository."
  root="$(git rev-parse --show-toplevel 2>/dev/null || true)"
  [ -n "$root" ] || die "could not determine the git repository root."
  root="$(cd "$root" 2>/dev/null && pwd -P)" || die "could not determine the git repository root."
  current="$(pwd -P)"
  [ "$current" = "$root" ] || die "run this installer from the root of the git repository: $root"
}

parse_arguments() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --dev-mode) DEV_MODE=1 ;;
      -h|--help) usage; exit 0 ;;
      *) die "unsupported argument: $1 (see --help)" ;;
    esac
    shift
  done
}

# Only shown under --dev-mode: production/homolog/local. Without --dev-mode there's
# nothing meaningful to choose, so this returns 'production' with no prompt at all.
resolve_source() {
  [ "$DEV_MODE" = 1 ] || { printf 'production'; return 0; }
  printf '\n  %ssource%s\n' "$BOLD" "$RESET" >&2
  printf '    [1] production\n' >&2
  printf '    [2] homolog\n' >&2
  printf '    [3] local\n' >&2
  local reply
  read -r -p "  select [1]: " reply < /dev/tty || reply=""
  reply="${reply:-1}"
  case "$reply" in
    1) printf 'production' ;;
    2) printf 'homolog' ;;
    3) printf 'local' ;;
    *) die "invalid selection: $reply" ;;
  esac
}

# --- GitHub access ------------------------------------------------------------
curl_gh() {   # wraps curl for GitHub API calls; adds Authorization if GITHUB_TOKEN is set
  if [ -n "${GITHUB_TOKEN:-}" ]; then
    curl -H "Authorization: Bearer $GITHUB_TOKEN" "$@"
  else
    curl "$@"
  fi
}

# One API call, ever: lists the skill directories under src/skills on the chosen branch.
discover_skills() {
  local url="$API_BASE/contents/src/skills?ref=$BRANCH" response http_status body
  response="$(curl_gh -sS -w '\n%{http_code}' "$url")" ||
    die "failed to reach the GitHub API — check your network connection."
  http_status="${response##*$'\n'}"
  body="${response%$'\n'*}"
  case "$http_status" in
    200) : ;;
    404) die "branch '$BRANCH' (or src/skills) not found in $OWNER/$REPO." ;;
    403)
      if printf '%s' "$body" | grep -qi 'rate limit'; then
        die "GitHub API rate limit exceeded for unauthenticated requests (~60/hr). Wait an hour, or set GITHUB_TOKEN and re-run."
      fi
      die "GitHub API request forbidden (HTTP 403)."
      ;;
    *) die "GitHub API request failed (HTTP $http_status)." ;;
  esac
  printf '%s' "$body" | jq -r '.[] | select(.type=="dir") | .name'
}

# --dev-mode: resolve SKILLS_ROOT from this script's own location instead of GitHub.
# Only works when the script is a real local file — a curl|bash pipe has no path to
# resolve, so this fails loudly rather than silently reading the wrong directory.
resolve_local_skills_root() {
  local script_dir
  script_dir="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)" ||
    die "--dev-mode requires running install.sh as a local file (not via curl | bash)."
  SKILLS_ROOT="$(CDPATH='' cd -- "$script_dir/../src/skills" 2>/dev/null && pwd)" ||
    die "src/skills not found next to the installer script ($script_dir/..) — is this running from a checkout of $OWNER/$REPO?"
}

discover_skills_local() {
  find "$SKILLS_ROOT" -mindepth 1 -maxdepth 1 -type d -exec basename {} \; | sort
}

select_skill() {   # $1 = newline-separated list of available skill names
  local available="$1" name count=0
  local -a names=()
  while IFS= read -r name; do
    [ -n "$name" ] && { names+=("$name"); count=$((count + 1)); }
  done <<<"$available"
  [ "$count" -gt 0 ] || die "no skills found under src/skills."

  printf '\n  %savailable skills%s\n' "$BOLD" "$RESET" >&2
  local i=1
  for n in "${names[@]}"; do printf '    [%d] %s\n' "$i" "$n" >&2; i=$((i + 1)); done
  local reply
  read -r -p "  select skill(s): " reply < /dev/tty || reply=""
  [ -n "$reply" ] || die "no skill selected."
  if [ "$reply" = "all" ]; then
    printf '%s\n' "${names[@]}"
    return 0
  fi
  local -a idxs
  IFS=',' read -ra idxs <<<"$reply"
  local idx
  for idx in "${idxs[@]}"; do
    idx="$(printf '%s' "$idx" | tr -d '[:space:]')"
    case "$idx" in ''|*[!0-9]*) die "invalid selection: $idx" ;; esac
    [ "$idx" -ge 1 ] && [ "$idx" -le "$count" ] || die "invalid selection: $idx"
    printf '%s\n' "${names[$((idx - 1))]}"
  done
}

# --- agent detection + selection ---------------------------------------------
detect_providers() {
  local found=""
  { [ -d .claude ] || [ -f CLAUDE.md ] || [ -f .mcp.json ]; } && found="claude"
  { [ -d .vscode ] || [ -f .github/copilot-instructions.md ]; } && found="${found:+$found }copilot"
  printf '%s' "${found:-claude}"
}

provider_paths() {   # $1 = provider name
  case "$1" in
    claude) printf '.claude/skills/<name>/' ;;
    copilot) printf '.github/skills/<name>/ + .github/agents/<name>.agent.md' ;;
  esac
}

# Raw-TTY checkbox menu: ↑/↓ (or j/k) to move, space to toggle, enter to confirm.
# Enter never confirms an empty selection — it beeps and waits instead. Mirrors
# buildersos-server's select_providers_menu(), adapted for our two providers.
# $1 = pre-checked provider names, space-separated.
select_providers_menu() {
  local pre=" $1 " cursor=0 count=0 i key sel marker pointer
  local -a names=(claude copilot)
  local -a checked=()
  count=${#names[@]}
  for ((i = 0; i < count; i++)); do
    case "$pre" in *" ${names[$i]} "*) checked[i]=1 ;; *) checked[i]=0 ;; esac
  done

  printf '\n  %starget agent(s)%s  %s↑/↓ navigate · space toggles · enter confirms%s\n' \
    "$BOLD" "$RESET" "$DIM" "$RESET" >&2
  trap 'tput cnorm >&2 2>/dev/null || true' EXIT
  trap 'tput cnorm >&2 2>/dev/null || true; exit 130' INT TERM
  tput civis >&2 2>/dev/null || true
  i=0; while [ "$i" -lt "$count" ]; do printf '\n' >&2; i=$((i + 1)); done

  while :; do
    printf '\033[%dA' "$count" >&2
    i=0
    while [ "$i" -lt "$count" ]; do
      if [ "${checked[$i]}" = 1 ]; then marker="${GREEN}[x]${RESET}"; else marker="[ ]"; fi
      if [ "$i" -eq "$cursor" ]; then pointer="${CYAN}❯${RESET}"; else pointer=" "; fi
      printf '\r\033[K  %s %s %-8s %s%s%s\n' "$pointer" "$marker" "${names[$i]}" \
        "$DIM" "$(provider_paths "${names[$i]}")" "$RESET" >&2
      i=$((i + 1))
    done

    IFS= read -rsn1 key < /dev/tty || return 1
    case "$key" in
      $'\033')
        read -rsn2 -t 1 key < /dev/tty || key=""
        case "$key" in
          '[A') cursor=$(( (cursor + count - 1) % count )) ;;
          '[B') cursor=$(( (cursor + 1) % count )) ;;
        esac
        ;;
      k) cursor=$(( (cursor + count - 1) % count )) ;;
      j) cursor=$(( (cursor + 1) % count )) ;;
      ' ')
        if [ "${checked[$cursor]}" = 1 ]; then checked[$cursor]=0; else checked[$cursor]=1; fi
        ;;
      '')
        sel=""
        i=0
        while [ "$i" -lt "$count" ]; do
          [ "${checked[$i]}" = 1 ] && sel="${sel:+$sel }${names[$i]}"
          i=$((i + 1))
        done
        if [ -n "$sel" ]; then
          tput cnorm >&2 2>/dev/null || true
          printf '%s' "$sel"
          return 0
        fi
        printf '\a' >&2
        ;;
    esac
  done
}

resolve_providers() {
  local detected sel
  detected="$(detect_providers)"
  sel="$(select_providers_menu "$detected")" || die "agent selection cancelled."
  printf '%s\n' $sel
}

# --- file transfer ------------------------------------------------------------
# One HTTP request total, regardless of how many skills/agents were chosen:
# download the whole-repo archive, extract it fully to a scratch dir, then
# plain-copy just the chosen skill's subtree out of it. This sidesteps the
# BSD-vs-GNU tar wildcard-extraction differences entirely.
download_skill_archive() {
  TMP="$(mktemp -d)"
  local archive="$TMP/src.tar.gz" extracted
  local -a args=(-fSL -o "$archive")
  [ -n "${GITHUB_TOKEN:-}" ] && args+=(-H "Authorization: Bearer $GITHUB_TOKEN")
  curl "${args[@]}" "$CODELOAD_BASE/tar.gz/refs/heads/$BRANCH" ||
    die "failed to download $OWNER/$REPO@$BRANCH from codeload — check the branch exists."
  mkdir -p "$TMP/extract"
  tar -xzf "$archive" -C "$TMP/extract"
  extracted="$(find "$TMP/extract" -mindepth 1 -maxdepth 1 -type d | head -n1)"
  [ -n "$extracted" ] || die "downloaded archive did not contain a top-level directory."
  SKILLS_ROOT="$extracted/src/skills"
}

# --- SKILL.md frontmatter (two scalar fields, no YAML parser needed) --------
skill_display_name() {   # $1 = path to SKILL.md
  awk '
    /^---[ \t]*$/ { d++; next }
    d==1 && /^name:/ { sub(/^name:[ \t]*/, ""); print; exit }
  ' "$1"
}

skill_description() {   # $1 = path to SKILL.md
  awk '
    /^---[ \t]*$/ { d++; next }
    d==1 && /^description:/ { sub(/^description:[ \t]*/, ""); print; exit }
  ' "$1"
}

# --- installers per agent ------------------------------------------------------
install_claude_code() {   # $1 = skill's source folder name (under src/skills); prints dest name
  local skill="$1" src dest
  src="$SKILLS_ROOT/$skill"
  [ -d "$src" ] || die "skill '$skill' not found under $SKILLS_ROOT."
  dest="$(skill_display_name "$src/SKILL.md")"
  [ -n "$dest" ] || dest="$skill"

  rm -rf ".claude/skills/$dest"
  mkdir -p .claude/skills
  cp -R "$src" ".claude/skills/$dest"
  find ".claude/skills/$dest" -name '*.sh' -exec chmod +x {} +

  ok "claude-code: .claude/skills/$dest/"
  printf '%s\n' "$dest"
}

install_copilot() {   # $1 = skill's source folder name (under src/skills); prints dest name
  local skill="$1" src dest desc
  src="$SKILLS_ROOT/$skill"
  [ -d "$src" ] || die "skill '$skill' not found under $SKILLS_ROOT."
  dest="$(skill_display_name "$src/SKILL.md")"
  [ -n "$dest" ] || dest="$skill"

  rm -rf ".github/skills/$dest"
  mkdir -p .github/skills
  cp -R "$src" ".github/skills/$dest"
  find ".github/skills/$dest" -name '*.sh' -exec chmod +x {} +

  desc="$(skill_description "$src/SKILL.md")"
  generate_copilot_agent_md "$dest" "$desc"

  ok "copilot: .github/skills/$dest/ + .github/agents/$dest.agent.md"
  printf '%s\n' "$dest"
}

generate_copilot_agent_md() {   # $1 = dest name, $2 = description
  local dest="$1" desc="$2" desc_yaml
  desc_yaml="$(printf '%s' "$desc" | sed "s/'/''/g")"
  mkdir -p .github/agents
  cat > ".github/agents/$dest.agent.md" <<EOF
---
name: $dest
description: '$desc_yaml'
---

This agent runs the **$dest** skill installed at \`.github/skills/$dest/\`.

Read \`.github/skills/$dest/SKILL.md\` first — it is the authoritative operating manual and
run order for this skill. Execute the scripts under \`.github/skills/$dest/scripts/\` exactly
as that file describes; do not reimplement them.

Invoke this agent via the Copilot CLI's \`/agent\` picker (choose \`$dest\` from the list) or
\`copilot --agent $dest --prompt "..."\`. There is no bare \`/$dest\` shorthand.

Managed by the builders-os-skills installer — re-running it overwrites this file and the
\`.github/skills/$dest/\` directory, so don't hand-edit them here.
EOF
}

# --- main ----------------------------------------------------------------------
main() {
  parse_arguments "$@"
  need git
  require_git_repository_root

  step "builders-os-skills installer"
  log "${DIM}target:${RESET} $(pwd)"

  local source_choice available skills providers
  source_choice="$(resolve_source)"
  case "$source_choice" in
    production) BRANCH="main"; need curl; need jq; need tar ;;
    homolog)    BRANCH="release"; need curl; need jq; need tar ;;
    local)      resolve_local_skills_root ;;
  esac

  if [ "$source_choice" = "local" ]; then
    log "${DIM}source:${RESET} $SKILLS_ROOT"
    available="$(discover_skills_local)"
  else
    log "${DIM}repo:${RESET}   $OWNER/$REPO@$BRANCH"
    available="$(discover_skills)"
  fi
  skills="$(select_skill "$available")"
  providers="$(resolve_providers)"
  log "${DIM}agents:${RESET}  $(printf '%s' "$providers" | tr '\n' ' ')"

  if [ "$source_choice" != "local" ]; then
    step "Downloading"
    download_skill_archive
  fi

  step "Installing"
  local skill provider
  while IFS= read -r skill; do
    [ -n "$skill" ] || continue
    while IFS= read -r provider; do
      case "$provider" in
        claude) install_claude_code "$skill" >/dev/null ;;
        copilot) install_copilot "$skill" >/dev/null ;;
      esac
    done <<<"$providers"
  done <<<"$skills"

  printf '\n%s✓ done.%s\n' "$GREEN" "$RESET" >&2
}

main "$@"
