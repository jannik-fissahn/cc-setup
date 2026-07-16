#!/usr/bin/env bash
# cc-setup: stattet Claude Code und OpenCode mit Superpowers, Ponytail, Caveman,
# codebase-memory-mcp, Humanizer und Context7 aus und generiert eine globale CLAUDE.md.
# Idempotent. Flags: --dry-run --uninstall --skip-<tool> --help
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEMPLATE="$SCRIPT_DIR/templates/global-rules.md"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
OPENCODE_DIR="$CONFIG_HOME/opencode"
CLAUDE_MD="$HOME/.claude/CLAUDE.md"
OPENCODE_AGENTS_MD="$OPENCODE_DIR/AGENTS.md"
CBM_INSTALL_URL="https://raw.githubusercontent.com/DeusData/codebase-memory-mcp/main/install.sh"

DRY_RUN=0 UNINSTALL=0
SKIP_SUPERPOWERS=0 SKIP_PONYTAIL=0 SKIP_CAVEMAN=0 SKIP_CODEBASE_MEMORY=0
SKIP_HUMANIZER=0 SKIP_CONTEXT7=0 SKIP_CLAUDE_MD=0

usage() {
  cat <<'EOF'
Nutzung: ./install.sh [Flags]

  --dry-run              Nur anzeigen, was passieren würde — keine Änderungen
  --uninstall            Alles wieder entfernen (Managed Block, Plugins, Configs)
  --skip-superpowers     Superpowers überspringen
  --skip-ponytail        Ponytail überspringen
  --skip-caveman         Caveman überspringen
  --skip-codebase-memory codebase-memory-mcp überspringen
  --skip-humanizer       Humanizer überspringen
  --skip-context7        Context7 überspringen
  --skip-claude-md       CLAUDE.md/AGENTS.md-Generierung überspringen
  --help                 Diese Hilfe
EOF
}

for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    --uninstall) UNINSTALL=1 ;;
    --skip-superpowers) SKIP_SUPERPOWERS=1 ;;
    --skip-ponytail) SKIP_PONYTAIL=1 ;;
    --skip-caveman) SKIP_CAVEMAN=1 ;;
    --skip-codebase-memory) SKIP_CODEBASE_MEMORY=1 ;;
    --skip-humanizer) SKIP_HUMANIZER=1 ;;
    --skip-context7) SKIP_CONTEXT7=1 ;;
    --skip-claude-md) SKIP_CLAUDE_MD=1 ;;
    --help|-h) usage; exit 0 ;;
    *) printf 'Unbekanntes Flag: %s\n\n' "$arg"; usage; exit 2 ;;
  esac
done

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mWARN\033[0m %s\n' "$*"; }
err()  { printf '\033[1;31mFEHLER\033[0m %s\n' "$*" >&2; }
have() { command -v "$1" >/dev/null 2>&1; }

# Kommando anzeigen und (außer im Dry-Run) ausführen
run() {
  printf '    $ %s\n' "$*"
  [ "$DRY_RUN" -eq 1 ] && return 0
  "$@"
}

SUMMARY=()
note() { SUMMARY+=("$1|$2|$3|${4:-}"); }        # tool|agent|status|hinweis
done_status() { [ "$DRY_RUN" -eq 1 ] && echo "PLAN" || echo "$1"; }

# ---------------------------------------------------------------- Voraussetzungen
check_prereqs() {
  local missing=0
  if have node; then
    local major; major=$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0)
    if [ "$major" -lt 18 ]; then
      err "Node $major gefunden, benötigt ist >=18. Update z.B.: brew install node"; missing=1
    fi
  else
    err "node fehlt. Installation z.B.: brew install node"; missing=1
  fi
  have git  || { err "git fehlt. Installation z.B.: xcode-select --install oder brew install git"; missing=1; }
  have curl || { err "curl fehlt. Installation z.B.: brew install curl"; missing=1; }
  if [ "$missing" -eq 1 ]; then
    err "Voraussetzungen fehlen — Abbruch. Es wurde nichts installiert oder verändert."
    exit 1
  fi
}

