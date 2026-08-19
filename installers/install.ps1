# builders-os-skills installer (Windows). See README.md for usage.

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = `
  [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$Owner = 'emilianomonbuilders'
$Repo = 'builders-os-skills'
$ApiBase = "https://api.github.com/repos/$Owner/$Repo"
$CodeloadBase = "https://codeload.github.com/$Owner/$Repo"

$script:InstallerArguments = @($args)
$script:Branch = 'main'
$script:DevMode = $false
$script:SkillsRoot = ''
$script:TempDir = ''

function Step($title) { Write-Host ''; Write-Host "  $title" -ForegroundColor Cyan }
function Ok($msg)   { Write-Host ("  " + [char]0x2713 + " $msg") -ForegroundColor Green }
function Warn($msg) { Write-Host "  ! $msg" -ForegroundColor Yellow }
function Die($msg)  { throw "install.ps1: $msg" }

function Show-Usage { Write-Host 'See README.md for usage.' }

function Assert-GitRepositoryRoot {
  if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Die 'missing dependency: git' }

  $inside = & git rev-parse --is-inside-work-tree 2>$null
  if (-not $? -or ([string]$inside).Trim() -ne 'true') {
    Die 'the current directory is not a valid git repository.'
  }

  $root = & git rev-parse --show-toplevel 2>$null
  if (-not $? -or -not $root) { Die 'could not determine the git repository root.' }

  $rootPath = [IO.Path]::GetFullPath(([string]$root).Trim())
  $currentPath = [IO.Path]::GetFullPath((Get-Location).Path)
  if (-not [StringComparer]::OrdinalIgnoreCase.Equals($currentPath, $rootPath)) {
    Die "run this installer from the root of the git repository: $rootPath"
  }
}

function Resolve-Arguments($installerArgs) {
  $i = 0
  while ($i -lt $installerArgs.Count) {
    $a = [string]$installerArgs[$i]
    switch -Regex ($a) {
      '^-DevMode$' { $script:DevMode = $true }
      '^(-Help|-h|--help|/\?)$' { Show-Usage; exit 0 }
      default { Die "unsupported argument: $a (see -Help)" }
    }
    $i++
  }
}

# Only shown under -DevMode: production/homolog/local. Without -DevMode there's
# nothing meaningful to choose, so this returns 'production' with no prompt at all.
function Resolve-Source {
  if (-not $script:DevMode) { return 'production' }
  Write-Host ''
  Write-Host '  source' -ForegroundColor White
  Write-Host '    [1] production'
  Write-Host '    [2] homolog'
  Write-Host '    [3] local'
  $reply = Read-Host '  select [1]'
  if (-not $reply) { $reply = '1' }
  switch ($reply) {
    '1' { return 'production' }
    '2' { return 'homolog' }
    '3' { return 'local' }
    default { Die "invalid selection: $reply" }
  }
}

# --- GitHub access ------------------------------------------------------------
function Invoke-GitHubRequest($Uri) {
  $headers = @{}
  if ($env:GITHUB_TOKEN) { $headers['Authorization'] = "Bearer $($env:GITHUB_TOKEN)" }
  try {
    return Invoke-RestMethod -Uri $Uri -Headers $headers -ErrorAction Stop
  } catch {
    $resp = $_.Exception.Response
    if ($resp) {
      $status = [int]$resp.StatusCode
      $body = ''
      try {
        $reader = New-Object IO.StreamReader($resp.GetResponseStream())
        $body = $reader.ReadToEnd()
      } catch { }
      if ($status -eq 404) {
        Die "branch '$script:Branch' (or src/skills) not found in $Owner/$Repo."
      }
      if ($status -eq 403) {
        if ($body -match '(?i)rate limit') {
          Die 'GitHub API rate limit exceeded for unauthenticated requests (~60/hr). Wait an hour, or set GITHUB_TOKEN and re-run.'
        }
        Die 'GitHub API request forbidden (HTTP 403).'
      }
      Die "GitHub API request failed (HTTP $status)."
    }
    Die "failed to reach the GitHub API — check your network connection. ($($_.Exception.Message))"
  }
}

# One API call, ever: lists the skill directories under src/skills on the chosen branch.
function Get-AvailableSkills {
  $items = Invoke-GitHubRequest "$ApiBase/contents/src/skills?ref=$script:Branch"
  $items | Where-Object { $_.type -eq 'dir' } | ForEach-Object { $_.name }
}

# -DevMode: resolve SkillsRoot from this script's own location instead of GitHub.
# $PSScriptRoot is empty when the script runs via `iex` on piped content — exactly
# the case to reject, since there's no local file path to resolve against.
function Resolve-LocalSkillsRoot {
  if (-not $PSScriptRoot) {
    Die '-DevMode requires running install.ps1 from a local file (not via irm | iex).'
  }
  $root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\src\skills'))
  if (-not (Test-Path $root)) {
    Die "src/skills not found next to the installer script ($root) — is this running from a checkout of $Owner/$Repo?"
  }
  $script:SkillsRoot = $root
}

function Get-AvailableSkillsLocal {
  Get-ChildItem -Path $script:SkillsRoot -Directory | ForEach-Object { $_.Name } | Sort-Object
}

function Select-Skill($Available) {
  $names = @($Available)
  if ($names.Count -eq 0) { Die 'no skills found under src/skills.' }

  Write-Host ''
  Write-Host '  available skills' -ForegroundColor White
  for ($i = 0; $i -lt $names.Count; $i++) { Write-Host ("    [{0}] {1}" -f ($i + 1), $names[$i]) }
  $reply = Read-Host '  select skill(s)'
  if (-not $reply) { Die 'no skill selected.' }
  if ($reply -eq 'all') { return $names }

  $chosen = @()
  foreach ($idx in ($reply -split ',' | ForEach-Object { $_.Trim() })) {
    if ($idx -notmatch '^[0-9]+$') { Die "invalid selection: $idx" }
    $n = [int]$idx
    if ($n -lt 1 -or $n -gt $names.Count) { Die "invalid selection: $idx" }
    $chosen += $names[$n - 1]
  }
  return $chosen
}

# --- agent detection + selection ---------------------------------------------
function Detect-Providers {
  $found = @()
  if ((Test-Path '.claude') -or (Test-Path 'CLAUDE.md') -or (Test-Path '.mcp.json')) { $found += 'claude' }
  if ((Test-Path '.vscode') -or (Test-Path '.github/copilot-instructions.md')) { $found += 'copilot' }
  if ($found.Count -eq 0) { $found = @('claude') }
  return $found
}

# Genuine multi-select via comma-separated indices (mirrors Select-Skill's own idiom) —
# not a fixed third "both" option. Detection pre-checks boxes; pressing enter with no
# input accepts whatever is shown as checked, same as the bash installer's checkbox menu.
function Resolve-Providers {
  $names = @('claude', 'copilot')
  $descriptions = @{
    claude  = '.claude/skills/<name>/'
    copilot = '.github/skills/<name>/ + .github/agents/<name>.agent.md'
  }
  $detected = @(Detect-Providers)

  Write-Host ''
  Write-Host '  target agent(s)' -ForegroundColor White
  for ($i = 0; $i -lt $names.Count; $i++) {
    $mark = if ($detected -contains $names[$i]) { '[x]' } else { '[ ]' }
    Write-Host ("    [{0}] {1} {2,-8} {3}" -f ($i + 1), $mark, $names[$i], $descriptions[$names[$i]])
  }
  $defaultIdx = ($detected | ForEach-Object { [array]::IndexOf($names, $_) + 1 }) -join ','
  $reply = Read-Host "  select (comma-separated, or 'all') [$defaultIdx]"
  if (-not $reply) { $reply = $defaultIdx }
  if ($reply -eq 'all') { return $names }

  $chosen = @()
  foreach ($idx in ($reply -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
    if ($idx -notmatch '^[0-9]+$') { Die "invalid selection: $idx" }
    $n = [int]$idx
    if ($n -lt 1 -or $n -gt $names.Count) { Die "invalid selection: $idx" }
    if ($chosen -notcontains $names[$n - 1]) { $chosen += $names[$n - 1] }
  }
  if ($chosen.Count -eq 0) { Die 'no agent selected.' }
  return $chosen
}

# --- file transfer ------------------------------------------------------------
# One HTTP request total, regardless of how many skills/agents were chosen:
# download the whole-repo archive, extract it fully to a scratch dir, then
# plain-copy just the chosen skill's subtree out of it. Expand-Archive has no
# partial-extraction mode, so this "extract all, then copy the one subtree" is
# the uniform recipe used on both the bash and PowerShell side.
function Get-SkillArchive {
  $script:TempDir = Join-Path ([IO.Path]::GetTempPath()) ([IO.Path]::GetRandomFileName())
  New-Item -ItemType Directory -Path $script:TempDir | Out-Null
  $archive = Join-Path $script:TempDir 'src.zip'

  $headers = @{}
  if ($env:GITHUB_TOKEN) { $headers['Authorization'] = "Bearer $($env:GITHUB_TOKEN)" }
  try {
    Invoke-WebRequest -Uri "$CodeloadBase/zip/refs/heads/$script:Branch" -Headers $headers -OutFile $archive -ErrorAction Stop
  } catch {
    Die "failed to download $Owner/$Repo@$script:Branch from codeload — check the branch exists."
  }

  $extractDir = Join-Path $script:TempDir 'extract'
  New-Item -ItemType Directory -Path $extractDir | Out-Null
  Expand-Archive -Path $archive -DestinationPath $extractDir -Force

  $top = Get-ChildItem -Path $extractDir -Directory | Select-Object -First 1
  if (-not $top) { Die 'downloaded archive did not contain a top-level directory.' }
  $script:SkillsRoot = Join-Path $top.FullName 'src/skills'
}

# --- SKILL.md frontmatter (two scalar fields, no YAML parser needed) --------
function Get-SkillField($SkillMdPath, $Field) {
  $dashCount = 0
  foreach ($line in Get-Content $SkillMdPath) {
    if ($line -match '^---\s*$') {
      $dashCount++
      if ($dashCount -ge 2) { break }
      continue
    }
    if ($dashCount -eq 1 -and $line -match "^${Field}:\s*(.*)$") { return $Matches[1] }
  }
  return ''
}

function Write-TextFile($Path, $Text) {
  $full = [IO.Path]::GetFullPath((Join-Path (Get-Location).Path $Path))
  $dir = Split-Path $full -Parent
  if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  # [IO.File]::WriteAllText avoids the BOM that Set-Content -Encoding UTF8 adds
  # in Windows PowerShell 5.1, which would corrupt the YAML frontmatter's '---'.
  [IO.File]::WriteAllText($full, $Text)
}

# --- installers per agent ------------------------------------------------------
function Install-ClaudeCode($Skill) {
  $src = Join-Path $script:SkillsRoot $Skill
  if (-not (Test-Path $src)) { Die "skill '$Skill' not found under $script:SkillsRoot." }
  $dest = Get-SkillField (Join-Path $src 'SKILL.md') 'name'
  if (-not $dest) { $dest = $Skill }

  $target = ".claude/skills/$dest"
  if (Test-Path $target) { Remove-Item $target -Recurse -Force }
  New-Item -ItemType Directory -Path '.claude/skills' -Force | Out-Null
  Copy-Item $src $target -Recurse

  Ok "claude-code: .claude/skills/$dest/"
  return $dest
}

function Install-Copilot($Skill) {
  $src = Join-Path $script:SkillsRoot $Skill
  if (-not (Test-Path $src)) { Die "skill '$Skill' not found under $script:SkillsRoot." }
  $dest = Get-SkillField (Join-Path $src 'SKILL.md') 'name'
  if (-not $dest) { $dest = $Skill }

  $target = ".github/skills/$dest"
  if (Test-Path $target) { Remove-Item $target -Recurse -Force }
  New-Item -ItemType Directory -Path '.github/skills' -Force | Out-Null
  Copy-Item $src $target -Recurse

  $desc = Get-SkillField (Join-Path $src 'SKILL.md') 'description'
  New-CopilotAgentMd $dest $desc

  Ok "copilot: .github/skills/$dest/ + .github/agents/$dest.agent.md"
  return $dest
}

function New-CopilotAgentMd($Dest, $Description) {
  $descYaml = $Description -replace "'", "''"
  $body = @"
---
name: $Dest
description: '$descYaml'
---

This agent runs the **$Dest** skill installed at ``.github/skills/$Dest/``.

Read ``.github/skills/$Dest/SKILL.md`` first — it is the authoritative operating manual and
run order for this skill. Execute the scripts under ``.github/skills/$Dest/scripts/`` exactly
as that file describes; do not reimplement them.

Invoke this agent via the Copilot CLI's ``/agent`` picker (choose ``$Dest`` from the list) or
``copilot --agent $Dest --prompt "..."``. There is no bare ``/$Dest`` shorthand.

Managed by the builders-os-skills installer — re-running it overwrites this file and the
``.github/skills/$Dest/`` directory, so don't hand-edit them here.
"@
  Write-TextFile ".github/agents/$Dest.agent.md" $body
}

# --- main ----------------------------------------------------------------------
function Main {
  Resolve-Arguments $script:InstallerArguments
  Assert-GitRepositoryRoot

  Step 'builders-os-skills installer'
  Write-Host "  target: $(Get-Location)" -ForegroundColor DarkGray

  $sourceChoice = Resolve-Source
  switch ($sourceChoice) {
    'production' { $script:Branch = 'main' }
    'homolog'    { $script:Branch = 'release' }
  }

  if ($sourceChoice -eq 'local') {
    Resolve-LocalSkillsRoot
    Write-Host "  source: $script:SkillsRoot" -ForegroundColor DarkGray
    $available = @(Get-AvailableSkillsLocal)
  } else {
    Write-Host "  repo:   $Owner/$Repo@$script:Branch" -ForegroundColor DarkGray
    $available = @(Get-AvailableSkills)
  }

  $skills = @(Select-Skill $available)
  $providers = @(Resolve-Providers)
  Write-Host ("  agents:  " + ($providers -join ' ')) -ForegroundColor DarkGray

  if ($sourceChoice -ne 'local') {
    Step 'Downloading'
    Get-SkillArchive
  }

  Step 'Installing'
  foreach ($skill in $skills) {
    foreach ($provider in $providers) {
      if ($provider -eq 'claude') { Install-ClaudeCode $skill | Out-Null }
      elseif ($provider -eq 'copilot') { Install-Copilot $skill | Out-Null }
    }
  }

  Write-Host ''
  Write-Host ('  ' + [char]0x2713 + ' done.') -ForegroundColor Green
}

try {
  Main
} finally {
  if ($script:TempDir -and (Test-Path $script:TempDir)) {
    Remove-Item $script:TempDir -Recurse -Force -ErrorAction SilentlyContinue
  }
}
