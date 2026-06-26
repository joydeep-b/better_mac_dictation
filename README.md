# Better Mac Dictation

Menu bar dictation for macOS: speak, review in a floating bubble, insert once.

## What it does

- Streams live transcription into a speech bubble near your text cursor (or mouse pointer as fallback).
- Cleans up the final transcript (disfluencies, spoken punctuation, likely ASR errors) and lets you edit before inserting.
- Auto-accepts after 5 seconds if you don't interact; Enter inserts, Esc cancels.
- Double-press Fn again during review to continue dictating and append more text.

## Quick start

```sh
./scripts/build_app.sh
open ".build/Better Mac Dictation.app"
```

1. Complete the guided onboarding for permissions (first launch).
2. Set your OpenAI API key from the menu bar.
3. Double-press **Fn**, hold the second press, and speak. Release Fn to finish.
4. Review the bubble, then press **Enter** to insert (or wait 5s for auto-accept).

## Permissions

- **Microphone** — records while you hold Fn.
- **Accessibility** — finds the text cursor and pastes the final text.
- **Input Monitoring** — detects the global Fn double-press.

First launch walks you through these one at a time.

## Development

While iterating locally, macOS may treat each unsigned rebuild as a new app and ask you to re-grant Accessibility and Input Monitoring. Sign the bundle with a stable developer identity so permissions survive rebuilds:

```sh
security find-identity -v -p codesigning
echo 'Apple Development: Your Name (TEAMID)' > .codesign_identity
./scripts/build_app.sh
open ".build/Better Mac Dictation.app"
```

The first signed build may still require removing the old entry in System Settings and granting permissions once. After that, keep the same bundle id (`local.better-mac-dictation`), app path (`.build/Better Mac Dictation.app`), and signing identity across rebuilds. `CODESIGN_IDENTITY="..." ./scripts/build_app.sh` overrides `.codesign_identity` for one-off builds.

Without `CODESIGN_IDENTITY` or `.codesign_identity`, `./scripts/build_app.sh` still works but prints a warning and permissions may not persist.

## Privacy

- Audio and the final transcript are sent to **OpenAI** for transcription and cleanup.
- Your API key is stored in the **macOS Keychain**.
- Caret location is read via Accessibility only to position the bubble.
- The last 10 transcripts are kept **in memory** for the session (Recent Transcriptions menu); they are not written to disk.
- Nothing else is transmitted.

## License

MIT — see [LICENSE](LICENSE).

<details>
<summary>How it works (details)</summary>

- **Transcription:** OpenAI Realtime API, `gpt-realtime-whisper`, 24 kHz mono PCM.
- **Cleanup:** `gpt-5.4-mini` with minimal reasoning — removes filler words, fixes likely mishearings, converts spoken punctuation/emoticons.
- **Bubble placement:** Accessibility caret bounds when available; mouse pointer otherwise.
- **Insert:** single Cmd+V paste into the focused app after you commit.

</details>
