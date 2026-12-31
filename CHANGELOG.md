# Changelog

All notable changes to Lora Voice are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/). See [docs/RELEASING.md](docs/RELEASING.md)
for how releases are made.

## [Unreleased]

### Added

- Experimental offline mode that transcribes on your Mac with TinyASR, with no API key.
- Added a 1-minute option to Keep microphone warm in Settings → Microphone, with Bluetooth wake guidance when a Bluetooth mic is active.
- Show an optional two-line draft above the recorder in Settings → Appearance. Preview is off by default and incurs an extra AssemblyAI charge.
- Choose a flowing wave (the default) or spring bars for the recorder in Settings → Appearance.
- Added Lora Keys, an original set of five synthesized mechanical key sounds in Settings → Sound.
- Lora Felt is the default recording sound for new installs. Existing sound selections are preserved.
- History shows which provider handled each dictation. Hover over the provider to see the saved model name.
- First-time setup now asks you to keep ⌥Space or choose your own dictation shortcut.
- An animated website illustration that replays when you select a dictation example and respects reduced motion.
- A light and dark mode switch on the website that remembers your choice.

### Changed

- Updated fast dictation rewrite instructions to avoid em dashes, en dashes, or spaced hyphens for pauses and restarts while preserving all spoken content word for word.
- Live captions now match the recorder’s background, text, border and shadow. The bubble follows the current phrase and only newly appended text fades in.
- Stream dictations up to 20 minutes over WebSocket, with separate recent conversation turns, topic and vocabulary updates during recording, and a finished-audio fallback.
- Simplified fast rewrite instructions for corrections and formatting. Automatic vocabulary learning now skips low-confidence mentions.
- The floating recorder now shows a flowing wave by default instead of the nine-bar waveform.
- The floating recorder now has a near-black background in Dark Mode, with a subtle light border so it stands out on dark windows.
- Only the floating recorder’s outer panel casts a shadow in Light and Dark Mode.
- The floating recorder follows macOS Light and Dark Mode independently of the app theme.
- Neighboring waveform bars now alternate heights as you speak, even during sustained sounds.
- The floating recorder now shows a centered nine-bar waveform on a compact 80 × 32 point panel and a spinner during transcription.
- Dictation asks AssemblyAI to omit commas and periods in short chat replies while keeping question marks.
- Warm microphones begin recording before the indicator appears. Short pauses reduce the recording tail, and audio is converted faster for upload.
- Dictation reuses vocabulary analysis for unchanged history and counts stop preparation toward the recording tail.
- Home shows the 10 latest dictations by default. Choose View All to browse the full saved history.
- Dictation keeps conversational openings like “So yeah” and “All right perfect” when cleaning up speech.
- Dictation now asks AssemblyAI to organize longer messages into paragraphs and lists while keeping short replies casual. Multi-sentence and multiline messages keep their final period.
- Redesigned the website with a transparent logo, an illustration of a typist switching to voice, and interactive examples for Mail, Messages, and Notes.

### Fixed

- Improved Bluetooth microphone startup and stop reliability: cold starts now begin capture off the main thread immediately, skip leading all-zero SCO wake frames instead of interrupting negotiation at 500 ms, and apply a 100 ms Bluetooth transport tail that tapers to 0 ms after a brief pause.

- Remove filler “you know” from dictation while keeping literal uses such as “Do you know Sam?”
- Keep the original AssemblyAI transcript when a fast rewrite drops a substantial phrase or shortens the message excessively.
- Short captions fit their text with equal side padding, including after a longer draft is corrected.
- Live preview text stays visible during rapid updates instead of flashing between revisions.
- Dictation now catches more accidental repeats, trailing fillers and explicit corrections to days and times.
- Explicit spoken lists such as “number one” and “number two” now get separate numbered lines when AssemblyAI leaves them in a paragraph.
- Short replies like “Just let me know sir” now drop conversational commas even when AssemblyAI adds them.
- The recording bars settle into dots during quiet pauses and respond less to background noise.
- Removed the blue focus border around the View All and Show Recent link on Home.
- Home opens faster and scrolls more smoothly by loading history rows as they come into view.
- Single-sentence dictations now drop the final period even when they exceed 12 words.
- Consecutive dictations in Sublime Text 4 now use the previous paste for spacing and capitalization when cursor text is unavailable.
- Rex now adjusts spacing and capitalization using the prompt and ignores the default Codex placeholder.
- History and Paste Last now retain capitalization changes made at paste time.
- One-line emails with a named greeting and a distinct signed closing now get line breaks around the body and before the signature.
- Dictation now starts with a capital letter after a period followed by nonbreaking spaces or invisible markers in email editors.

## [0.3.0] - 2026-12-11

### Added

- Context-aware paste. Lora Voice reads the text just before your cursor and adds a space or
  fixes the first letter's case so the dictation fits ("I think we should" + "Ship it" pastes as
  " ship it"). Works in terminals and Claude Code's prompt, and types the space in Chrome-style
  address bars, which drop a pasted one. Never reads password fields.
- Better accuracy from nearby text. The text before your cursor and your last few dictations are
  sent to AssemblyAI as a hint, after API keys, passwords, card numbers, and other secrets are
  removed on your Mac. Both switches are in **Settings → AssemblyAI → Text Before Your Cursor**.
- Learned words. Names and terms you dictate at least twice are sent to AssemblyAI as key terms
  alongside your vocabulary. See and remove them in **Settings → Vocabulary**.

## [0.2.0] - 2026-12-10

### Added

- Update checks. Once a day Lora Voice checks for a new release and shows
  **Lora Voice X.Y.Z Available…** at the top of its menu; click it to download the new version.
  **Check for Updates…** in the menu checks right away, and **Settings → Advanced** has a switch
  to turn automatic checks off.

## [0.1.0] - 2026-12-10

### Added

- First release. Download `LoraVoice.dmg` from the
  [latest release](https://github.com/edwinencomienda/lora-voice/releases/latest), open it
  and drag Lora Voice to Applications. It's signed and notarized by Apple and runs on Apple
  silicon and Intel Macs with macOS 14 or later.

[Unreleased]: https://github.com/edwinencomienda/lora-voice/compare/v0.3.0...HEAD
[0.3.0]: https://github.com/edwinencomienda/lora-voice/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/edwinencomienda/lora-voice/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/edwinencomienda/lora-voice/releases/tag/v0.1.0
