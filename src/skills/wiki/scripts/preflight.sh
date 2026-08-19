#!/bin/sh
# preflight.sh - report what the wikify needs and what this machine has.
#
# Usage:
#   preflight.sh [--providers github,gitlab,azure] [--install] [--json] [--quiet]
#
# Detects; it does not gate on what happens to be installed. When something is missing it
# prints the exact command that fixes it. With --install it runs those commands - which is
# why --install must only be passed after a human has said yes: installing software is a
# side effect the caller has to own, not something a preflight check decides on its own.
#
# Auth is deliberately handled differently. The skill never installs credentials, and it
# never continues on partial provider access: a token that can see half an organization
# produces a wiki that looks complete and is not, which is worse than no wiki at all.
#
# Output: a JSON report on stdout, human-readable notes on stderr.
# Exit: 0 all required present, 3 something required is missing or unauthenticated.

set -eu
. "$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)/lib/common.sh"

PROVIDERS=""
DO_INSTALL=0
JSON_ONLY=0

while [ $# -gt 0 ]; do
  case "$1" in
    --providers) PROVIDERS=${2:-}; shift 2 ;;
    --providers=*) PROVIDERS=${1#*=}; shift ;;
    --install) DO_INSTALL=1; shift ;;
    --json) JSON_ONLY=1; shift ;;
    --quiet) WIKIFY_QUIET=1; export WIKIFY_QUIET; shift ;;
    -h|--help) sed -n '2,20p' "$0"; exit $EX_OK ;;
    *) _die $EX_USAGE "unknown argument: $1 (try --help)" ;;
  esac
done

# ---------------------------------------------------------------- platform
OS=$(uname -s | tr '[:upper:]' '[:lower:]')
ARCH=$(uname -m)

# Package manager, in the order a machine is likely to have one. Recorded rather than
# assumed, so the install lines we print are ones that will actually run here.
if _have brew;    then PKG=brew
elif _have apt-get; then PKG=apt
elif _have dnf;   then PKG=dnf
elif _have yum;   then PKG=yum
elif _have pacman; then PKG=pacman
else PKG=none
fi

# _install_cmd TOOL - the command that installs TOOL with this machine's package manager.
_install_cmd() {
  case "$PKG:$1" in
    brew:az)      printf 'brew install azure-cli' ;;
    apt:az)       printf 'curl -sL https://aka.ms/InstallAzureCLIDeb | sudo bash' ;;
    brew:rg)      printf 'brew install ripgrep' ;;
    apt:rg)       printf 'sudo apt-get install -y ripgrep' ;;
    brew:fd)      printf 'brew install fd' ;;
    apt:fd)       printf 'sudo apt-get install -y fd-find' ;;
    brew:*)       printf 'brew install %s' "$1" ;;
    apt:*)        printf 'sudo apt-get install -y %s' "$1" ;;
    dnf:*|yum:*)  printf 'sudo %s install -y %s' "$PKG" "$1" ;;
    pacman:*)     printf 'sudo pacman -S --noconfirm %s' "$1" ;;
    none:*)       printf 'no package manager detected; install %s manually' "$1" ;;
  esac
}

# ---------------------------------------------------------------- checks
CHECKS=$(_tmp checks); : > "$CHECKS"
MISSING=$(_tmp missing); : > "$MISSING"

# _check TOOL TIER MIN_VERSION
# tier: required (blocks) | provider (blocks only when that provider is in scope) | optional
_check() {
  _t=$1; _tier=$2; _min=${3:-}
  if _have "$_t"; then
    _v=$(_version "$_t" 2>/dev/null || printf 'unknown')
    if [ -n "$_min" ] && [ "$_v" != "unknown" ] && ! _vercmp "$_v" "$_min"; then
      printf '{"tool":"%s","tier":"%s","present":true,"version":"%s","min":"%s","ok":false,"install":"%s"}\n' \
        "$_t" "$_tier" "$_v" "$_min" "$(_install_cmd "$_t")" >> "$CHECKS"
      printf '%s\n' "$_t" >> "$MISSING"
    else
      printf '{"tool":"%s","tier":"%s","present":true,"version":"%s","ok":true}\n' \
        "$_t" "$_tier" "$_v" >> "$CHECKS"
    fi
  else
    printf '{"tool":"%s","tier":"%s","present":false,"ok":false,"install":"%s"}\n' \
      "$_t" "$_tier" "$(_install_cmd "$_t")" >> "$CHECKS"
    printf '%s\n' "$_t" >> "$MISSING"
  fi
}

