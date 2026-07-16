# cc-setup

Setup-Tool für Claude Code und OpenCode. Installiert und konfiguriert:

| Tool | Zweck | Claude Code | OpenCode |
|---|---|---|---|
| [Superpowers](https://github.com/obra/superpowers) | Workflows: Brainstorming, Writing Plans, TDD, Subagent-Driven Dev | Plugin (Marketplace) | Plugin-Eintrag in opencode.json |
| [Ponytail](https://github.com/DietrichGebert/ponytail) | Minimal-Code-Skill | Plugin (Marketplace) | npm-Plugin `@dietrichgebert/ponytail` |
| [Caveman](https://github.com/juliusbrussee/caveman) | Output-Kompression | Plugin (Marketplace) | Offizieller Installer (`--only opencode`) |
| [codebase-memory-mcp](https://github.com/DeusData/codebase-memory-mcp) | Code-Intelligence-MCP | Offizieller Installer (konfiguriert beide) | dito |
| [Humanizer](https://github.com/blader/humanizer) | Natürlicher Schreibstil | Plugin (Marketplace) | skills-CLI |
| [Context7](https://context7.com/docs/clients/claude-code) | Aktuelle Library-Doku (MCP) | `npx ctx7 setup --claude` | `npx ctx7 setup --opencode` |

Zusätzlich wird ein **Managed Block** (`templates/global-rules.md`) in `~/.claude/CLAUDE.md` und
`~/.config/opencode/AGENTS.md` geschrieben: Stil-Entscheidungsregeln (Ponytail ultra für Code,
Caveman ultra für Prosa, Humanizer auf Wunsch), codebase-memory-Pflicht für Code-Navigation,
superpowers-Workflows, Subagenten-Modellwahl, Prioritätenregel. Inhalt außerhalb der Marker
bleibt unangetastet.

## Nutzung

```bash
# macOS / Linux
./install.sh                 # installieren + konfigurieren + verifizieren
./install.sh --dry-run       # nur Vorschau
./install.sh --uninstall     # alles zurücknehmen
./install.sh --skip-caveman  # einzelne Tools überspringen
```

```powershell
# Windows (PowerShell 5.1+)
.\install.ps1                # ggf. vorher: Set-ExecutionPolicy -Scope Process Bypass
.\install.ps1 -DryRun
.\install.ps1 -Uninstall
.\install.ps1 -SkipCaveman
```

Skip-Flags: `superpowers`, `ponytail`, `caveman`, `codebase-memory`, `humanizer`, `context7`, `claude-md`
(sh: `--skip-<tool>`, ps1: `-Skip<Tool>`).

## Voraussetzungen

- Node ≥18, git, curl (macOS/Linux). Fehlt etwas, bricht das Script mit Hinweis ab — es wird nichts still nachinstalliert.
- Mindestens einer der Agenten `claude` oder `opencode` muss installiert sein; installiert wird nur für vorhandene Agenten.

## Verhalten

- **Idempotent:** Mehrfachlauf ist sicher; bereits Vorhandenes wird als `ALREADY` gemeldet.
- **Context7 ist interaktiv** (OAuth im Browser). Ohne TTY wird der Schritt als `MANUAL` markiert statt zu hängen.
- **Konfiguration:** Ponytail `defaultMode=ultra` (`~/.config/ponytail/config.json`), Caveman `defaultMode=ultra`
  (`~/.config/caveman/config.json` — bewusst nicht `wenyan`: Caveman komprimiert Stil, nicht Sprache),
  codebase-memory `auto_index=true` (`auto_watch` bleibt auf Default `true` → kein manuelles Re-Indexing).
- **opencode.json:** Vor jedem Edit wird ein `.bak` angelegt. Eine `opencode.jsonc` mit Kommentaren wird nie
  maschinell editiert — dann landet der Eintrag in `opencode.json` bzw. es gibt einen manuellen Hinweis.
- **Verifikation am Ende:** Plugin-Liste, MCP-Healthcheck (`claude mcp list`), `auto_index`-Check,
  Test-Index eines Beispielordners, Summary-Tabelle (INSTALLED / ALREADY / SKIPPED / FAILED / MANUAL).

## Hinweis Windows

`install.ps1` ist funktional identisch zu `install.sh`, wurde aber auf macOS nur per Syntax-Check geprüft —
der erste Windows-Lauf sollte mit `-DryRun` starten.
