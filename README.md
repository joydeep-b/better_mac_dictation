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
2. Set your OpenAI API key from the menu bar, or export `OPENAI_API_KEY`.
3. Double-press **Fn**, hold the second press, and speak. Release Fn to finish.
4. Review the bubble, then press **Enter** to insert (or wait 5s for auto-accept).

## Permissions

- **Microphone** — records while you hold Fn.
- **Accessibility** — finds the text cursor and pastes the final text.
- **Input Monitoring** — detects the global Fn double-press.

First launch walks you through these one at a time.

## Privacy

- Audio and the final transcript are sent to **OpenAI** for transcription and cleanup.
- Your API key is stored in the **macOS Keychain** (or read from `OPENAI_API_KEY`).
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
