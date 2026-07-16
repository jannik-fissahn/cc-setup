<!-- cc-setup:begin — verwaltet von cc-setup/install.sh|install.ps1, manuelle Änderungen in diesem Block werden überschrieben -->
# Globale Regeln

## Stil (Entscheidungsregel — Skills NICHT verketten)
- Code-Output → Ponytail-Prinzipien, Modus ultra.
- Nicht-Code-Output (Pläne, Commits, Erklärungen, Doku-Dateien) → Caveman, Stufe ultra.
- Verlangt der Nutzer explizit vollwertigen/natürlichen Text → Humanizer anwenden, Caveman aussetzen.

## Code-Navigation & Suche
- IMMER codebase-memory-Tools nutzen (search_graph, trace_path, semantic_query, get_code_snippet, search_code, get_architecture) statt grep/glob/Read-Exploration von Code.
- Kein manuelles Re-Indexing — auto_index + Watcher übernehmen das.

## Arbeitsweise bei Coding-Aufgaben
- Planung: superpowers-Workflows Brainstorming und Writing Plans.
- Umsetzung: superpowers TDD bzw. Subagent-Driven Development.

## Subagenten
- Orchestrierung läuft mit dem aktuell gewählten Modell.
- Subagenten standardmäßig: Sonnet für komplexe Tasks, Haiku für einfache Tasks — außer der Nutzer gibt anderes vor oder die Agent-Definition pinnt ein Modell.

## Priorität bei Konflikten
Nutzeranweisung > projektspezifische CLAUDE.md > diese globale CLAUDE.md.
<!-- cc-setup:end -->
