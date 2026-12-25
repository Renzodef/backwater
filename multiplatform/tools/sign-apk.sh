#!/bin/sh
# Signs the Android package of the build server with the key of the project, so that a newer version installs over an older one.
# The key and its password are in a private folder on the computer of the owner, never in the repository.
# Usage: multiplatform/tools/sign-apk.sh <package of the build server> <signed package>
set -eu
[ $# -eq 2 ] || { echo "Usage: $0 <package of the build server> <signed package>"; exit 2; }
keys=${BACKWATER_SIGNING:-$HOME/Library/Application Support/BackwaterSigning}
sdk=${ANDROID_HOME:-$HOME/Library/Android/sdk}
tools=$sdk/build-tools/$(ls "$sdk/build-tools" | sort -V | tail -1)
"$tools/apksigner" sign --ks "$keys/android.p12" --ks-key-alias backwater --ks-pass "file:$keys/android.password" \
  --v4-signing-enabled false --in "$1" --out "$2"
"$tools/zipalign" -c -P 16 4 "$2"
"$tools/apksigner" verify --print-certs "$2"