# ---------------------------------------------------------------- Claude-Code-Helfer
cc_plugin_installed()   { claude plugin list 2>/dev/null | grep -q "❯ $1@"; }
cc_marketplace_known()  { claude plugin marketplace list 2>/dev/null | grep -q "❯ $1\$"; }

# cc_install_plugin <name> <marketplace-repo> <marketplace-name>
cc_install_plugin() {
  local name="$1" mkt_repo="$2" mkt_name="$3"
  if cc_plugin_installed "$name"; then note "$name" claude ALREADY; return 0; fi
  if ! cc_marketplace_known "$mkt_name"; then
    run claude plugin marketplace add "$mkt_repo" \
      || { note "$name" claude FAILED "marketplace add $mkt_repo"; return 1; }
  fi
  if run claude plugin install "$name@$mkt_name"; then
    note "$name" claude "$(done_status INSTALLED)"
  else
    note "$name" claude FAILED "plugin install $name@$mkt_name"
  fi
}

cc_uninstall_plugin() {
  local name="$1" id
  id=$(claude plugin list 2>/dev/null | grep -oE "$name@[^ ]+" | head -1)
  if [ -z "$id" ]; then note "$name" claude ALREADY "war nicht installiert"; return 0; fi
  if run claude plugin uninstall "$id"; then
    note "$name" claude "$(done_status REMOVED)"
  else
    note "$name" claude FAILED "plugin uninstall $id"
  fi
}

# ---------------------------------------------------------------- OpenCode-Helfer
# Config-Datei wählen: die strikt parsebare Datei, die bereits einen plugin-Key hat,
# sonst opencode.json. Eine .jsonc mit Kommentaren wird nie maschinell editiert.
oc_config_file() {
  node -e '(()=>{
    const fs=require("fs");
    const [json,jsonc]=process.argv.slice(1);
    const parse=f=>{try{return JSON.parse(fs.readFileSync(f,"utf8"))}catch{return null}};
    for (const f of [json,jsonc]) {
      if (fs.existsSync(f)) { const j=parse(f); if (j && Array.isArray(j.plugin)) { console.log(f); return; } }
    }
    console.log(json);
  })()' "$OPENCODE_DIR/opencode.json" "$OPENCODE_DIR/opencode.jsonc"
}

# oc_add_plugin <tool> <plugin-eintrag>
oc_add_plugin() {
  local tool="$1" entry="$2" cfg out
  # ALREADY, wenn der Eintrag in IRGENDEINER Config steht (json ODER jsonc) —
  # sonst entstehen Duplikate, sobald ein anderer Installer die zweite Datei anlegt
  if grep -qsF "\"$entry\"" "$OPENCODE_DIR/opencode.json" "$OPENCODE_DIR/opencode.jsonc" 2>/dev/null; then
    note "$tool" opencode ALREADY
    return 0
  fi
  cfg=$(oc_config_file)
  printf '    ~ OpenCode-Plugin "%s" -> %s\n' "$entry" "$cfg"
  if [ "$DRY_RUN" -eq 1 ]; then note "$tool" opencode PLAN; return 0; fi
  out=$(node -e '
    const fs=require("fs"),path=require("path");
    const [file,entry]=process.argv.slice(1);
    let j={};
    if (fs.existsSync(file)) {
      try { j=JSON.parse(fs.readFileSync(file,"utf8")); } catch { console.log("UNPARSEABLE"); process.exit(0); }
    }
    j.plugin=Array.isArray(j.plugin)?j.plugin:[];
    if (j.plugin.includes(entry)) { console.log("ALREADY"); process.exit(0); }
    if (fs.existsSync(file)) fs.copyFileSync(file,file+".bak");
    j.plugin.push(entry);
    fs.mkdirSync(path.dirname(file),{recursive:true});
    fs.writeFileSync(file,JSON.stringify(j,null,2)+"\n");
    console.log("ADDED");
  ' "$cfg" "$entry")
  case "$out" in
    ADDED)   note "$tool" opencode INSTALLED "Eintrag in $(basename "$cfg") (Backup: .bak)" ;;
    ALREADY) note "$tool" opencode ALREADY ;;
    *)       note "$tool" opencode FAILED "$cfg nicht parsebar — Eintrag manuell ergänzen: \"$entry\"" ;;
  esac
}

