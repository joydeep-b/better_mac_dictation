# Better Mac Dictation

Dictate from the macOS menu bar, review the text in a floating bubble, and insert it in one paste.

For Ubuntu with AwesomeWM on X11, see the [Linux build, setup and demo](linux/README.md).

## What it does

- Streams live transcription into a speech bubble near your text cursor (or mouse pointer as fallback).
- Cleans up the final transcript (disfluencies, spoken punctuation, likely ASR errors) and lets you edit before inserting.
- Auto-accepts after 5 seconds of review if you don't interact. Enter inserts, Shift+Enter adds a line, and Esc cancels.
- Press Enter during cleanup to insert the draft immediately. If cleanup fails, a warning identifies the raw transcript so you can edit it.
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

## Menu bar and settings

- **Start at Login** registers the current app with macOS. Keep the bundle at a stable location.
- **Settings** lets you change the transcription model, language and delay, plus the cleanup model, reasoning effort, service tier and output token limit. Leave the limit blank for automatic sizing.
- New installations and **Reset to Defaults** use Priority cleanup. Saved Standard, Flex and Priority choices are preserved.
- **Recent Transcriptions** copies a previous draft to the clipboard.
- **Review Last Cleanup** shows the request, response, requested and returned service tiers, and any error. You can copy individual sections or use **Save to File** to export the report.

## Permissions

- **Microphone** — records while you hold Fn.
- **Accessibility** — finds the text cursor and pastes the final text.
- **Input Monitoring** — detects the global Fn double-press.

First launch walks you through these one at a time.

## Development

Run `swift test` to check settings, cleanup behavior and report privacy using simulated API responses.

While iterating locally, macOS may treat each unsigned rebuild as a new app and ask you to re-grant Accessibility and Input Monitoring. Sign the bundle with a stable developer identity to keep permissions across rebuilds.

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
- Recent Transcriptions keeps up to 10 entries in memory, including canceled drafts. The last cleanup report is also available in memory.
- **Cleanup reports contain dictated text.** The authorization header is redacted. Automatic saving is off by default. If you enable **Save failed cleanup reports to disk** in Settings, failed requests and responses are saved in `~/Library/Logs/BetterMacDictation/cleanup/` with owner-only permissions. **Reveal in Finder** opens the folder's location. Turning the option off leaves existing reports in place.
- The separate `~/Library/Logs/BetterMacDictation.log` records operational details such as the destination app, position source and request failures. Clipboard managers may retain text you paste or copy.

## License

MIT — see [LICENSE](LICENSE).

<details>
<summary>How it works (details)</summary>

- **Transcription** uses the OpenAI Realtime API with 24 kHz mono PCM. Defaults are `gpt-realtime-whisper`, English and low delay.
- **Cleanup** uses the Responses API with `gpt-5.5` and low reasoning effort by default. The app retries once for selected network failures and HTTP 5xx responses.
- **Bubble placement** uses the caret bounds when available, then the focused element, window or mouse pointer.
- **Insertion** uses a single Cmd+V paste into the original app after you accept the text.

</details>
