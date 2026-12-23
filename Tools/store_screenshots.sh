#!/bin/sh
# Draws the App Store pictures into AppStore/screenshots, in every language of the store page.
set -eu
cd "$(dirname "$0")/.."
swift build --product backwater-snapshots
tool=.build/debug/backwater-snapshots
xcrun xcstringstool compile App/Localizable.xcstrings --output-directory .build/debug
rm -rf AppStore/screenshots
"$tool" AppStore/screenshots/en-US --store -AppleLanguages "(en)" &
"$tool" AppStore/screenshots/it --store -AppleLanguages "(it)" &
wait