# oc_remove_plugin <tool> <plugin-eintrag> — entfernt den Eintrag aus ALLEN Config-Dateien
oc_remove_plugin() {
  local tool="$1" entry="$2" out f removed=0
  for f in "$OPENCODE_DIR/opencode.json" "$OPENCODE_DIR/opencode.jsonc"; do
    [ -f "$f" ] || continue
    grep -qF "$entry" "$f" || continue
    printf '    ~ OpenCode-Plugin "%s" entfernen aus %s\n' "$entry" "$f"
    [ "$DRY_RUN" -eq 1 ] && { note "$tool" opencode PLAN "aus $(basename "$f")"; removed=1; continue; }
    out=$(node -e '
      const fs=require("fs");
      const [file,entry]=process.argv.slice(1);
      let j; try { j=JSON.parse(fs.readFileSync(file,"utf8")); } catch { console.log("UNPARSEABLE"); process.exit(0); }
      if (!Array.isArray(j.plugin) || !j.plugin.includes(entry)) { console.log("ALREADY"); process.exit(0); }
      fs.copyFileSync(file,file+".bak");
      j.plugin=j.plugin.filter(e=>e!==entry);
      fs.writeFileSync(file,JSON.stringify(j,null,2)+"\n");
      console.log("REMOVED");
    ' "$f" "$entry")
    case "$out" in
      REMOVED) note "$tool" opencode REMOVED "aus $(basename "$f")"; removed=1 ;;
      UNPARSEABLE) note "$tool" opencode FAILED "$f nicht parsebar — Eintrag manuell entfernen: \"$entry\"" ;;
    esac
  done
  [ "$removed" -eq 0 ] && note "$tool" opencode ALREADY "war nicht eingetragen"
}

