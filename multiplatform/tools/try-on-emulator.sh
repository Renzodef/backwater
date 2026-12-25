#!/usr/bin/env bash
# Runs the tests of the Android app on a new emulator and takes pictures of the invented library.
# Use: try-on-emulator.sh <version of the Android API>
# It is made for the build server: it creates an emulator of its own and must not be used on a computer with emulators in use.
set -euo pipefail
[ -n "${CI:-}" ] || { echo "Only for the build server"; exit 1; }
cd "$(dirname "$0")/.."
sdk=${ANDROID_HOME:?}
api=${1:?}
image="system-images;android-$api;default;x86_64"
tools="$sdk/cmdline-tools/latest/bin"
export PATH="$tools:$sdk/platform-tools:$sdk/emulator:$PATH"
export ANDROID_AVD_HOME=$HOME/.android/avd
out=$PWD/check/android-$api
mkdir -p "$out" "$ANDROID_AVD_HOME"

# The computer lends its processor to the emulator. Without this it would take an hour.
echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' | sudo tee /etc/udev/rules.d/99-kvm.rules >/dev/null
sudo udevadm control --reload-rules
sudo udevadm trigger --name-match=kvm

# The licenses are accepted on the build server already. No input, so a new one would stop here.
sdkmanager --install "platform-tools" "emulator" "$image" < /dev/null > "$out/sdk.txt" 2>&1 || { tail -40 "$out/sdk.txt"; exit 1; }
echo no | avdmanager create avd --force --name backwater --package "$image" --device pixel_7 > /dev/null
emulator -avd backwater -no-window -no-audio -no-boot-anim -no-snapshot -gpu swiftshader_indirect -memory 3072 -cores 4 > "$out/emulator.txt" 2>&1 &
emulator=$!
trap 'adb logcat -d -t 4000 > "$out/log.txt" 2>/dev/null || true; adb emu kill > /dev/null 2>&1 || true; wait $emulator || true' EXIT

is_ready() { [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; }
for _ in $(seq 240); do
  is_ready && break
  kill -0 $emulator 2>/dev/null || break
  sleep 2
done
is_ready || { echo "The emulator did not start"; tail -40 "$out/emulator.txt"; exit 1; }
# A new phone has a lot to do at first, and says so with windows that would lie over the app.
adb shell settings put global hide_error_dialogs 1
adb shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS > /dev/null || true
sleep 30
adb shell settings put global window_animation_scale 0
adb shell settings put global transition_animation_scale 0

app=app.backwater.music
adb install -r androidApp/build/outputs/apk/debug/androidApp-debug.apk
adb install -r androidApp/build/outputs/apk/androidTest/debug/androidApp-debug-androidTest.apk
timeout 1200 adb shell am instrument -w -r $app.test/androidx.test.runner.AndroidJUnitRunner | tee "$out/tests.txt" | grep -vE 'INSTRUMENTATION_STATUS: (id|stream|numtests|current)=|STATUS_CODE'
adb pull "/sdcard/Android/data/$app/files/." "$out/" || true

ANDROID_SERIAL=emulator-5554 tools/try-closed-app.sh "$out" | tee "$out/closed.txt" || has_failed=1

picture() { adb exec-out screencap -p > "$out/$1.png"; }
adb shell am force-stop $app
adb shell am start -W -n $app/app.backwater.android.MainActivity --ez demo true
sleep 6
picture demo-light
adb shell cmd uimode night yes
sleep 3
picture demo-dark

# The package for users has other settings than the one for tests, so it has to start as well.
adb uninstall $app > /dev/null
adb install androidApp/build/outputs/apk/release/androidApp-release.apk
# Android 8 cannot always empty its log. Then a crash is only harder to find in it.
adb logcat -c || true
adb shell am start -W -n $app/app.backwater.android.MainActivity
sleep 6
picture release
adb shell pidof $app > /dev/null || { echo "The app has crashed"; adb logcat -d -b crash; exit 1; }

grep -q '^OK (' "$out/tests.txt" || { echo "The tests on the emulator have failed"; exit 1; }
[ -z "${has_failed:-}" ] || { echo "The system could not start the closed app"; exit 1; }
