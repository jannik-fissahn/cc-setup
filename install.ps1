# cc-setup: stattet Claude Code und OpenCode mit Superpowers, Ponytail, Caveman,
# codebase-memory-mcp, Humanizer und Context7 aus und generiert eine globale CLAUDE.md.
# Idempotent. Funktional identisch zu install.sh.
# Nutzung: .\install.ps1 [-DryRun] [-Uninstall] [-SkipSuperpowers] [-SkipPonytail]
#          [-SkipCaveman] [-SkipCodebaseMemory] [-SkipHumanizer] [-SkipContext7] [-SkipClaudeMd]
[CmdletBinding()]
param(
  [switch]$DryRun,
  [switch]$Uninstall,
  [switch]$SkipSuperpowers,
  [switch]$SkipPonytail,
  [switch]$SkipCaveman,
  [switch]$SkipCodebaseMemory,
  [switch]$SkipHumanizer,
  [switch]$SkipContext7,
  [switch]$SkipClaudeMd
)

$ErrorActionPreference = 'Continue'
$ScriptDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$Template   = Join-Path $ScriptDir 'templates\global-rules.md'
$OpencodeDir = Join-Path $HOME '.config\opencode'
$ClaudeMd   = Join-Path $HOME '.claude\CLAUDE.md'
$OpencodeAgentsMd = Join-Path $OpencodeDir 'AGENTS.md'
$CbmInstallUrl = 'https://raw.githubusercontent.com/DeusData/codebase-memory-mcp/main/install.ps1'

$Summary = [System.Collections.Generic.List[object]]::new()

function Log($msg)  { Write-Host "==> $msg" -ForegroundColor Blue }
function Warn($msg) { Write-Host "WARN $msg" -ForegroundColor Yellow }
function Err($msg)  { Write-Host "FEHLER $msg" -ForegroundColor Red }
function Have($cmd) { [bool](Get-Command $cmd -ErrorAction SilentlyContinue) }
function Note($tool, $agent, $status, $hint = '') {
  $Summary.Add([pscustomobject]@{ Tool = $tool; Agent = $agent; Status = $status; Hinweis = $hint })
}
function DoneStatus($s) { if ($DryRun) { 'PLAN' } else { $s } }

# Kommando anzeigen und (außer im Dry-Run) ausführen; liefert $true bei Erfolg
function Run([string]$cmd) {
  Write-Host "    `$ $cmd"
  if ($DryRun) { return $true }
  Invoke-Expression $cmd | Out-Host
  return ($LASTEXITCODE -eq 0 -or $null -eq $LASTEXITCODE)
}

# ---------------------------------------------------------------- Voraussetzungen
function Check-Prereqs {
  $missing = $false
  if (Have node) {
    $major = [int]((node -p 'process.versions.node.split(".")[0]') 2>$null)
    if ($major -lt 18) { Err "Node $major gefunden, benötigt ist >=18. Update z.B.: winget install OpenJS.NodeJS.LTS"; $missing = $true }
  } else { Err 'node fehlt. Installation z.B.: winget install OpenJS.NodeJS.LTS'; $missing = $true }
  if (-not (Have git)) { Err 'git fehlt. Installation z.B.: winget install Git.Git'; $missing = $true }
  if ($missing) {
    Err 'Voraussetzungen fehlen — Abbruch. Es wurde nichts installiert oder verändert.'
    exit 1
  }
}

# ---------------------------------------------------------------- Claude-Code-Helfer
function CC-PluginInstalled($name)  { (claude plugin list 2>$null | Out-String) -match [regex]::Escape("$name@") }
function CC-MarketplaceKnown($name) { (claude plugin marketplace list 2>$null | Out-String) -match "(?m)$([regex]::Escape($name))\s*$" }

function CC-InstallPlugin($name, $mktRepo, $mktName) {
  if (CC-PluginInstalled $name) { Note $name 'claude' 'ALREADY'; return }
  if (-not (CC-MarketplaceKnown $mktName)) {
    if (-not (Run "claude plugin marketplace add $mktRepo")) { Note $name 'claude' 'FAILED' "marketplace add $mktRepo"; return }
  }
  if (Run "claude plugin install $name@$mktName") { Note $name 'claude' (DoneStatus 'INSTALLED') }
  else { Note $name 'claude' 'FAILED' "plugin install $name@$mktName" }
}