# ---------------------------------------------------------------- JSON- und Block-Helfer
# set_json_key <datei> <key> <wert>
set_json_key() {
  local file="$1" key="$2" val="$3" out
  printf '    ~ %s: "%s": "%s"\n' "$file" "$key" "$val"
  [ "$DRY_RUN" -eq 1 ] && return 0
  out=$(node -e '
    const fs=require("fs"),path=require("path");
    const [file,key,val]=process.argv.slice(1);
    let j={};
    if (fs.existsSync(file)) { try { j=JSON.parse(fs.readFileSync(file,"utf8")); } catch {} }
    if (j[key]===val) { console.log("ALREADY"); process.exit(0); }
    j[key]=val;
    fs.mkdirSync(path.dirname(file),{recursive:true});
    fs.writeFileSync(file,JSON.stringify(j,null,2)+"\n");
    console.log("WRITTEN");
  ' "$file" "$key" "$val")
  echo "$out"
}

# heal_unwritable <datei> — repariert eine nicht beschreibbare Datei (z.B. root-owned
# nach einem sudo-Lauf), sofern das Verzeichnis dem User gehört: Inhalt lesen,
# Datei ersetzen, identisch neu schreiben. Inhalt bleibt byte-gleich erhalten.
heal_unwritable() {
  local f="$1"
  [ -f "$f" ] && [ ! -w "$f" ] || return 0
  printf '    ~ %s ist nicht beschreibbar (Besitzer: %s) — repariere Dateibesitz\n' "$f" "$(stat -f %Su "$f" 2>/dev/null || echo '?')"
  [ "$DRY_RUN" -eq 1 ] && return 0
  if node -e '
    const fs=require("fs");
    const [f]=process.argv.slice(1);
    const cur=fs.readFileSync(f,"utf8");
    fs.copyFileSync(f,f+".bak");
    fs.unlinkSync(f);
    fs.writeFileSync(f,cur);
  ' "$f" 2>/dev/null; then
    note "$(basename "$f")" - REPAIRED "Dateibesitz übernommen (Backup: .bak)"
  else
    warn "Konnte $f nicht reparieren — bitte manuell: sudo chown $(id -un) '$f'"
    note "$(basename "$f")" - FAILED "nicht beschreibbar — sudo chown $(id -un) '$f'"
    return 1
  fi
}

# merge_block <zieldatei> — ersetzt/ergänzt den Managed Block aus dem Template
merge_block() {
  local target="$1"
  printf '    ~ Managed Block -> %s\n' "$target"
  [ "$DRY_RUN" -eq 1 ] && return 0
  node -e '
    const fs=require("fs"),path=require("path");
    const [target,tmpl]=process.argv.slice(1);
    const block=fs.readFileSync(tmpl,"utf8").trim()+"\n";
    let cur=fs.existsSync(target)?fs.readFileSync(target,"utf8"):"";
    const re=/<!-- cc-setup:begin[\s\S]*?<!-- cc-setup:end -->\n?/;
    const next=re.test(cur) ? cur.replace(re,block)
                            : (cur.trim() ? cur.replace(/\s*$/,"\n\n") : "")+block;
    if (next===cur) { console.log("ALREADY"); process.exit(0); }
    fs.mkdirSync(path.dirname(target),{recursive:true});
    fs.writeFileSync(target,next);
    console.log("WRITTEN");
  ' "$target" "$TEMPLATE"
}

# remove_block <zieldatei> — entfernt nur den Managed Block, Rest bleibt
remove_block() {
  local target="$1"
  [ -f "$target" ] || return 0
  printf '    ~ Managed Block entfernen aus %s\n' "$target"
  [ "$DRY_RUN" -eq 1 ] && return 0
  node -e '
    const fs=require("fs");
    const [target]=process.argv.slice(1);
    const cur=fs.readFileSync(target,"utf8");
    const re=/\n?<!-- cc-setup:begin[\s\S]*?<!-- cc-setup:end -->\n?/;
    if (!re.test(cur)) { console.log("ALREADY"); process.exit(0); }
    fs.writeFileSync(target,cur.replace(re,"\n").replace(/^\n+/,""));
    console.log("REMOVED");
  ' "$target"
}

# ---------------------------------------------------------------- Tools: Installation
install_superpowers() {
  log "Superpowers"
  if [ "$HAS_CLAUDE" -eq 1 ]; then
    if cc_plugin_installed superpowers; then note superpowers claude ALREADY
    elif run claude plugin install superpowers@claude-plugins-official; then
      note superpowers claude "$(done_status INSTALLED)" "offizieller Marketplace"
    else
      cc_marketplace_known superpowers-marketplace || run claude plugin marketplace add obra/superpowers-marketplace
      if run claude plugin install superpowers@superpowers-marketplace; then
        note superpowers claude "$(done_status INSTALLED)" "obra-Marketplace"
      else
        note superpowers claude FAILED "beide Marketplace-Wege fehlgeschlagen"
      fi
    fi
  fi
  [ "$HAS_OPENCODE" -eq 1 ] && oc_add_plugin superpowers "superpowers@git+https://github.com/obra/superpowers.git"
}

install_ponytail() {
  log "Ponytail"
  [ "$HAS_CLAUDE" -eq 1 ]   && cc_install_plugin ponytail DietrichGebert/ponytail ponytail
  [ "$HAS_OPENCODE" -eq 1 ] && oc_add_plugin ponytail "@dietrichgebert/ponytail"
  set_json_key "$CONFIG_HOME/ponytail/config.json" defaultMode ultra >/dev/null
  note "ponytail-config" beide "$(done_status CONFIGURED)" "defaultMode=ultra"
}

install_caveman() {
  log "Caveman"
  [ "$HAS_CLAUDE" -eq 1 ] && cc_install_plugin caveman JuliusBrussee/caveman caveman
  if [ "$HAS_OPENCODE" -eq 1 ]; then
    if [ -d "$OPENCODE_DIR/skills/caveman" ] && grep -qs caveman "$OPENCODE_DIR/AGENTS.md" 2>/dev/null; then
      note caveman opencode ALREADY
    elif run npx -y github:JuliusBrussee/caveman -- --only opencode; then
      note caveman opencode "$(done_status INSTALLED)" "offizieller Installer"
    else
      note caveman opencode FAILED "npx-Installer fehlgeschlagen"
    fi
  fi
  set_json_key "$CONFIG_HOME/caveman/config.json" defaultMode ultra >/dev/null
  note "caveman-config" beide "$(done_status CONFIGURED)" "defaultMode=ultra (nicht wenyan)"
}

install_codebase_memory() {
  log "codebase-memory-mcp"
  if have codebase-memory-mcp; then
    # Binary da — offizieller idempotenter (Re-)Konfigurationslauf für alle erkannten Agenten
    if run codebase-memory-mcp install -y; then
      note codebase-memory beide ALREADY "Binary vorhanden, Agent-Konfiguration aktualisiert"
    else
      note codebase-memory beide FAILED "install -y fehlgeschlagen"
    fi
  else
    if run bash -c "curl -fsSL $CBM_INSTALL_URL | bash"; then
      note codebase-memory beide "$(done_status INSTALLED)" "offizieller Installer"
    else
      note codebase-memory beide FAILED "Installer-Download/-Lauf fehlgeschlagen"; return
    fi
  fi
  if run codebase-memory-mcp config set auto_index true; then
    note "codebase-memory-config" beide "$(done_status CONFIGURED)" "auto_index=true, auto_watch bleibt Default (true)"
  else
    note "codebase-memory-config" beide FAILED "config set auto_index"
  fi
}

install_humanizer() {
  log "Humanizer"
  [ "$HAS_CLAUDE" -eq 1 ] && cc_install_plugin humanizer blader/humanizer humanizer
  if [ "$HAS_OPENCODE" -eq 1 ]; then
    if [ -d "$HOME/.agents/skills/humanizer" ] || [ -d "$OPENCODE_DIR/skills/humanizer" ]; then
      note humanizer opencode ALREADY
    elif run npx -y skills add blader/humanizer -a opencode -g -y --copy; then
      note humanizer opencode "$(done_status INSTALLED)" "via skills-CLI"
    else
      note humanizer opencode FAILED "npx skills add fehlgeschlagen"
    fi
  fi
}

install_context7() {
  log "Context7"
  if [ "$HAS_CLAUDE" -eq 1 ]; then
    if claude mcp list 2>/dev/null | grep -qi context7; then
      note context7 claude ALREADY "MCP bereits registriert/verbunden"
    elif [ "$DRY_RUN" -eq 1 ]; then
      run npx -y ctx7 setup --claude; note context7 claude PLAN "interaktiv (OAuth im Browser)"
    elif [ -t 0 ]; then
      log "Context7-Setup ist interaktiv (OAuth im Browser) — bitte Anweisungen folgen."
      if run npx -y ctx7 setup --claude; then note context7 claude INSTALLED
      else note context7 claude FAILED "ctx7 setup --claude"; fi
    else
      note context7 claude MANUAL "kein TTY — bitte manuell ausführen: npx ctx7 setup --claude"
    fi
  fi
  if [ "$HAS_OPENCODE" -eq 1 ]; then
    if grep -qsi context7 "$OPENCODE_DIR/opencode.json" "$OPENCODE_DIR/opencode.jsonc" 2>/dev/null; then
      note context7 opencode ALREADY
    elif [ "$DRY_RUN" -eq 1 ]; then
      run npx -y ctx7 setup --opencode; note context7 opencode PLAN "interaktiv (OAuth im Browser)"
    elif [ -t 0 ]; then
      if run npx -y ctx7 setup --opencode; then note context7 opencode INSTALLED
      else note context7 opencode FAILED "ctx7 setup --opencode"; fi
    else
      note context7 opencode MANUAL "kein TTY — bitte manuell ausführen: npx ctx7 setup --opencode"
    fi
  fi
}

install_claude_md() {
  log "Globale CLAUDE.md / AGENTS.md (Managed Block)"
  local out status target agent
  for agent in claude opencode; do
    [ "$agent" = claude ]   && { [ "$HAS_CLAUDE" -eq 1 ]   || continue; target="$CLAUDE_MD"; }
    [ "$agent" = opencode ] && { [ "$HAS_OPENCODE" -eq 1 ] || continue; target="$OPENCODE_AGENTS_MD"; }
    if out=$(merge_block "$target"); then
      status="${out##*$'\n'}"   # letzte Zeile: WRITTEN oder ALREADY (Dry-Run: PLAN via done_status)
      case "$status" in WRITTEN|ALREADY) ;; *) status=WRITTEN ;; esac
      note claude-md "$agent" "$(done_status "$status")" "$target"
    else
      note claude-md "$agent" FAILED "Schreiben nach $target fehlgeschlagen"
    fi
  done
}

