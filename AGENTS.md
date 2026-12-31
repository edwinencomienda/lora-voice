# AGENTS.md — Lora Voice

Project-local instructions for AI agents working in this repo.

## Reinstall the app after code changes (Must do)

After changing app code, run `make install` so `/Applications/Lora Voice.app`
contains the current build. Check whether Lora Voice is running before replacing
it. If it was running, stop it and relaunch the installed app after installation;
confirm that it starts successfully. If it was not running, leave it stopped.

Restarting a running app is fine to do unprompted. Committing and pushing are not.

## Commit & push approval (Must do)

- Only `git commit` when explicitly told to in that same message ("commit",
  "commit changes"). That approval covers one commit and never a push.
- Finishing work, "looks good", or making edits is **not** approval to commit.
- Every push needs its own explicit OK each time.
- Before writing a commit message, review the full diff (`git status` +
  `git diff HEAD`) and pick the type from what actually changed.

## Transcript history diagnostics

When the user asks about recent dictation output, use `python3 tools/history_diagnostics.py`
to inspect saved history, or add `--limit 10` for a smaller sample. The tool reads only
transcript history and prints JSON with AssemblyAI's output, pasted text, model, cleanup status,
timings, and audio availability. Output contains private dictations; inspect only what is
needed and never print unrelated preferences or API keys.

History keeps up to 100 transcripts and 10 audio recordings. An unavailable recording does
not mean its transcript was deleted. For AssemblyAI Dictation, `rawTranscript` is the
provider's returned output, which may already be rewritten; it is not necessarily verbatim
speech. Distinguish provider output from the final pasted text when diagnosing changes.

## AssemblyAI rewrite mode (Must do)

**Always use `rewrite_mode: "fast"`. Never use `"smart"`, even as a fallback or
an optional setting.** Smart mode is slower. Keep both live and finished-recording
requests on fast mode when changing formatting instructions or request configuration.

## Scope

Lora Voice is open source and uses one engine: the AssemblyAI Dictation API
(`AssemblyAIDictationTranscriber`). AssemblyAI does the formatting/rewrite, so there is no
separate AI post-processing step; don't reintroduce other providers or a cleanup LLM.
The one exception, approved as a proof of concept, is the opt-in offline mode
(`TinyASRTranscriber`, on-device TinyASR; build its library with `scripts/build-tinyasr.sh`).
`PostProcessingStatus` keeps legacy cases only so old saved history still decodes.

## Dev workflow notes

- Build: `swift build`. Test: `swift test`. Run: `make dev` (builds, signs, launches).
- UI checks must use a `make` build (`make install`, `make run`, `make dev`). SwiftPM stamps the
  binary as built with the 14.0 SDK, which makes macOS draw the legacy pre-Tahoe UI; the Makefile
  re-stamps the real SDK with `vtool` so Settings matches System Settings. A plain `swift run`
  binary shows the old look.
- `CODESIGN_IDENTITY` defaults to ad-hoc (`-`); the maintainer's `.env` sets a stable identity.
  Never print `.env` values.
- App stdout is unbuffered; diagnostics print live and land in the launch task's
  output file.

## Changelog and releases

- Every user-facing change adds a line under `## [Unreleased]` in `CHANGELOG.md`
  (Added / Changed / Fixed / Removed), in the same change. Internal refactors and doc-only
  changes don't need one.
- Releases follow `docs/RELEASING.md`: bump `Sources/LoraVoice/Resources/Info.plist`, run
  `scripts/release.sh` (dry run), then `scripts/release.sh --publish`, which pushes a
  `vX.Y.Z` tag. `.github/workflows/release.yml` then builds the universal, signed,
  notarized DMG and publishes the GitHub release. Publishing is outward-facing: only run
  `--publish` when explicitly asked.
- `make prod` builds the same notarized DMG locally into `build/` (never commit it).