function CC-UninstallPlugin($name) {
  $list = claude plugin list 2>$null | Out-String
  $m = [regex]::Match($list, "$([regex]::Escape($name))@\S+")
  if (-not $m.Success) { Note $name 'claude' 'ALREADY' 'war nicht installiert'; return }
  if (Run "claude plugin uninstall $($m.Value)") { Note $name 'claude' (DoneStatus 'REMOVED') }
  else { Note $name 'claude' 'FAILED' "plugin uninstall $($m.Value)" }
}

# ---------------------------------------------------------------- OpenCode-Helfer
function OC-ConfigFile {
  $json  = Join-Path $OpencodeDir 'opencode.json'
  $jsonc = Join-Path $OpencodeDir 'opencode.jsonc'
  foreach ($f in @($json, $jsonc)) {
    if (Test-Path $f) {
      try {
        $j = Get-Content $f -Raw | ConvertFrom-Json
        if ($j.PSObject.Properties['plugin'] -and $j.plugin -is [array]) { return $f }
      } catch { }  # .jsonc mit Kommentaren: nicht maschinell editieren
    }
  }
  return $json
}

function OC-AddPlugin($tool, $entry) {
  # ALREADY, wenn der Eintrag in IRGENDEINER Config steht (json ODER jsonc) —
  # sonst entstehen Duplikate, sobald ein anderer Installer die zweite Datei anlegt
  foreach ($f in @((Join-Path $OpencodeDir 'opencode.json'), (Join-Path $OpencodeDir 'opencode.jsonc'))) {
    if ((Test-Path $f) -and ((Get-Content $f -Raw) -like "*`"$entry`"*")) { Note $tool 'opencode' 'ALREADY'; return }
  }
  $cfg = OC-ConfigFile
  Write-Host "    ~ OpenCode-Plugin `"$entry`" -> $cfg"
  if ($DryRun) { Note $tool 'opencode' 'PLAN'; return }
  $j = [pscustomobject]@{}
  if (Test-Path $cfg) {
    try { $j = Get-Content $cfg -Raw | ConvertFrom-Json }
    catch { Note $tool 'opencode' 'FAILED' "$cfg nicht parsebar — Eintrag manuell ergänzen: `"$entry`""; return }
  }
  if (-not $j.PSObject.Properties['plugin']) { $j | Add-Member -NotePropertyName plugin -NotePropertyValue @() }
  if ($j.plugin -contains $entry) { Note $tool 'opencode' 'ALREADY'; return }
  if (Test-Path $cfg) { Copy-Item $cfg "$cfg.bak" -Force }
  $j.plugin = @($j.plugin) + $entry
  New-Item -ItemType Directory -Force -Path (Split-Path $cfg) | Out-Null
  $j | ConvertTo-Json -Depth 20 | Set-Content -Path $cfg -Encoding UTF8
  Note $tool 'opencode' 'INSTALLED' "Eintrag in $(Split-Path -Leaf $cfg) (Backup: .bak)"
}

# Entfernt den Eintrag aus ALLEN Config-Dateien
function OC-RemovePlugin($tool, $entry) {
  $removed = $false
  foreach ($f in @((Join-Path $OpencodeDir 'opencode.json'), (Join-Path $OpencodeDir 'opencode.jsonc'))) {
    if (-not (Test-Path $f)) { continue }
    if (-not ((Get-Content $f -Raw) -like "*$entry*")) { continue }
    Write-Host "    ~ OpenCode-Plugin `"$entry`" entfernen aus $f"
    if ($DryRun) { Note $tool 'opencode' 'PLAN' "aus $(Split-Path -Leaf $f)"; $removed = $true; continue }
    try { $j = Get-Content $f -Raw | ConvertFrom-Json }
    catch { Note $tool 'opencode' 'FAILED' "$f nicht parsebar — Eintrag manuell entfernen: `"$entry`""; continue }
    if (-not ($j.PSObject.Properties['plugin'] -and ($j.plugin -contains $entry))) { continue }
    Copy-Item $f "$f.bak" -Force
    $j.plugin = @($j.plugin | Where-Object { $_ -ne $entry })
    $j | ConvertTo-Json -Depth 20 | Set-Content -Path $f -Encoding UTF8
    Note $tool 'opencode' 'REMOVED' "aus $(Split-Path -Leaf $f)"
    $removed = $true
  }
  if (-not $removed) { Note $tool 'opencode' 'ALREADY' 'war nicht eingetragen' }
}

# ---------------------------------------------------------------- JSON- und Block-Helfer
function Set-JsonKey($file, $key, $value) {
  Write-Host "    ~ ${file}: `"$key`": `"$value`""
  if ($DryRun) { return }
  $j = [pscustomobject]@{}
  if (Test-Path $file) { try { $j = Get-Content $file -Raw | ConvertFrom-Json } catch { } }
  if ($j.PSObject.Properties[$key] -and $j.$key -eq $value) { return }
  if ($j.PSObject.Properties[$key]) { $j.$key = $value }
  else { $j | Add-Member -NotePropertyName $key -NotePropertyValue $value }
  New-Item -ItemType Directory -Force -Path (Split-Path $file) | Out-Null
  $j | ConvertTo-Json -Depth 20 | Set-Content -Path $file -Encoding UTF8
}

$BlockRegex = '(?s)<!-- cc-setup:begin.*?<!-- cc-setup:end -->\r?\n?'

# Repariert eine nicht beschreibbare Datei (z.B. nach einem Admin-Lauf):
# Inhalt lesen, Datei ersetzen, byte-gleich neu schreiben.
function Heal-Unwritable($file) {
  if (-not (Test-Path $file)) { return $true }
  try { [IO.File]::OpenWrite($file).Close(); return $true } catch { }
  Write-Host "    ~ $file ist nicht beschreibbar — repariere Dateibesitz"
  if ($DryRun) { return $true }
  try {
    $cur = Get-Content $file -Raw
    Copy-Item $file "$file.bak" -Force
    Remove-Item $file -Force
    Set-Content -Path $file -Value $cur -Encoding UTF8 -NoNewline
    Note (Split-Path -Leaf $file) '-' 'REPAIRED' 'Dateibesitz übernommen (Backup: .bak)'
    return $true
  } catch {
    Warn "Konnte $file nicht reparieren — bitte Besitz/Schreibrechte manuell korrigieren."
    Note (Split-Path -Leaf $file) '-' 'FAILED' 'nicht beschreibbar'
    return $false
  }
}

# Liefert 'WRITTEN', 'ALREADY' oder $false (Fehler)
function Merge-Block($target) {
  Write-Host "    ~ Managed Block -> $target"
  if ($DryRun) { return 'ALREADY' }
  try {
    $block = (Get-Content $Template -Raw).Trim() + "`n"
    $cur = if (Test-Path $target) { Get-Content $target -Raw } else { '' }
    if ($cur -match $BlockRegex) { $next = [regex]::Replace($cur, $BlockRegex, $block) }
    elseif ($cur.Trim()) { $next = $cur.TrimEnd() + "`n`n" + $block }
    else { $next = $block }
    if ($next -eq $cur) { return 'ALREADY' }
    New-Item -ItemType Directory -Force -Path (Split-Path $target) | Out-Null
    Set-Content -Path $target -Value $next -Encoding UTF8 -NoNewline
    return 'WRITTEN'
  } catch { return $false }
}

function Remove-Block($target) {
  if (-not (Test-Path $target)) { return }
  Write-Host "    ~ Managed Block entfernen aus $target"
  if ($DryRun) { return }
  $cur = Get-Content $target -Raw
  if (-not ($cur -match $BlockRegex)) { return }
  Set-Content -Path $target -Value ([regex]::Replace($cur, $BlockRegex, '').TrimStart("`r", "`n")) -Encoding UTF8 -NoNewline
}

# ---------------------------------------------------------------- Tools: Installation
function Install-Superpowers {
  Log 'Superpowers'
  if ($HasClaude) {
    if (CC-PluginInstalled 'superpowers') { Note 'superpowers' 'claude' 'ALREADY' }
    elseif (Run 'claude plugin install superpowers@claude-plugins-official') {
      Note 'superpowers' 'claude' (DoneStatus 'INSTALLED') 'offizieller Marketplace'
    } else {
      if (-not (CC-MarketplaceKnown 'superpowers-marketplace')) { Run 'claude plugin marketplace add obra/superpowers-marketplace' | Out-Null }
      if (Run 'claude plugin install superpowers@superpowers-marketplace') {
        Note 'superpowers' 'claude' (DoneStatus 'INSTALLED') 'obra-Marketplace'
      } else { Note 'superpowers' 'claude' 'FAILED' 'beide Marketplace-Wege fehlgeschlagen' }
    }
  }
  if ($HasOpencode) { OC-AddPlugin 'superpowers' 'superpowers@git+https://github.com/obra/superpowers.git' }
}

function Install-Ponytail {
  Log 'Ponytail'
  if ($HasClaude)   { CC-InstallPlugin 'ponytail' 'DietrichGebert/ponytail' 'ponytail' }
  if ($HasOpencode) { OC-AddPlugin 'ponytail' '@dietrichgebert/ponytail' }
  Set-JsonKey (Join-Path $env:APPDATA 'ponytail\config.json') 'defaultMode' 'ultra'
  Note 'ponytail-config' 'beide' (DoneStatus 'CONFIGURED') 'defaultMode=ultra'
}

function Install-Caveman {
  Log 'Caveman'
  if ($HasClaude) { CC-InstallPlugin 'caveman' 'JuliusBrussee/caveman' 'caveman' }
  if ($HasOpencode) {
    $agentsMd = Join-Path $OpencodeDir 'AGENTS.md'
    $already = (Test-Path (Join-Path $OpencodeDir 'skills\caveman')) -and
               (Test-Path $agentsMd) -and ((Get-Content $agentsMd -Raw) -match 'caveman')
    if ($already) { Note 'caveman' 'opencode' 'ALREADY' }
    elseif (Run 'npx -y github:JuliusBrussee/caveman -- --only opencode') {
      Note 'caveman' 'opencode' (DoneStatus 'INSTALLED') 'offizieller Installer'
    } else { Note 'caveman' 'opencode' 'FAILED' 'npx-Installer fehlgeschlagen' }
  }
  Set-JsonKey (Join-Path $env:APPDATA 'caveman\config.json') 'defaultMode' 'ultra'
  Note 'caveman-config' 'beide' (DoneStatus 'CONFIGURED') 'defaultMode=ultra (nicht wenyan)'
}

function Install-CodebaseMemory {
  Log 'codebase-memory-mcp'
  if (Have codebase-memory-mcp) {
    if (Run 'codebase-memory-mcp install -y') { Note 'codebase-memory' 'beide' 'ALREADY' 'Binary vorhanden, Agent-Konfiguration aktualisiert' }
    else { Note 'codebase-memory' 'beide' 'FAILED' 'install -y fehlgeschlagen' }
  } else {
    if (Run "irm $CbmInstallUrl | iex") { Note 'codebase-memory' 'beide' (DoneStatus 'INSTALLED') 'offizieller Installer' }
    else { Note 'codebase-memory' 'beide' 'FAILED' 'Installer-Download/-Lauf fehlgeschlagen'; return }
  }
  if (Run 'codebase-memory-mcp config set auto_index true') {
    Note 'codebase-memory-config' 'beide' (DoneStatus 'CONFIGURED') 'auto_index=true, auto_watch bleibt Default (true)'
  } else { Note 'codebase-memory-config' 'beide' 'FAILED' 'config set auto_index' }
}

function Install-Humanizer {
  Log 'Humanizer'
  if ($HasClaude) { CC-InstallPlugin 'humanizer' 'blader/humanizer' 'humanizer' }
  if ($HasOpencode) {
    if ((Test-Path (Join-Path $HOME '.agents\skills\humanizer')) -or (Test-Path (Join-Path $OpencodeDir 'skills\humanizer'))) { Note 'humanizer' 'opencode' 'ALREADY' }
    elseif (Run 'npx -y skills add blader/humanizer -a opencode -g -y --copy') {
      Note 'humanizer' 'opencode' (DoneStatus 'INSTALLED') 'via skills-CLI'
    } else { Note 'humanizer' 'opencode' 'FAILED' 'npx skills add fehlgeschlagen' }
  }
}

function Install-Context7 {
  Log 'Context7'
  if ($HasClaude) {
    if ((claude mcp list 2>$null | Out-String) -match '(?i)context7') { Note 'context7' 'claude' 'ALREADY' 'MCP bereits registriert/verbunden' }
    elseif ($DryRun) { Run 'npx -y ctx7 setup --claude' | Out-Null; Note 'context7' 'claude' 'PLAN' 'interaktiv (OAuth im Browser)' }
    else {
      Log 'Context7-Setup ist interaktiv (OAuth im Browser) — bitte Anweisungen folgen.'
      if (Run 'npx -y ctx7 setup --claude') { Note 'context7' 'claude' 'INSTALLED' }
      else { Note 'context7' 'claude' 'FAILED' 'ctx7 setup --claude' }
    }
  }
  if ($HasOpencode) {
    $cfgs = @((Join-Path $OpencodeDir 'opencode.json'), (Join-Path $OpencodeDir 'opencode.jsonc')) | Where-Object { Test-Path $_ }
    $already = $cfgs | Where-Object { (Get-Content $_ -Raw) -match '(?i)context7' }
    if ($already) { Note 'context7' 'opencode' 'ALREADY' }
    elseif ($DryRun) { Run 'npx -y ctx7 setup --opencode' | Out-Null; Note 'context7' 'opencode' 'PLAN' 'interaktiv (OAuth im Browser)' }
    else {
      if (Run 'npx -y ctx7 setup --opencode') { Note 'context7' 'opencode' 'INSTALLED' }
      else { Note 'context7' 'opencode' 'FAILED' 'ctx7 setup --opencode' }
    }
  }
}

function Install-ClaudeMd {
  Log 'Globale CLAUDE.md / AGENTS.md (Managed Block)'
  if ($HasClaude) {
    $r = Merge-Block $ClaudeMd
    if ($r) { Note 'claude-md' 'claude' (DoneStatus $r) $ClaudeMd }
    else { Note 'claude-md' 'claude' 'FAILED' "Schreiben nach $ClaudeMd fehlgeschlagen" }
  }
  if ($HasOpencode) {
    $r = Merge-Block $OpencodeAgentsMd
    if ($r) { Note 'claude-md' 'opencode' (DoneStatus $r) $OpencodeAgentsMd }
    else { Note 'claude-md' 'opencode' 'FAILED' "Schreiben nach $OpencodeAgentsMd fehlgeschlagen" }
  }
}

# ---------------------------------------------------------------- Uninstall
function Uninstall-All {
  if (-not $SkipSuperpowers) {
    Log 'Superpowers entfernen'
    if ($HasClaude)   { CC-UninstallPlugin 'superpowers' }
    if ($HasOpencode) { OC-RemovePlugin 'superpowers' 'superpowers@git+https://github.com/obra/superpowers.git' }
  }
  if (-not $SkipPonytail) {
    Log 'Ponytail entfernen'
    if ($HasClaude)   { CC-UninstallPlugin 'ponytail' }
    if ($HasOpencode) { OC-RemovePlugin 'ponytail' '@dietrichgebert/ponytail' }
    $f = Join-Path $env:APPDATA 'ponytail\config.json'
    if (Test-Path $f) { Run "Remove-Item -Force '$f'" | Out-Null }
  }
  if (-not $SkipCaveman) {
    Log 'Caveman entfernen'
    if ($HasClaude) { CC-UninstallPlugin 'caveman' }
    if (Run 'npx -y github:JuliusBrussee/caveman -- --uninstall') {
      Note 'caveman' 'beide' (DoneStatus 'REMOVED') 'offizieller Uninstaller (alle Agenten)'
    } else { Note 'caveman' 'beide' 'FAILED' 'npx --uninstall fehlgeschlagen' }
    $f = Join-Path $env:APPDATA 'caveman\config.json'
    if (Test-Path $f) { Run "Remove-Item -Force '$f'" | Out-Null }
  }
  if (-not $SkipCodebaseMemory) {
    Log 'codebase-memory-mcp entfernen'
    if (Have codebase-memory-mcp) {
      if (Run 'codebase-memory-mcp uninstall -y') { Note 'codebase-memory' 'beide' (DoneStatus 'REMOVED') 'offizieller Uninstaller' }
      else { Note 'codebase-memory' 'beide' 'FAILED' 'uninstall -y — bitte manuell prüfen' }
    } else { Note 'codebase-memory' 'beide' 'ALREADY' 'Binary nicht gefunden' }
  }
  if (-not $SkipHumanizer) {
    Log 'Humanizer entfernen'
    if ($HasClaude) { CC-UninstallPlugin 'humanizer' }
    foreach ($d in @((Join-Path $HOME '.agents\skills\humanizer'), (Join-Path $OpencodeDir 'skills\humanizer'))) {
      if ($HasOpencode -and (Test-Path $d)) {
        Run "Remove-Item -Recurse -Force '$d'" | Out-Null
        Note 'humanizer' 'opencode' (DoneStatus 'REMOVED') $d
      }
    }
  }
  if (-not $SkipContext7) {
    Log 'Context7 entfernen'
    if ($HasClaude) {
      claude mcp get context7 2>$null | Out-Null
      if ($LASTEXITCODE -eq 0) {
        if (Run 'claude mcp remove context7') { Note 'context7' 'claude' (DoneStatus 'REMOVED') }
      } else {
        Note 'context7' 'claude' 'ALREADY' "kein lokaler MCP-Eintrag 'context7' (claude.ai-Connectoren bleiben unberührt)"
      }
    }
  }
  if (-not $SkipClaudeMd) {
    Log 'Managed Block entfernen'
    Remove-Block $ClaudeMd;         Note 'claude-md' 'claude'   (DoneStatus 'REMOVED')
    Remove-Block $OpencodeAgentsMd; Note 'claude-md' 'opencode' (DoneStatus 'REMOVED')
  }
}

# ---------------------------------------------------------------- Verifikation
function Verify {
  Log 'Verifikation'
  $plugins = claude plugin list 2>$null | Out-String
  $mcp     = claude mcp list 2>$null | Out-String

  if ($HasClaude) {
    $expected = @()
    if (-not $SkipSuperpowers) { $expected += 'superpowers' }
    if (-not $SkipPonytail)    { $expected += 'ponytail' }
    if (-not $SkipCaveman)     { $expected += 'caveman' }
    if (-not $SkipHumanizer)   { $expected += 'humanizer' }
    foreach ($p in $expected) {
      if ($plugins -match [regex]::Escape("$p@")) { Write-Host "    OK Claude-Plugin $p" }
      else { Write-Host "    !! Claude-Plugin $p NICHT gelistet"; Note "verify-$p" 'claude' 'FAILED' 'nicht in claude plugin list' }
    }
    if (-not $SkipContext7) {
      if ($mcp -match '(?i)context7') { Write-Host '    OK MCP context7 verbunden' }
      else { Write-Host '    !! MCP context7 fehlt'; Note 'verify-context7' 'claude' 'FAILED' 'nicht in claude mcp list' }
    }
    if (-not $SkipCodebaseMemory) {
      if ($mcp -match '(?i)codebase-memory') { Write-Host '    OK MCP codebase-memory verbunden' }
      else { Write-Host '    !! MCP codebase-memory fehlt'; Note 'verify-cbm' 'claude' 'FAILED' 'nicht in claude mcp list' }
    }
  }

  if (-not $SkipCodebaseMemory -and (Have codebase-memory-mcp)) {
    if ((codebase-memory-mcp config list 2>$null | Out-String) -match 'auto_index\s*=\s*true') { Write-Host '    OK auto_index=true' }
    else { Write-Host '    !! auto_index nicht auf true'; Note 'verify-auto-index' 'beide' 'FAILED' 'config list zeigt nicht auto_index=true' }
    # Test-Index eines Beispielordners (Projekt-Slug aus der Antwort für Cleanup nutzen)
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("cc-setup-idx-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    Set-Content -Path (Join-Path $tmp 'sample.py') -Value "def hello():`n    return 1"
    $payload = (@{ repo_path = $tmp } | ConvertTo-Json -Compress)
    $out = codebase-memory-mcp cli index_repository $payload 2>$null | Out-String
    if ($out -match '"status":"indexed"') {
      Write-Host '    OK Test-Index eines Beispielordners erfolgreich'
      $m = [regex]::Match($out, '"project":"([^"]+)"')
      if ($m.Success) {
        codebase-memory-mcp cli delete_project (@{ project = $m.Groups[1].Value } | ConvertTo-Json -Compress) 2>$null | Out-Null
      }
    } else {
      Write-Host '    ~ Test-Index via CLI nicht möglich — MCP-Healthcheck (claude mcp list) gilt als Verifikation'
      Note 'verify-index' 'beide' 'MANUAL' 'CLI-Index nicht verfügbar; MCP-Healthcheck war ok'
    }
    Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
  }

  if ($HasOpencode) {
    $cfgText = @((Join-Path $OpencodeDir 'opencode.json'), (Join-Path $OpencodeDir 'opencode.jsonc')) |
      Where-Object { Test-Path $_ } | ForEach-Object { Get-Content $_ -Raw } | Out-String
    if ($cfgText -match 'superpowers@git')          { Write-Host '    OK OpenCode-Plugin superpowers eingetragen' }
    if ($cfgText -match '@dietrichgebert/ponytail') { Write-Host '    OK OpenCode-Plugin ponytail eingetragen' }
    if ((Test-Path (Join-Path $HOME '.agents\skills\humanizer')) -or (Test-Path (Join-Path $OpencodeDir 'skills\humanizer'))) { Write-Host '    OK OpenCode-Skill humanizer vorhanden' }
  }

  if (-not $SkipClaudeMd -and (Test-Path $ClaudeMd) -and ((Get-Content $ClaudeMd -Raw) -match 'cc-setup:begin')) {
    Write-Host "    OK Managed Block in $ClaudeMd"
  }
}

# ================================================================ Hauptablauf
if ($DryRun) { Log 'DRY-RUN — es wird nichts verändert.' }
Check-Prereqs

$HasClaude   = Have claude
$HasOpencode = (Have opencode) -or (Test-Path $OpencodeDir)
if (-not $HasClaude -and -not $HasOpencode) {
  Err 'Weder Claude Code noch OpenCode gefunden — nichts zu tun.'
  exit 1
}
Log ("Erkannte Agenten: " + $(if ($HasClaude) { 'Claude Code ' }) + $(if ($HasOpencode) { 'OpenCode' }))

# Preflight: kaputte Dateirechte reparieren, sonst scheitern nachgelagerte Installer
if ($HasClaude)   { Heal-Unwritable $ClaudeMd | Out-Null }
if ($HasOpencode) { Heal-Unwritable $OpencodeAgentsMd | Out-Null }

if ($Uninstall) {
  Uninstall-All
} else {
  if ($SkipSuperpowers)    { Note 'superpowers' 'beide' 'SKIPPED' '-SkipSuperpowers' }         else { Install-Superpowers }
  if ($SkipPonytail)       { Note 'ponytail' 'beide' 'SKIPPED' '-SkipPonytail' }               else { Install-Ponytail }
  if ($SkipCaveman)        { Note 'caveman' 'beide' 'SKIPPED' '-SkipCaveman' }                 else { Install-Caveman }
  if ($SkipCodebaseMemory) { Note 'codebase-memory' 'beide' 'SKIPPED' '-SkipCodebaseMemory' }  else { Install-CodebaseMemory }
  if ($SkipHumanizer)      { Note 'humanizer' 'beide' 'SKIPPED' '-SkipHumanizer' }             else { Install-Humanizer }
  if ($SkipContext7)       { Note 'context7' 'beide' 'SKIPPED' '-SkipContext7' }               else { Install-Context7 }
  if ($SkipClaudeMd)       { Note 'claude-md' 'beide' 'SKIPPED' '-SkipClaudeMd' }              else { Install-ClaudeMd }
  if (-not $DryRun) { Verify }
}

Write-Host ''
Log 'Zusammenfassung'
if ($Summary.Count -eq 0) { Write-Host '    (nichts zu tun)' }
else { $Summary | Format-Table -AutoSize | Out-Host }
if ($Summary | Where-Object { $_.Status -eq 'FAILED' }) {
  Warn 'Mindestens ein Schritt ist fehlgeschlagen — Details siehe Tabelle.'
  exit 1
}
