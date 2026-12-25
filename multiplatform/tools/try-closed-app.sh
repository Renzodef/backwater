#!/usr/bin/env bash
# Tests what the system does with the app while it is closed: a headset, the widget, an assistant and a car start it again.
# The server is gone by then, so the music comes from the downloads.
# Use: try-closed-app.sh <folder for the output>. The app and its tests are installed, and ANDROID_SERIAL names the emulator.
set -euo pipefail
out=${1:?}
: "${ANDROID_SERIAL:?}"
app=app.backwater.music

part() {
  adb shell am instrument -w -e class app.backwater.android.ClosedAppTest -e part "$1" $app.test/androidx.test.runner.AndroidJUnitRunner > "$out/closed-$1.txt"
  grep -q '^OK (' "$out/closed-$1.txt" || { cat "$out/closed-$1.txt"; return 1; }
}
close_app() {
  local id
  id=$(adb shell pidof $app | tr -d '\r') || true
  [ -z "$id" ] || adb shell run-as $app kill -9 "$id"
  # Android may bring the service back by itself, but then it stays silent.
  sleep 3
  ! is_playing || { echo "The app still plays"; return 1; }
}
is_playing() {
  local sessions
  sessions=$(adb shell dumpsys media_session)
  sessions=${sessions#*package=$app}
  # Older versions of Android write a number.
  [[ "${sessions:0:1500}" == *state=PLAYING* || "${sessions:0:1500}" == *'{state=3,'* ]]
}
expect_music() {
  for _ in $(seq 40); do
    is_playing && { echo "Closed app: $1 starts the music"; return; }
    sleep 0.5
  done
  echo "Closed app: $1 does not start the music"
  adb shell dumpsys media_session > "$out/closed-session.txt"
  adb logcat -d -t 2000 > "$out/closed-log.txt"
  return 1
}

part before
close_app
adb shell input keyevent KEYCODE_MEDIA_PLAY
expect_music "a headset"
close_app
adb shell am start-foreground-service -n $app/app.backwater.android.PlaybackService -a app.backwater.PLAY_OR_PAUSE > /dev/null
expect_music "the widget"
close_app
adb shell am start -W -a android.media.action.MEDIA_PLAY_FROM_SEARCH -p $app --es query "'two halves'" > /dev/null
expect_music "an assistant"
close_app
part after
echo "Closed app: a car finds the downloads and goes on with the queue"
