<p align="center">
  <img src="website/public/app-icon.png" alt="Lora Voice logo" width="128" height="128">
</p>

<h1 align="center">Lora Voice</h1>

<p align="center">
  Fast, accurate dictation for macOS, powered by the
  <a href="https://www.assemblyai.com/docs/dictation">AssemblyAI Dictation API</a>.
</p>

<p align="center">
  <a href="https://lora-voice.laravel.cloud"><strong>Website</strong></a> ·
  <a href="https://github.com/edwinencomienda/lora-voice/releases/latest/download/LoraVoice.dmg"><strong>Download for Mac</strong></a> ·
  <a href="CHANGELOG.md"><strong>Changelog</strong></a>
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-8A84F3" alt="MIT License"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-8A84F3" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Swift-6-8A84F3" alt="Swift 6">
  <a href="https://github.com/edwinencomienda/lora-voice/pulls"><img src="https://img.shields.io/badge/PRs-welcome-8A84F3" alt="Pull requests welcome"></a>
</p>

Press a shortcut in any app, speak, and press it again. Lora Voice streams your voice to
AssemblyAI while you talk and pastes clean, punctuated text where your cursor is. AssemblyAI
is asked to keep conversational openers, remove hesitation sounds and filler uses of “you know”, and resolve self-corrections.
Lora Voice also checks for common restarts locally, with no second AI pass or extra API key.

Lora Voice is free and open source. You bring your own AssemblyAI key and pay AssemblyAI
directly for what you use.

## Contents