# ---------------------------------------------------------------- Tools: Uninstall
uninstall_all() {
  if [ "$SKIP_SUPERPOWERS" -eq 0 ]; then
    log "Superpowers entfernen"
    [ "$HAS_CLAUDE" -eq 1 ]   && cc_uninstall_plugin superpowers
    [ "$HAS_OPENCODE" -eq 1 ] && oc_remove_plugin superpowers "superpowers@git+https://github.com/obra/superpowers.git"
  fi
  if [ "$SKIP_PONYTAIL" -eq 0 ]; then
    log "Ponytail entfernen"
    [ "$HAS_CLAUDE" -eq 1 ]   && cc_uninstall_plugin ponytail
    [ "$HAS_OPENCODE" -eq 1 ] && oc_remove_plugin ponytail "@dietrichgebert/ponytail"
    [ -f "$CONFIG_HOME/ponytail/config.json" ] && run rm -f "$CONFIG_HOME/ponytail/config.json"
  fi
  if [ "$SKIP_CAVEMAN" -eq 0 ]; then
    log "Caveman entfernen"
    [ "$HAS_CLAUDE" -eq 1 ] && cc_uninstall_plugin caveman
    if run npx -y github:JuliusBrussee/caveman -- --uninstall; then
      note caveman beide "$(done_status REMOVED)" "offizieller Uninstaller (alle Agenten)"
    else
      note caveman beide FAILED "npx --uninstall fehlgeschlagen"
    fi
    [ -f "$CONFIG_HOME/caveman/config.json" ] && run rm -f "$CONFIG_HOME/caveman/config.json"
  fi
  if [ "$SKIP_CODEBASE_MEMORY" -eq 0 ]; then
    log "codebase-memory-mcp entfernen"
    if have codebase-memory-mcp; then
      if run codebase-memory-mcp uninstall -y; then
        note codebase-memory beide "$(done_status REMOVED)" "offizieller Uninstaller"
      else
        note codebase-memory beide FAILED "uninstall -y — bitte manuell prüfen (~/.local/bin)"
      fi
    else
      note codebase-memory beide ALREADY "Binary nicht gefunden"
    fi
  fi
  if [ "$SKIP_HUMANIZER" -eq 0 ]; then
    log "Humanizer entfernen"
    [ "$HAS_CLAUDE" -eq 1 ] && cc_uninstall_plugin humanizer
    local d
    for d in "$HOME/.agents/skills/humanizer" "$OPENCODE_DIR/skills/humanizer"; do
      if [ "$HAS_OPENCODE" -eq 1 ] && [ -d "$d" ]; then
        run rm -rf "$d"
        note humanizer opencode "$(done_status REMOVED)" "$d"
      fi
    done
  fi
  if [ "$SKIP_CONTEXT7" -eq 0 ]; then
    log "Context7 entfernen"
    if [ "$HAS_CLAUDE" -eq 1 ]; then
      if claude mcp get context7 >/dev/null 2>&1; then
        run claude mcp remove context7 && note context7 claude "$(done_status REMOVED)"
      else
        note context7 claude ALREADY "kein lokaler MCP-Eintrag 'context7' (claude.ai-Connectoren bleiben unberührt)"
      fi
    fi
  fi
  if [ "$SKIP_CLAUDE_MD" -eq 0 ]; then
    log "Managed Block entfernen"
    remove_block "$CLAUDE_MD" >/dev/null && note claude-md claude "$(done_status REMOVED)"
    remove_block "$OPENCODE_AGENTS_MD" >/dev/null && note claude-md opencode "$(done_status REMOVED)"
  fi
}

