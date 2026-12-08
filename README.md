# Lora Voice

Fast, accurate dictation for macOS, powered by the
[AssemblyAI Dictation API](https://www.assemblyai.com/docs/dictation).

Press a shortcut in any app, speak, and press it again. Lora Voice streams your voice to
AssemblyAI while you talk and pastes clean, punctuated text where your cursor is. AssemblyAI
removes filler words and fixes self-corrections ("Tuesday, no wait, Wednesday") on its side,
so there's no second AI pass and no extra API key.

- Native SwiftUI menu bar app with no dependencies beyond Apple frameworks
- Audio streams to AssemblyAI while you speak, so text is ready almost as soon as you stop
- Custom vocabulary and topic hints for names, brands, and jargon
- Left/right modifier shortcuts (for example right ⌘), with Toggle, Hold, or Auto behavior
- Microphone priority list with automatic fallback when a mic is unplugged
- Local history of your last 100 dictations, with playback of the last 10 recordings

## Requirements

- macOS 14 Sonoma or later
- Xcode 16 or the Swift 6 toolchain (to build from source)
- An [AssemblyAI account](https://www.assemblyai.com/dashboard/signup) and API key.
  Dictation is billed to your AssemblyAI account; see [pricing](https://www.assemblyai.com/pricing).

## Install from source

```sh
git clone https://github.com/edwinencomienda/lora-voice.git
cd lora-voice
make install        # builds a release .app and copies it to /Applications
open "/Applications/Lora Voice.app"
```

On first launch a short setup window walks you through three steps:

1. **Connect AssemblyAI.** Paste your API key from the
   [AssemblyAI dashboard](https://www.assemblyai.com/dashboard/api-keys). Lora Voice checks
   it with AssemblyAI before saving.
2. **Allow microphone access.**
3. **Allow Accessibility.** This lets your shortcut work in every app and lets Lora Voice
   paste into the focused text field.

Each step ticks off as soon as it's done. You can reopen setup any time from the menu bar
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

### Other make targets

| Command | What it does |
| --- | --- |
| `swift build` / `swift test` | Debug build / run the test suite |
| `make run` | Build and run the debug binary from the terminal (use this rather than `swift run`, which shows the legacy pre-macOS 26 look) |
| `make dev` | Like `make run`, but signs with `CODESIGN_IDENTITY` first |
| `make run-app` | Build the release `.app` in `.build/` and open it |
| `make icon` | Regenerate `AppIcon.icns` from `tools/app-icon/logo.svg` |
| `make sign`, `make dmg`, `make prod` | Developer ID signing, notarization, and DMG (needs `.env.prod`; see `.env.example`) |

### Upgrading from LightWhisper

Lora Voice was called LightWhisper. On first launch it brings over your settings, history,
recordings, and API key automatically. Because the app has a new identity, macOS asks for
Microphone and Accessibility access again, and you need to turn **Start at Login** back on if
you used it. You can then delete `/Applications/LightWhisper.app`.

## Using Lora Voice

The default shortcut is **⌥Space**. Lora Voice lives in the menu bar as its logo, a circle with an L cut out of it. The icon turns
purple while you're recording. The menu also has **Paste Last Transcript**, the microphone picker, sound effects, and Start at Login.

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
| **Home** | Setup status, dictation stats, and history. Hover an entry to copy it, play its audio, or show it in Finder. |
| **AssemblyAI** | API key (with a Verify button) and the **Topic** hint (Software Engineering, Business, Medical, Legal, and more, or your own description) |
| **Vocabulary** | Names, brands, and jargon sent to AssemblyAI as key terms |
| **Shortcuts** | Add, change, or remove shortcuts and choose Toggle, Hold, or Auto |
| **Microphone** | System default or a priority list, input boost, auto gain, and keeping the mic warm |
| **Sound** | Start/stop sound (Sound 1 or Sound 2) and volume, and what happens to other apps' audio while you dictate |
| **Appearance** | Light/Dark theme, whether the recording indicator follows your cursor, and the always-on mini recorder |
| **Advanced** | Start at Login, recording tail, permission status, and the recordings folder |

### Microphone

- **Use system default** follows the macOS input device.
- **Priority list**: drag your microphones into order. Lora Voice uses the first one that's
  connected, so unplugging a desk mic falls back to the next one automatically. Only physical
  inputs are listed; virtual and aggregate devices are hidden.
- **Keep microphone warm** keeps the input open for a while after a recording, so the next one
  starts instantly and includes the second of audio before you pressed the shortcut.
- **Recording tail** (Advanced) keeps capturing for a few milliseconds after you stop, so your
  last syllable isn't clipped. The default is 25 ms.

## How it works

```
Shortcut → indicator + mic capture → audio streamed to AssemblyAI while you speak
        → stop → AssemblyAI returns formatted text → light local cleanup → paste
```

Lora Voice sends each recording to AssemblyAI's live dictation endpoint as one streamed
upload. The request includes your vocabulary (`keyterms_prompt`), your topic (`stt_prompt`), and
a short formatting instruction (`llm_instruction`, in `rewrite_mode: fast`). Locally, Lora Voice only
tidies whitespace and drops a trailing period before pasting. It restores your clipboard
afterwards.

Recordings are limited to 20 minutes per dictation, which is AssemblyAI's limit. Dictation
is English-only for now.

## Privacy and security

- Audio and your vocabulary and topic are sent to AssemblyAI only while you dictate. Nothing
  else leaves your Mac. There's no telemetry.
- Your API key is stored in `~/Library/Application Support/Lora Voice/`, encrypted with a key
  derived from this Mac's hardware ID. That prevents casual exposure, for example in a copied
  backup, but it doesn't protect against other software running as your user. Use a dedicated
  AssemblyAI key and revoke it from the dashboard if you think it has leaked.
- History (up to 100 transcripts) is stored in Lora Voice's preferences. The 10 most recent
  recordings are saved as WAV files in `~/Library/Application Support/Lora Voice/Recordings/`.
  Delete history entries from **Settings → Home**.

## Project layout

```
Sources/LoraVoice/           App: menu bar, recording, AssemblyAI client, settings, onboarding
Sources/LoraVoiceCore/       Pure, unit-tested logic (shortcuts, text cleanup, audio helpers)
Tests/LoraVoiceTests/        XCTest suite (swift test)
tools/                       Local diagnostics, prompt evaluation, and the app icon source (tools/app-icon)
website/                     Landing page (TanStack Start on Cloudflare Workers)
```

## Contributing

Issues and pull requests are welcome. Before opening a PR, run `swift build` and `swift test`.
Never commit API keys or `.env` files.