- [Features](#features)
- [Requirements](#requirements)
- [Install](#install)
- [Install from source](#install-from-source)
- [Using Lora Voice](#using-lora-voice)
- [Settings](#settings)
- [How it works](#how-it-works)
- [Privacy and security](#privacy-and-security)
- [Development](#development)
- [Contributing](#contributing)
- [License](#license)

## Features

- Native SwiftUI menu bar app with no dependencies beyond Apple frameworks
- Audio streams to AssemblyAI while you speak, so text is ready almost as soon as you stop
- Custom vocabulary and topic hints for names, brands, and jargon, plus names and terms learned
  from your history
- Reads the text before your cursor to adapt: adds a space and fixes the first letter's case when
  pasting, and (optionally) sends it to AssemblyAI as a hint, with secrets removed first
- Left/right modifier shortcuts (for example right ⌘), with Toggle, Hold, or Auto behavior
- Microphone priority list with automatic fallback when a mic is unplugged
- Local history of your last 100 dictations, with playback of the last 10 recordings
- No telemetry: nothing leaves your Mac except the audio you dictate (and a once-a-day check
  for a new version, which you can turn off)

## Offline mode (experimental)

Turn on **Settings → AssemblyAI → Offline mode** to transcribe on your Mac with
[TinyASR](https://github.com/dkaraush/tinyasr) (Apache-2.0). No audio is sent anywhere and no
API key is needed. It is English-only here, has no live preview, and skips AssemblyAI's cleanup
of fillers, self-corrections and lists.

Building from source now needs [Rust](https://rustup.rs): `make` runs
`scripts/build-tinyasr.sh`, which fetches a pinned TinyASR commit, builds it and unpacks the
model (about 35 MB in the app). Run that script once before calling `swift build` or
`swift test` directly.

## Requirements

- macOS 14 Sonoma or later
- An [AssemblyAI account](https://www.assemblyai.com/dashboard/signup) and API key.
  Dictation is billed to your AssemblyAI account; see [pricing](https://www.assemblyai.com/pricing).

## Install

1. Download it from [lora-voice.laravel.cloud](https://lora-voice.laravel.cloud), or grab **[LoraVoice.dmg](https://github.com/edwinencomienda/lora-voice/releases/latest/download/LoraVoice.dmg)**
   from the [latest release](https://github.com/edwinencomienda/lora-voice/releases/latest).
   It's signed and notarized by Apple and runs on Apple silicon and Intel Macs.
2. Open it and drag **Lora Voice** to **Applications**.
3. Open Lora Voice from Applications. It lives in the menu bar.

**Updates:** Lora Voice checks GitHub for a new version once a day and shows
**Lora Voice X.Y.Z Available…** at the top of its menu. Click it, download the new DMG and drag
the app to Applications to replace the old one; your settings, history and API key are kept. You
can also choose **Check for Updates…** from the menu any time, or turn automatic checks off in
**Settings → Advanced**. What changed in each version is in [CHANGELOG.md](CHANGELOG.md).

## Install from source

Building needs Xcode 16 or the Swift 6 toolchain.

```sh
git clone https://github.com/edwinencomienda/lora-voice.git
cd lora-voice
make install        # builds a release .app and copies it to /Applications
open "/Applications/Lora Voice.app"
```

On first launch a short setup window walks you through four steps:

1. **Connect AssemblyAI.** Paste your API key from the
   [AssemblyAI dashboard](https://www.assemblyai.com/dashboard/api-keys). Lora Voice checks
   it with AssemblyAI before saving.
2. **Allow microphone access.**
3. **Allow Accessibility.** This lets your shortcut work in every app, lets Lora Voice
   paste into the focused text field, and lets it read the text just before your cursor
   (never password fields).
4. **Choose your dictation shortcut.** Select **Keep** to use **⌥Space** or **Change** to
   record a key combination or a single modifier, then select **Save**. **Cancel** keeps
   the previous shortcut. Reopening setup lets you change your primary shortcut without
   affecting additional shortcuts or the recording mode.

Finish setup with **Done** or **Start Dictating**. Closing the window early brings setup back
on the next launch. You can reopen setup any time from the menu bar
icon → **Setup Guide…**.

### Code signing and permissions

`make install` signs ad-hoc by default, so it works on any Mac without a certificate. macOS
ties Microphone and Accessibility permission to the app's signature, so after rebuilding an
ad-hoc build you may need to turn Lora Voice's Accessibility switch off and on again in
System Settings → Privacy & Security.

To keep permissions across rebuilds, sign with a stable identity:

1. In Keychain Access, choose **Certificate Assistant → Create a Certificate…**, pick
   **Code Signing** as the certificate type, and name it (for example `Lora Voice Dev`).
2. Copy `.env.example` to `.env` (it's git-ignored) and set
   `CODESIGN_IDENTITY="Lora Voice Dev"`.
3. Run `make install` again.

### Upgrading from LightWhisper

Lora Voice was called LightWhisper. On first launch it brings over your settings, history,
recordings, and API key automatically. Because the app has a new identity, macOS asks for
Microphone and Accessibility access again, and you need to turn **Start at Login** back on if
you used it. You can then delete `/Applications/LightWhisper.app`.

## Using Lora Voice

The compact floating recorder (80 × 32 points) follows macOS appearance even when
the app has a separate theme. It shows dark bars on white in Light Mode and white
bars on near-black in Dark Mode. By default, a flowing wave moves with your voice
and flattens into a line when you pause. You can choose spring bars instead: seven thick bars
that spring up with your voice and settle softly into dots. Both switch to a spinner
while your dictation is processed. The display threshold only affects the animation.
Hover over the animation to see the microphone name. Drag the recorder to move it.

Turn on **Settings → Appearance → Live transcription preview** to see the latest
two lines of draft text above the recorder. The caption shares the recorder’s colors
and keeps text visible as each revision arrives. Short captions are centered,
while wrapped text stays left-aligned. The bubble fits the current phrase with
equal side padding. New words fade in while existing words stay visible.
macOS Reduce Motion disables these animations. The caption follows the recorder,
moves below it near the top edge, and lets clicks pass through. It disappears
when you stop or cancel. Only the final result goes to paste and History. Preview
is off by default because [AssemblyAI bills separately for preview session time](https://www.assemblyai.com/docs/dictation/live-preview).
Changes to this switch apply to the next recording.

The default shortcut is **⌥Space**. Lora Voice lives in the menu bar as its logo, a circle with
an L cut out of it. The icon turns purple while you're recording. The menu also has **Paste Last
Transcript**, the microphone picker, sound effects, and Start at Login.

- **Toggle** (default): press to start, press again to stop and paste.
- **Hold**: record while the shortcut is held.
- **Auto**: tap to keep recording until the next press, or hold for at least 300 ms to stop on
  release.
- Press **Esc** while recording or transcribing to cancel without pasting.

Shortcuts can tell left and right modifiers apart. Tap a modifier on its own (for example
`R⌘`) to use it as the trigger, or combine modifiers with a key. Home, End, Page Up, and Page
Down can be used without modifiers.

## Settings

Settings save as you change them. Open them from the menu bar icon → **Settings…** (⌘,).

| Section | What's there |
| --- | --- |
| **Home** | Setup status, dictation stats, and history with saved provider labels. Hover an entry to copy it, play its audio, or show it in Finder. |
| **AssemblyAI** | API key (with a Verify button), the **Topic** hint (Software Engineering, Business, Medical, Legal, and more, or your own description), and **Text Before Your Cursor**: use it as a hint, and context-aware paste |
| **Vocabulary** | Names, brands, and jargon sent to AssemblyAI as key terms, and words learned from history (each one can be removed) |
| **Shortcuts** | Add, change, or remove shortcuts and choose Toggle, Hold, or Auto |
| **Microphone** | System default or a priority list, input boost, auto gain, and keeping the mic warm |
| **Sound** | Recording sounds (Sound 1, Sound 2, Lora Keys or Lora Felt) and volume, and what happens to other apps' audio while you dictate |
| **Appearance** | Light/Dark theme, the recording animation (spring bars or flowing wave), live transcription preview, whether the recording indicator follows your cursor, and the always-on mini recorder |
| **Advanced** | Start at Login, recording tail, update checks, permission status, and the recordings folder |

**Lora Felt** is the default. Existing sound selections are preserved.
In **Settings → Sound**, select **Lora Keys** for a mechanical tap and crisp
release, or **Lora Felt** for a softer rising tap and a low, rounded release.
Selecting either previews both cues. Each set also has separate sounds for
cancellation, errors and pastes that take at least two seconds after release.
Run `python3 scripts/generate_lora_keys.py` to regenerate both original sets.

### Microphone

- **Use system default** follows the macOS input device.
- **Priority list**: drag your microphones into order. Lora Voice uses the first one that's
  connected, so unplugging a desk mic falls back to the next one automatically. Only physical
  inputs are listed; virtual and aggregate devices are hidden.
- **Keep microphone warm** keeps the input open for a while after a recording, so the next one
  starts capturing before the indicator appears and includes the last 300 ms of audio from before the shortcut.
- **Recording tail** (Advanced) keeps capturing for a few milliseconds after you stop, so your
  last syllable isn't clipped. The default is 25 ms, measured from the stop request. When auto gain
  detects a pause after speech, that default drops to 20 ms after 60 ms of silence, 10 ms
  after 80 ms, and zero after 100 ms. Custom tails above 25 ms keep their extra padding
  until the 100 ms cutoff.

## How it works

```
Shortcut → indicator + mic capture → audio streamed to AssemblyAI while you speak
        → stop → AssemblyAI returns formatted text → light local cleanup → paste
```

Lora Voice streams mono 16 kHz PCM over a US AssemblyAI Dictation WebSocket
for up to 20 minutes, including when preview is off. If preview stops, the
recording can still finish normally. If the socket fails or returns no text,
Lora Voice retries the complete recording as a WAV over HTTPS.

Lora Voice compares AssemblyAI’s fast rewrite with the original transcript from
the same response. If four consecutive words are missing, or at least four words
and a quarter of the transcript are missing overall, it uses the original before
local cleanup. The check allows for punctuation, common hesitation sounds and
spoken list numbers. This can preserve extra disfluencies. It cannot recover words
missing from the original recognition result.

The request includes your vocabulary and learned words (`keyterms_prompt`), your topic
and optional text before the cursor (`stt_prompt`), and a formatting instruction
(`llm_instruction`). With nearby text enabled, the live request sends recent dictations
as separate turns (`conversation_context`). The HTTP fallback includes those turns in
`stt_prompt`. Topic and vocabulary edits during a recording update the hints for
subsequent speech. Both paths use `rewrite_mode: fast`. For a single chat thought of up to
10 words, the prompt asks AssemblyAI to skip commas and periods while keeping question
marks, as in “Hello sir how are you today?” For single-line replies of up to
10 words, Lora Voice also removes commas around common greetings, reactions and
courtesy phrases locally. For example, “Just let me know, sir.” becomes “Just let
me know sir”. If any comma looks like a list separator or an unfamiliar phrase
boundary, the app keeps the commas. The prompt asks for paragraphs in longer messages and formats
enumerations and independent tasks as lists. If AssemblyAI leaves explicit labels
like “Number 1, update the header. Number 2, fix the links.” in prose, Lora Voice
puts each item on a numbered line. This local fallback requires at least two
consecutive labels starting at one, in digits or words (one through ten). If a one-line email has a named greeting and a signed closing with a different
first name, Lora Voice separates the greeting, body, closing, and signature locally.
The local cleanup collapses repeated lead-ins such as “For example, yeah, for example”,
removes trailing “but yeah” and comma-separated “you know” asides, and handles clear corrections such as “Tuesday, no wait,
Wednesday”. More complex changes of intent rely on AssemblyAI. The local rules
leave emphasis like “really, really” intact.

Lora Voice also tidies whitespace and drops the final period from a single sentence on one line,
regardless of length. Context-aware paste adjusts spacing and
capitalization to fit the text before the cursor.
It capitalizes the first word after sentence-ending punctuation or a line break, even when
an email editor inserts nonbreaking spaces or invisible markers. In Rex, Lora Voice uses the current
line before the cursor locally for spacing and capitalization. If the cursor is unavailable,
it looks for a visible prompt near the bottom and assumes the cursor is at its end.
Rex screen text is excluded from transcription hints.
When Sublime Text 4 provides no cursor text, Lora Voice can use the previous paste’s
last character locally for up to 30 seconds. Typing or clicking invalidates that fallback.
History and Paste Last retain the pasted capitalization without any added leading space.
Lora Voice restores your clipboard afterwards.

Learned words are names and terms (mixed case like "FAXedge", or capitalized mid-sentence and
unknown to the spell checker) that appear in at least two dictations. They only help recognition;
they never rewrite your text. A word scored below 80% confidence by AssemblyAI
doesn't count toward learning for that recording if its spelling remains in the
returned text. Missing scores and older history keep the previous behavior.

Recordings are limited to 20 minutes per dictation, which is AssemblyAI's limit. Dictation
is English-only for now.

## Privacy and security

- Audio and your vocabulary and topic are sent to AssemblyAI only while you dictate. There's no
  telemetry.
- Text before your cursor is read once when you start talking, using Accessibility. Password
  fields are never read. With **Use it for better accuracy** on, up to 1,000 characters of it and
  your last few dictations (kept in memory only, for 30 minutes) are sent with the request. API
  keys, tokens, passwords, private keys, card numbers, and US Social Security numbers are
  replaced with `[redacted]` on your Mac before anything is sent, and words that look like keys are
  never learned. Context-aware paste uses the text locally only. Turn either off in
  **Settings → AssemblyAI**.
- Once a day, Lora Voice asks GitHub's public API for the latest release's version number
  (`api.github.com/repos/edwinencomienda/lora-voice/releases/latest`). The request carries no
  account, settings or usage data, and it never downloads or installs anything on its own. Turn
  it off in **Settings → Advanced → Check for updates automatically**.
- Your API key is stored in `~/Library/Application Support/Lora Voice/`, encrypted with a key
  derived from this Mac's hardware ID. That prevents casual exposure, for example in a copied
  backup, but it doesn't protect against other software running as your user. Use a dedicated
  AssemblyAI key and revoke it from the dashboard if you think it has leaked.
- History (up to 100 transcripts) is stored in Lora Voice's preferences. The 10 most recent
  recordings are saved as WAV files in `~/Library/Application Support/Lora Voice/Recordings/`.
  **Settings → Home** shows the latest 10 dictations by default. Choose **View All** to see
  older entries or **Show Recent** to return to the latest 10. You can delete entries in either view.

### Reporting a vulnerability

Please don't open a public issue for security problems. Report them privately through
[GitHub's private vulnerability reporting](https://github.com/edwinencomienda/lora-voice/security/advisories/new)
(the repository's **Security** tab → **Report a vulnerability**).

## Development

```sh
swift build         # debug build
swift test          # run the test suite
make run            # build and run the debug binary from the terminal
```

| Command | What it does |
| --- | --- |
| `swift build` / `swift test` | Debug build / run the test suite |
| `make run` | Build and run the debug binary from the terminal (use this rather than `swift run`, which shows the legacy pre-macOS 26 look) |
| `make dev` | Like `make run`, but signs with `CODESIGN_IDENTITY` first |
| `make run-app` | Build the release `.app` in `.build/` and open it |
| `make install` | Build the release `.app` and copy it to `/Applications` |
| `make icon` | Regenerate `AppIcon.icns` from `tools/app-icon/logo.svg` |
| `make prod` | Universal, Developer ID–signed, notarized `build/LoraVoice.dmg` and `.zip`, the same as a release (needs `.env.prod`; see `.env.example`) |
| `scripts/release.sh` | Dry run of a release; `--publish` tags it and GitHub Actions publishes it. See [docs/RELEASING.md](docs/RELEASING.md) |

### Project layout

```
Sources/LoraVoice/           App: menu bar, recording, AssemblyAI client, settings, onboarding
Sources/LoraVoiceCore/       Pure, unit-tested logic (shortcuts, text cleanup, audio helpers)
Tests/LoraVoiceTests/        XCTest suite (swift test)
tools/                       Local diagnostics, prompt evaluation, and the app icon source (tools/app-icon)
website/                     Landing page at lora-voice.laravel.cloud (TanStack Start, deployed on Laravel Cloud)
```

## Contributing

Contributions are welcome, from typo fixes to new features.

- **Found a bug or have an idea?** [Open an issue](https://github.com/edwinencomienda/lora-voice/issues)
  with your macOS version, what you did, and what you expected. For bigger changes, open an
  issue first so we can agree on the approach.
- **Sending a pull request:**
  1. Fork the repo and create a branch from `main`.
  2. Keep the change focused, and add or update tests in `Tests/LoraVoiceTests` for logic changes.
  3. Run `swift build` and `swift test` before opening the PR.
  4. Update this README if you change user-facing behavior or settings, and add a line
     under `## [Unreleased]` in [CHANGELOG.md](CHANGELOG.md).
  5. Describe what changed and why, and add a screenshot for UI changes.
- **Keep secrets out.** Never commit API keys, `.env` files, certificates, or recordings.
  Only add assets you have the right to share (original work or compatible licenses).

## License

Lora Voice is released under the [MIT License](LICENSE).

Lora Voice is an independent project and isn't affiliated with or endorsed by AssemblyAI.
