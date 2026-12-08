# CLAUDE.md

Read [AGENTS.md](./AGENTS.md) and follow it. Project-local agent instructions live there,
including the reinstall workflow, Git approval rules, and transcript history diagnostics.

For history investigations, run `python3 tools/history_diagnostics.py` (or use `--limit 10`
for recent entries). It reads only saved history; treat its output as private dictation data.
AssemblyAI Dictation's `rawTranscript` may already have been rewritten by the provider.

After app code changes, reinstall with `make install`; if the app was running, stop it before
installation and relaunch the installed app afterward. If it was stopped, leave it stopped.
