#!/bin/sh

## archive and upload the app to ios App store

set -eu

cd "$(dirname "$0")"
. ./build_defines.sh

# Ensure Xcode export uses Apple's rsync implementation.
# In case user installed custom rsync in homebrew for example
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"

# Faster than `flutter clean` (avoids Flutter tool startup and keeps .dart_tool).
# Needed because leftover compile fragments can get packaged into the IPA and fail App Store upload.
echo "Cleaning build folder"
rm -rf build

echo "Building the app"
sh ../scripts/record_build.sh . flutter build ipa --release

echo "Opening Transporter"
open -a "Transporter" "build/ios/ipa/Quantus.ipa"