# Hard requirements. The minimums are not arbitrary:
#   git 2.27  - --filter=blob:none partial clone, without which recon reads whole histories
#   jq  1.6   - ltrimstr, and the regex features the match key normalizer depends on
#   rg  13    - --json output, the only permitted source of line numbers in this system
_check git  required 2.27
_check jq   required 1.6
_check rg   required 13.0
_check curl required
_check awk  required
_check sed  required

# Provider CLIs. Required only when that provider is actually in scope.
for p in github gitlab azure; do
  case ",$PROVIDERS," in *",$p,"*) _tier=provider ;; *) _tier=optional ;; esac
  case "$p" in
    github) _check gh   "$_tier" ;;
    gitlab) _check glab "$_tier" ;;
    azure)  _check az   "$_tier" ;;
  esac
done

# Nice to have. Every one of these has a fallback in the scripts, so none of them block.
_check yq    optional
_check tokei optional
_check fd    optional
_check tree  optional

# ---------------------------------------------------------------- auth
AUTH=$(_tmp auth); : > "$AUTH"

# Auth probes never print a token and never echo command output that might contain one.
_check_auth() {
  case "$1" in
    github)
      if ! _have gh; then
        printf '{"provider":"github","cli":"gh","status":"cli-missing","fix":"%s"}\n' "$(_install_cmd gh)" >> "$AUTH"
      elif gh auth status >/dev/null 2>&1; then
        _scopes=$(gh auth status 2>&1 | sed -n 's/.*Token scopes: *//p' | head -1 | tr -d "'" || true)
        case "$_scopes" in
          *read:org*|*admin:org*) _ok=true; _note="scopes look sufficient" ;;
          *) _ok=false; _note="token is missing read:org, so organization repositories cannot be enumerated" ;;
        esac
        printf '{"provider":"github","cli":"gh","status":"authenticated","scopes_ok":%s,"note":"%s","fix":"gh auth refresh -s read:org"}\n' \
          "$_ok" "$_note" >> "$AUTH"
      else
        printf '{"provider":"github","cli":"gh","status":"unauthenticated","fix":"gh auth login --scopes read:org,repo   (or export GH_TOKEN)"}\n' >> "$AUTH"
      fi
      ;;
    gitlab)
      if ! _have glab; then
        printf '{"provider":"gitlab","cli":"glab","status":"cli-missing","fix":"%s"}\n' "$(_install_cmd glab)" >> "$AUTH"
      elif glab auth status >/dev/null 2>&1; then
        printf '{"provider":"gitlab","cli":"glab","status":"authenticated","scopes_ok":null,"note":"needs read_api and read_repository"}\n' >> "$AUTH"
      else
        printf '{"provider":"gitlab","cli":"glab","status":"unauthenticated","fix":"glab auth login   (or export GITLAB_TOKEN with read_api and read_repository)"}\n' >> "$AUTH"
      fi
      ;;
    azure)
      if ! _have az; then
        printf '{"provider":"azure","cli":"az","status":"cli-missing","fix":"%s && az extension add --name azure-devops"}\n' "$(_install_cmd az)" >> "$AUTH"
      elif ! az extension show --name azure-devops >/dev/null 2>&1; then
        printf '{"provider":"azure","cli":"az","status":"extension-missing","fix":"az extension add --name azure-devops"}\n' >> "$AUTH"
      elif [ -n "${AZURE_DEVOPS_EXT_PAT:-}" ] || az account show >/dev/null 2>&1; then
        printf '{"provider":"azure","cli":"az","status":"authenticated","scopes_ok":null,"note":"needs vso.code and vso.project"}\n' >> "$AUTH"
      else
        printf '{"provider":"azure","cli":"az","status":"unauthenticated","fix":"export AZURE_DEVOPS_EXT_PAT=... (scopes vso.code, vso.project)"}\n' >> "$AUTH"
      fi
      ;;
  esac
}