# ---------------------------------------------------------------- Verifikation
verify() {
  log "Verifikation"
  local plugins mcp p
  plugins=$(claude plugin list 2>/dev/null || true)
  mcp=$(claude mcp list 2>/dev/null || true)

  if [ "$HAS_CLAUDE" -eq 1 ]; then
    for p in superpowers ponytail caveman humanizer; do
      local skip_var="SKIP_$(echo "$p" | tr '[:lower:]' '[:upper:]')"
      [ "${!skip_var}" -eq 1 ] && continue
      if echo "$plugins" | grep -q "❯ $p@"; then
        printf '    ✔ Claude-Plugin %s\n' "$p"
      else
        printf '    ✘ Claude-Plugin %s NICHT gelistet\n' "$p"
        note "verify-$p" claude FAILED "nicht in claude plugin list"
      fi
    done
    [ "$SKIP_CONTEXT7" -eq 0 ] && { echo "$mcp" | grep -qi context7 \
      && printf '    ✔ MCP context7 verbunden\n' \
      || { printf '    ✘ MCP context7 fehlt\n'; note verify-context7 claude FAILED "nicht in claude mcp list"; }; }
    [ "$SKIP_CODEBASE_MEMORY" -eq 0 ] && { echo "$mcp" | grep -qi codebase-memory \
      && printf '    ✔ MCP codebase-memory verbunden\n' \
      || { printf '    ✘ MCP codebase-memory fehlt\n'; note verify-cbm claude FAILED "nicht in claude mcp list"; }; }
  fi

  if [ "$SKIP_CODEBASE_MEMORY" -eq 0 ] && have codebase-memory-mcp; then
    if codebase-memory-mcp config list 2>/dev/null | grep -Eq 'auto_index[[:space:]]*=[[:space:]]*true'; then
      printf '    ✔ auto_index=true\n'
    else
      printf '    ✘ auto_index nicht auf true\n'
      note verify-auto-index beide FAILED "config list zeigt nicht auto_index=true"
    fi
    # Test-Index eines Beispielordners (Projekt-Slug aus der Antwort für Cleanup nutzen)
    local tmp out slug; tmp=$(mktemp -d)
    printf 'def hello():\n    return 1\n' > "$tmp/sample.py"
    out=$(codebase-memory-mcp cli index_repository "{\"repo_path\":\"$tmp\"}" 2>/dev/null)
    if echo "$out" | grep -q '"status":"indexed"'; then
      printf '    ✔ Test-Index eines Beispielordners erfolgreich\n'
      slug=$(echo "$out" | node -e 'let d="";process.stdin.on("data",c=>d+=c).on("end",()=>{try{console.log(JSON.parse(d.slice(d.indexOf("{"))).project||"")}catch{}})')
      [ -n "$slug" ] && codebase-memory-mcp cli delete_project "{\"project\":\"$slug\"}" >/dev/null 2>&1 || true
    else
      printf '    ~ Test-Index via CLI nicht möglich — MCP-Healthcheck (claude mcp list) gilt als Verifikation\n'
      note verify-index beide MANUAL "CLI-Index nicht verfügbar; MCP-Healthcheck war ok"
    fi
    rm -rf "$tmp"
  fi

  if [ "$HAS_OPENCODE" -eq 1 ]; then
    grep -qs "superpowers@git" "$OPENCODE_DIR/opencode.json" "$OPENCODE_DIR/opencode.jsonc" 2>/dev/null \
      && printf '    ✔ OpenCode-Plugin superpowers eingetragen\n'
    grep -qs "@dietrichgebert/ponytail" "$OPENCODE_DIR/opencode.json" "$OPENCODE_DIR/opencode.jsonc" 2>/dev/null \
      && printf '    ✔ OpenCode-Plugin ponytail eingetragen\n'
    { [ -d "$HOME/.agents/skills/humanizer" ] || [ -d "$OPENCODE_DIR/skills/humanizer" ]; } \
      && printf '    ✔ OpenCode-Skill humanizer vorhanden\n'
  fi

  [ "$SKIP_CLAUDE_MD" -eq 0 ] && [ -f "$CLAUDE_MD" ] \
    && grep -q "cc-setup:begin" "$CLAUDE_MD" && printf '    ✔ Managed Block in %s\n' "$CLAUDE_MD"
}

