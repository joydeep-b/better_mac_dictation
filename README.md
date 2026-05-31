# Better Mac Dictation

A macOS menu bar dictation prototype with live transcription, a caret-anchored review bubble, and one-shot insertion into the focused app.

Trigger: double-press Fn, then keep holding the second press to dictate. While you speak, the transcript appears in a floating speech bubble near the text cursor when macOS Accessibility can locate it. If the caret cannot be located reliably, the bubble falls back near the mouse pointer instead of the middle of the screen.

Releasing Fn commits the audio, waits briefly for the final transcript, runs a low-latency cleanup pass, and makes the bubble editable. Press Enter to insert the reviewed text into the focused app once, Shift+Enter to add a newline, or Esc to cancel.

The primary transcription path uses OpenAI Realtime transcription with `gpt-realtime-whisper`, 24 kHz mono PCM audio, `input_audio_buffer.append`, and manual `input_audio_buffer.commit`. Final transcript cleanup uses `gpt-5.4-mini` with minimal reasoning to remove speech disfluencies, fix likely speech-to-text mistakes, and convert spoken punctuation or emoticons such as "semicolon" and "frowny face" into typed characters.

## Build

```sh
./scripts/build_app.sh
```

The app bundle is created at:

```text
.build/Better Mac Dictation.app
```

## Permissions

The app needs:

- Microphone, to record audio.
- Accessibility, to locate the focused text cursor and paste transcript text into the focused app.
- Input Monitoring, for global Fn key detection.

Set your API key from the menu bar item or launch with `OPENAI_API_KEY`.