if [ -n "$PROVIDERS" ]; then
  echo "$PROVIDERS" | tr ',' '\n' | while read -r p; do
    [ -n "$p" ] && _check_auth "$p"
  done
fi

# ---------------------------------------------------------------- disk
# Blobless clones of a large organization add up. Reported rather than enforced, because the
# right threshold depends on how many repositories are in scope.
AVAIL_KB=$(df -Pk "$(_wiki_root)" 2>/dev/null | awk 'NR==2 {print $4}' || echo 0)

# ---------------------------------------------------------------- report
REPORT=$(jq -n \
  --slurpfile checks "$CHECKS" \
  --slurpfile auth "$AUTH" \
  --arg os "$OS" --arg arch "$ARCH" --arg pkg "$PKG" \
  --arg awkf "$(_awk_flavor)" --arg sha "$_SHA_IMPL" \
  --arg avail "$AVAIL_KB" --arg providers "$PROVIDERS" \
  --arg version "$WIKIFY_VERSION" '
  ($checks) as $c | ($auth) as $a
  | ($c | map(select(.ok == false and (.tier == "required" or .tier == "provider")))) as $blocking
  | ($a | map(select(.status != "authenticated"))) as $authblock
  | {
      wikify: $version,
      platform: {os: $os, arch: $arch, package_manager: $pkg, awk: $awkf,
                 sha256: (if $sha == "" then null else $sha end),
                 disk_available_kb: ($avail | tonumber? // 0)},
      providers_in_scope: (if $providers == "" then [] else ($providers | split(",")) end),
      checks: $c,
      auth: $a,
      blocking: {
        tools: ($blocking | map(.tool)),
        auth: ($authblock | map(.provider))
      },
      install_commands: ($blocking | map(.install) | map(select(. != null)) | unique),
      auth_commands: ($authblock | map(.fix) | map(select(. != null)) | unique),
      ok: (($blocking | length) == 0 and ($authblock | length) == 0)
    }')

printf '%s\n' "$REPORT"

# ---------------------------------------------------------------- human notes
if [ "$JSON_ONLY" != "1" ]; then
  _log ""
  _log "wikify preflight  ($OS/$ARCH, package manager: $PKG)"
  printf '%s' "$REPORT" | jq -r '
    (.checks[] | "  \(if .ok then "ok  " else "MISS" end) \(.tool)\(if .version then " " + .version else "" end)\(if .ok then "" else "   -> " + (.install // "?") end)"),
    (if (.auth | length) > 0 then "", "  auth:" else empty end),
    (.auth[] | "  \(if .status == "authenticated" then "ok  " else "MISS" end) \(.provider): \(.status)\(if .fix then "   -> " + .fix else "" end)")' >&2
  _log ""
fi

# ---------------------------------------------------------------- install
if [ "$DO_INSTALL" = "1" ]; then
  CMDS=$(printf '%s' "$REPORT" | jq -r '.install_commands[]?')
  if [ -z "$CMDS" ]; then
    _log "nothing to install."
  elif [ "$PKG" = "none" ]; then
    _die $EX_PRECOND "no package manager detected; install the listed tools manually"
  else
    printf '%s\n' "$CMDS" | while IFS= read -r c; do
      [ -n "$c" ] || continue
      _log "running: $c"
      sh -c "$c" >&2 || _warn "install failed: $c"
    done
    _log ""
    _log "re-run preflight.sh to confirm."
  fi
fi

# Auth is never auto-fixed. Even with --install, a missing credential stops the run: the
# alternative is a traversal that silently covers only part of the organization.
printf '%s' "$REPORT" | jq -e '.ok' >/dev/null 2>&1 || exit $EX_PRECOND
exit $EX_OK