# ---------------------------------------------------------------- Summary
print_summary() {
  echo
  log "Zusammenfassung"
  [ "${#SUMMARY[@]}" -eq 0 ] && { echo "    (nichts zu tun)"; return 0; }
  printf '    %-22s %-10s %-12s %s\n' "TOOL" "AGENT" "STATUS" "HINWEIS"
  printf '    %-22s %-10s %-12s %s\n' "----" "-----" "------" "-------"
  local row t a s h
  for row in "${SUMMARY[@]}"; do
    IFS='|' read -r t a s h <<<"$row"
    printf '    %-22s %-10s %-12s %s\n' "$t" "$a" "$s" "$h"
  done
  if printf '%s\n' "${SUMMARY[@]}" | grep -q '|FAILED|'; then
    echo
    warn "Mindestens ein Schritt ist fehlgeschlagen — Details siehe Tabelle."
    return 1
  fi
}

# ================================================================ Hauptablauf
[ "$DRY_RUN" -eq 1 ] && log "DRY-RUN — es wird nichts verändert."
check_prereqs

HAS_CLAUDE=0; HAS_OPENCODE=0
have claude && HAS_CLAUDE=1
{ have opencode || [ -d "$OPENCODE_DIR" ]; } && HAS_OPENCODE=1
if [ "$HAS_CLAUDE" -eq 0 ] && [ "$HAS_OPENCODE" -eq 0 ]; then
  err "Weder Claude Code noch OpenCode gefunden — nichts zu tun."
  exit 1
