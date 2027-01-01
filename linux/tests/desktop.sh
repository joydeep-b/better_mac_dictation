#!/usr/bin/env bash
# Always create a private X server. Never direct test keystrokes at the caller's session.
set -euo pipefail
cd "$(dirname "$0")/../.."
export BINARY="${BINARY:-$PWD/.build/linux/better-dictation}"
export AWESOME_CONFIG="${AWESOME_CONFIG:-/etc/xdg/awesome/rc.lua}"
test -x "$BINARY"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export HOME="$tmp" XDG_RUNTIME_DIR="$tmp" XDG_CONFIG_HOME="$tmp/config" XDG_DATA_HOME="$tmp/share" XDG_CACHE_HOME="$tmp/cache" XDG_SESSION_TYPE=x11
xvfb-run -a -s "-screen 0 1360x820x24 -nolisten tcp" dbus-run-session -- bash -eu <<'TEST'
awesome -c "$AWESOME_CONFIG" >"$HOME/awesome.log" 2>&1 &
wm=$!
sleep 1
"$BINARY" --autostart --demo
"$BINARY" --demo &
app=$!
trap 'kill "$app" "$wm" 2>/dev/null || true' EXIT
sleep .7
timeout 3 "$BINARY" --demo
kill -0 "$app"
tray_count() {
    xwininfo -root -tree | grep -c '"better-dictation": ("better-dictation" "better-dictation")'
}
test "$(tray_count)" = 1
awesome-client 'awesome.restart()' >/dev/null 2>&1 || true
sleep 1
test "$(tray_count)" = 1

active() { xdotool getactivewindow getwindowname; }
wait_for() {
    local title=$1
    for attempt in {1..80}; do
        if [[ $(active 2>/dev/null || true) == *"$title"* ]]; then return 0; fi
        sleep .1
    done
    echo "Expected $title. Active window is $(active)." >&2
    return 1
}
gesture() {
    xdotool key Control_L
    sleep .07
    xdotool keydown Control_L
    sleep .5
    xdotool keyup Control_L
}
selection() {
    xdotool key ctrl+a ctrl+c
    sleep .2
    timeout 2 xclip -o -selection clipboard
}
featherpad >"$HOME/editor.log" 2>&1 &
wait_for Untitled
sleep .4
target=$(xdotool getactivewindow)
geometry=$(xdotool getwindowgeometry "$target")
gesture
wait_for Review
bubble=$(xdotool getactivewindow)
xprop -id "$bubble" WM_WINDOW_ROLE | grep -q BetterDictationBubble
xprop -id "$bubble" _NET_WM_STATE | grep -q _NET_WM_STATE_SKIP_TASKBAR
test "$(xdotool getwindowgeometry "$target")" = "$geometry"
xdotool key Escape
wait_for Untitled
xprop -root -f _SCREENSAVER_STATUS 32a -set _SCREENSAVER_STATUS LOCK
gesture
sleep .5
test "$(xdotool getactivewindow)" = "$target"
xprop -root -remove _SCREENSAVER_STATUS
sleep .2
xdotool key Control_L
xdotool key ctrl+c
sleep .5
test "$(xdotool getactivewindow)" = "$target"
gesture
wait_for Review
xdotool key ctrl+a
xdotool type 'Edited.'
sleep 5.3
test "$(xdotool getactivewindow)" = "$bubble"
gesture
wait_for Review
printf 'prior' | xclip -selection clipboard
xdotool key Return
sleep 1
test "$(xdotool getactivewindow)" = "$target"
test "$(timeout 2 xclip -o -selection clipboard)" = prior
test "$(selection)" = "Edited. Here is another thought. "
echo "FeatherPad passed cancellation, continuation, single paste, layout and clipboard checks"
xdotool key ctrl+End
gesture
wait_for Cleaning
xdotool key Return
sleep 1.5
test "$(selection)" = "Edited. Here is another thought. this is a dictation demo "
echo "Early Enter passed"

gesture
wait_for Review
xdotool windowactivate "$target"
sleep .5
xprop -id "$bubble" _NET_WM_NAME | grep -q 'Copy to recover'
xdotool windowactivate --sync "$bubble"
wait_for "Copy to recover"
sleep .2
xdotool key Escape
wait_for Untitled
echo "Lock and focus-loss checks passed"

konsole --separate --nofork -e /bin/bash -c 'IFS= read -r line; printf "%s" "$line" > "$HOME/result"; sleep 1' >"$HOME/konsole.log" 2>&1 &
wait_for Konsole
sleep .5
gesture
wait_for Review
xdotool key Return
sleep .8
wait_for Konsole
xdotool key Return
sleep .4
test "$(cat "$HOME/result")" = "This is a dictation demo. "
echo "Konsole passed"

if command -v google-chrome-stable >/dev/null; then
    echo '<title>Dictation Test</title><textarea autofocus style="width:95%; height:95%"></textarea>' >"$HOME/test.html"
    google-chrome-stable --user-data-dir="$HOME/profile" --password-store=basic --disable-sync \
        --disable-background-networking --disable-component-update --no-first-run --no-default-browser-check \
        "file://$HOME/test.html" >"$HOME/chrome.log" 2>&1 &
    chrome=$!
    timeout 25 xdotool search --sync --onlyvisible --name 'Dictation Test' >/dev/null
    sleep 1
    wait_for 'Dictation Test'
    xdotool getactivewindow mousemove --window %1 200 260 click 1
    gesture
    wait_for Review
    wait_for 'Dictation Test'
    sleep .7
    test "$(selection)" = "This is a dictation demo. "
    echo "Chrome passed timed paste"
    kill "$chrome"
    wait "$chrome" || true
else
    echo "Chrome unavailable, skipped browser check"
fi
TEST
