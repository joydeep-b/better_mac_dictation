# Better Dictation on Linux

This is a separate C++17 and Qt 6 application for Ubuntu 24.04 or newer, Xorg and AwesomeWM. It needs an XEmbed tray and XInput 2.1. Native Wayland and XWayland sessions are unsupported. No Swift toolchain or elevated input privileges are required.

## Build and install

Run these commands in the repository root on the target machine.

```sh
sudo apt install build-essential cmake ninja-build pkg-config qt6-base-dev qt6-websockets-dev \
  qt6-svg-dev qt6-qpa-plugins libx11-dev libxi-dev libxtst-dev libxcb1-dev \
  libpulse-dev libsecret-1-dev libatspi2.0-dev x11-utils x11-xserver-utils
./scripts/build_linux.sh
ctest --test-dir .build/linux --output-on-failure
./scripts/install_linux.sh
"$HOME/.local/bin/better-dictation" --demo
```

The build is in `.build/linux`. The install script builds and installs the executable, desktop launcher and icon under `~/.local`. Include `~/.local/bin` in the desktop session's PATH for the launcher. Set `PREFIX` to change the destination. If using a private Ubuntu Qt SDK on a system with matching Qt Core, Gui, Network, DBus and XCB plugins, pass `-DBUNDLE_QT_EXTRAS=ON` to install local copies of Widgets, Svg and WebSockets. Rebuild these copies when upgrading Qt.

## Try the gesture

1. In an X11 session, focus an empty text field. Find the microphone beside the clock. Demo mode identifies itself in the menu, tooltip and bubble. It uses simulated text and skips microphone, credential and API access.
2. Tap and release **Left Ctrl**. Within **350 ms** press **Left Ctrl** again and hold it for at least **200 ms**. Keep holding as you speak. The first 200 ms are buffered locally in live mode. Short holds and immediate shortcuts discard that buffer. A chord later in a recording cancels it but audio may already have been transmitted.
3. Release Left Ctrl to finish. During cleanup, **Enter** accepts the raw draft. In review, **Enter** accepts, **Shift+Enter** adds a line and **Esc** cancels. Without interaction the five-second countdown inserts the text. Typing, clicking or scrolling stops it. Repeat the gesture in review to add speech to an edited draft.
4. Quit from the tray before switching between demo and live mode. Each display allows one instance.

Start **Better Dictation** from the launcher or run `~/.local/bin/better-dictation`. Use **Set OpenAI API Key** to store your own key in Secret Service or uncheck the keyring option for this session only. The default input must be available through PulseAudio or PipeWire Pulse. Run **Check Setup** if needed. A locked or missing Secret Service provider may require unlocking or starting GNOME Keyring. The input opens only during a recording.

The Linux defaults use [GPT-Live-Transcribe](https://developers.openai.com/api/docs/guides/realtime-transcription) with English and low delay, then [GPT-5.6 Sol](https://developers.openai.com/api/docs/models/gpt-5.6-sol) with low reasoning and the [Priority tier](https://developers.openai.com/api/reference/resources/responses/methods/create). API usage can incur charges. The two model names and service settings are editable. **Restore Defaults** takes effect when you save. An incomplete cleanup keeps the raw text available for manual review.

## AwesomeWM

Reuse the existing tray. If needed, put `wibox.widget.systray(),` in the right-hand widget group of the top bar beside the clock. Awesome controls icon ordering and normally displays the tray on the primary screen.

**Start at Login** defaults to off. To enable the toggle, add this hook once to `~/.config/awesome/rc.lua` outside the per-screen loop. Then enable the menu preference. An Awesome restart will also run the hook. Duplicate launches exit quietly.

```lua
awful.spawn({ os.getenv("HOME") .. "/.local/bin/better-dictation", "--autostart" }, false)
```

The preview ignores pointer and keyboard input. The review window sets `WM_WINDOW_ROLE` to `BetterDictationBubble`. If custom rules tile or decorate it, add this entry after general rules inside `awful.rules.rules`.

```lua
{ rule = { role = "^BetterDictationBubble$" },
  properties = { floating = true, ontop = true, skip_taskbar = true,
                 titlebars_enabled = false, border_width = 0 } },
```

Check changes with `awesome -k -c "$HOME/.config/awesome/rc.lua"` before restarting Awesome. The installer never edits your configuration. Run XScreenSaver for the lock protection on this desktop. The app watches XScreenSaver state and cancels on blank or lock. Other lockers may need separate integration. The live app uses AT-SPI geometry when available and falls back to the target window or pointer.

## Insertion and recovery

The app uses the X11 CLIPBOARD selection and XTest. It sends Ctrl+V, or Ctrl+Shift+V for recognized terminals including Konsole and GNOME Terminal. Multiline terminal text requires explicit acceptance. Review it carefully because a terminal may execute pasted commands. For a custom binding, inspect `WM_CLASS` with `xprop WM_CLASS`, quit the app and add a lower-case class entry under `[paste]` in `~/.config/better-dictation/better-dictation.conf` (or the corresponding XDG config directory).

```ini
[paste]
konsole=ctrl+shift+v
xterm=copy
myeditor=ctrl+v
```

The app checks the X11 client, keyboard focus and clipboard before sending one paste. X11 cannot verify the text field inside a browser tab or confirm the destination accepted the paste. If focus changes, use **Copy** or **Recover Draft**. **Recent Transcriptions** keeps ten entries in memory, including canceled reviews. The app tries to restore prior text and image clipboard formats after a text request, up to 8 MiB, while it still owns the clipboard. Clipboard managers can retain copies.

## Privacy

Live dictation sends audio and the new transcript segment to OpenAI. The app observes global key events for the gesture without logging keystrokes. It keeps audio in memory and does not put API keys in ordinary settings. **Review Last Cleanup** includes the request, response, requested and returned tiers, and failure details. Reports contain dictated text. Manual export creates a new owner-only file. Automatic failure reports are off by default. When enabled they go to `$XDG_STATE_HOME/better-dictation/cleanup` or `~/.local/state/better-dictation/cleanup`. Turning saving off leaves existing reports in place.

## Verification and removal

CTest uses simulated audio, a loopback WebSocket and a loopback HTTP server. It requires no API key. For the optional desktop regression suite install `xvfb xauth xdotool xclip dbus-x11 awesome featherpad konsole` and optionally Google Chrome. The script creates an isolated X server and a temporary home directory. It uses the packaged Awesome configuration unless you set `AWESOME_CONFIG`.

```sh
bash linux/tests/desktop.sh
```

For a live check, dictate a short non-sensitive sentence, edit it, append a second segment and confirm one insertion. Check your microphone, lock screen, monitor boundaries and focus behavior on your actual desktop.

To uninstall, delete the saved key from **Set OpenAI API Key**, quit, remove the optional Awesome hook and remove these installed files. If you chose private Qt libraries, also remove the app-specific `~/.local/lib/better-dictation` directory. Keep or delete your preferences and exported reports separately.

```sh
rm -f ~/.local/bin/better-dictation ~/.local/share/applications/better-dictation.desktop \
  ~/.local/share/icons/hicolor/scalable/apps/better-dictation.svg
```