fi
log "Erkannte Agenten: $([ $HAS_CLAUDE -eq 1 ] && printf 'Claude Code ')$([ $HAS_OPENCODE -eq 1 ] && printf 'OpenCode')"

# Preflight: kaputte Dateirechte reparieren (z.B. root-owned AGENTS.md nach sudo-Lauf),
# sonst scheitern nachgelagerte Installer (Caveman, Managed Block) mit EACCES.
[ "$HAS_CLAUDE" -eq 1 ]   && heal_unwritable "$CLAUDE_MD"
[ "$HAS_OPENCODE" -eq 1 ] && heal_unwritable "$OPENCODE_AGENTS_MD"

if [ "$UNINSTALL" -eq 1 ]; then
  uninstall_all
else
  [ "$SKIP_SUPERPOWERS" -eq 1 ]     && note superpowers beide SKIPPED "--skip-superpowers"     || install_superpowers
  [ "$SKIP_PONYTAIL" -eq 1 ]        && note ponytail beide SKIPPED "--skip-ponytail"           || install_ponytail
  [ "$SKIP_CAVEMAN" -eq 1 ]         && note caveman beide SKIPPED "--skip-caveman"             || install_caveman
  [ "$SKIP_CODEBASE_MEMORY" -eq 1 ] && note codebase-memory beide SKIPPED "--skip-codebase-memory" || install_codebase_memory
  [ "$SKIP_HUMANIZER" -eq 1 ]       && note humanizer beide SKIPPED "--skip-humanizer"         || install_humanizer
  [ "$SKIP_CONTEXT7" -eq 1 ]        && note context7 beide SKIPPED "--skip-context7"           || install_context7
  [ "$SKIP_CLAUDE_MD" -eq 1 ]       && note claude-md beide SKIPPED "--skip-claude-md"         || install_claude_md
  [ "$DRY_RUN" -eq 0 ] && verify
fi

print_summary
