#!/bin/bash

## Build the notarized Developer ID DMG of the macOS app, for mainnet, at the
## commit checked out. CI runs it when a pull request labelled desktop-release
## merges (see .github/workflows/publish_desktop_release.yml); it runs on a
## Mac as well, to look into a failed CI build.
##
##   ./build_macos_dmg.sh --profile <file> --notary-profile <name>
##
## --profile        the Developer ID provisioning profile of
##                  com.quantus.desktop-wallet, with push
## --notary-profile a notarytool login saved in the keychain with
##                  `xcrun notarytool store-credentials <name> ...`
##
## The keychain must hold the team's Developer ID Application certificate.
## The App Store build signs automatically; for this build the script signs
## Runner manually with the profile, and puts the project back when it ends.
## The DMG is build/macos/dmg/Quantus-Wallet-<X.Y.Z>.dmg.
##
## Unlike the App Store build, it updates itself with Sparkle: the script adds
## Sparkle to the pods (QUANTUS_SPARKLE=1, see macos/Podfile), its settings to
## Info.plist and the sandbox exceptions its installer needs to the
## entitlements, all for this build only. Sparkle reads the feed that
## .github/workflows/publish_desktop_appcast.yml writes when a release is
## published, and trusts only updates signed with the private key of
## SPARKLE_PUBLIC_KEY.

set -euo pipefail

cd "$(dirname "$0")"

BUNDLE_ID=com.quantus.desktop-wallet
TEAM=8BRRAHLVW5
APP_NAME="Quantus Wallet"
PROJECT=macos/Runner.xcodeproj/project.pbxproj
INFO_PLIST=macos/Runner/Info.plist
# Every DMG ever shipped reads its updates here, so it can never change. The
# website redirects it to appcast.xml on this repository's branch
# desktop-appcast (push_appcast.sh).
SPARKLE_FEED=https://www.quantus.com/desktop-wallet/appcast.xml
SPARKLE_PUBLIC_KEY=J+GqcMd7OpLTUWqjAWqhYuEOF7kUAQosFFAfZTOc/u8=
ARCHIVE="build/macos/$APP_NAME.xcarchive"
EXPORT=build/macos/developer-id
DMG_DIR=build/macos/dmg
# Runner's Release build settings in the project file.
RUNNER_RELEASE='33CC10FD2044A3C60003C045 /\* Release \*/ = \{'

fail() { echo "Error: $*" >&2; exit 1; }

PROFILE=""
NOTARY_PROFILE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --profile)
      [ $# -ge 2 ] || fail "--profile needs the Developer ID provisioning profile."
      PROFILE="$2"
      shift 2
      ;;
    --notary-profile)
      [ $# -ge 2 ] || fail "--notary-profile needs the name of a notarytool keychain profile."
      NOTARY_PROFILE="$2"
      shift 2
      ;;
    *) fail "Unknown option: $1" ;;
  esac
done
[ -n "$PROFILE" ] || fail "Give the Developer ID provisioning profile: --profile <file>."
[ -n "$NOTARY_PROFILE" ] || fail "Give the notarytool keychain profile: --notary-profile <name>."
[ -f "$PROFILE" ] || fail "No such profile: $PROFILE"

# What is shipped must be a commit that can be found again, and the project is
# put back from it at the end.
git diff --quiet HEAD || fail "There are uncommitted changes. Commit or stash them first."

[ "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.app-sandbox' macos/Runner/Release.entitlements)" = "true" ] \
  || fail "macos/Runner/Release.entitlements is not sandboxed; the DMG is sandboxed like the App Store build."

VERSION=$(sed -n -E 's/^version: ([0-9]+\.[0-9]+\.[0-9]+)\+[0-9]+$/\1/p' pubspec.yaml)
[ -n "$VERSION" ] || fail "pubspec.yaml has no version of the form X.Y.Z+N."

WORK=$(mktemp -d "${TMPDIR:-/tmp}/build-macos-dmg.XXXXXX")
DMG="$DMG_DIR/Quantus-Wallet-$VERSION.dmg"
# On any end: the project and Info.plist as committed, no work files; on a
# failure also no DMG, so one that is not notarized cannot be shipped by
# mistake.
clean_up() {
  local status=$?
  git checkout -q HEAD -- "$PROJECT" "$INFO_PLIST"
  rm -rf "$WORK"
  [ "$status" -eq 0 ] || rm -f "$DMG"
}
trap clean_up EXIT
trap 'exit 130' INT TERM

# The profile: Developer ID (for all devices, no device list), for this app,
# with push.
security cms -D -i "$PROFILE" > "$WORK/profile.plist" || fail "Could not read the profile $PROFILE."
profile_value() { /usr/libexec/PlistBuddy -c "Print :$1" "$WORK/profile.plist" 2> /dev/null || true; }
[ "$(profile_value Entitlements:com.apple.application-identifier)" = "$TEAM.$BUNDLE_ID" ] \
  || fail "The profile is for $(profile_value Entitlements:com.apple.application-identifier), not $TEAM.$BUNDLE_ID."
[ "$(profile_value Entitlements:com.apple.developer.aps-environment)" = "production" ] \
  || fail "The profile has no push. Make it again after turning on Push Notifications for the App ID."
[ "$(profile_value ProvisionsAllDevices)" = "true" ] \
  || fail "The profile is not a Developer ID profile."
PROFILE_UUID=$(profile_value UUID)
[[ "$PROFILE_UUID" =~ ^[0-9A-Fa-f-]+$ ]] || fail "The profile has no UUID."

IDENTITIES=$(security find-identity -v -p codesigning | grep -F "Developer ID Application" | grep -F "($TEAM)" || true)
[ "$(printf '%s' "$IDENTITIES" | grep -c .)" -eq 1 ] \
  || fail "Expected one Developer ID Application certificate of team $TEAM in the keychain; found: ${IDENTITIES:-none}"
IDENTITY=$(printf '%s' "$IDENTITIES" | awk '{ print $2 }')

PROFILES_DIR="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
mkdir -p "$PROFILES_DIR"
cp "$PROFILE" "$PROFILES_DIR/$PROFILE_UUID.provisionprofile"

echo "Building the DMG of $VERSION on mainnet from $(git rev-parse --short HEAD)"

flutter pub get --enforce-lockfile
# Leftovers of earlier builds must not end up in the package.
rm -rf build/macos

# Writes pubspec.yaml's version into Xcode's settings. No RUN_ON_TESTNET: the
# DMG starts on mainnet.
flutter build macos --release --config-only

# With Sparkle; again after the step above, which may install the pods
# without it.
(cd macos && QUANTUS_SPARKLE=1 pod install)

# Sparkle's settings: check once a day, and ask before installing. The
# installer runs as a service of Sparkle's own, as a sandboxed app needs.
for SETTING in "SUFeedURL string $SPARKLE_FEED" "SUPublicEDKey string $SPARKLE_PUBLIC_KEY" \
  'SUEnableAutomaticChecks bool true' 'SUScheduledCheckInterval integer 86400' \
  'SUAutomaticallyUpdate bool false' 'SUEnableInstallerLauncherService bool true'; do
  /usr/libexec/PlistBuddy -c "Add :$SETTING" "$INFO_PLIST"
done

# The profile gives production push; the entitlements must say the same.
cp macos/Runner/Release.entitlements "$WORK/DeveloperID.entitlements"
/usr/libexec/PlistBuddy -c 'Set :com.apple.developer.aps-environment production' "$WORK/DeveloperID.entitlements"
# Sparkle's installer service, which the sandbox would otherwise keep the app
# from reaching.
EXCEPTIONS=com.apple.security.temporary-exception.mach-lookup.global-name
/usr/libexec/PlistBuddy -c "Add :$EXCEPTIONS array" \
  -c "Add :$EXCEPTIONS: string $BUNDLE_ID-spks" -c "Add :$EXCEPTIONS: string $BUNDLE_ID-spki" \
  "$WORK/DeveloperID.entitlements"

# Runner only: a setting given to xcodebuild would reach the pods too, which
# take no provisioning profile.
perl -i -pe "
  if (m{$RUNNER_RELEASE} .. m{name = Release;}) {
    s/CODE_SIGN_STYLE = Automatic;/CODE_SIGN_STYLE = Manual;/;
    s/CODE_SIGN_IDENTITY = \"Apple Development\";/CODE_SIGN_IDENTITY = \"Developer ID Application\";/;
    s/PROVISIONING_PROFILE_SPECIFIER = \"\";/PROVISIONING_PROFILE_SPECIFIER = $PROFILE_UUID;/;
    s|CODE_SIGN_ENTITLEMENTS = Runner/Release.entitlements;|CODE_SIGN_ENTITLEMENTS = \"$WORK/DeveloperID.entitlements\";|;
  }
" "$PROJECT"
RUNNER_SETTINGS=$(perl -ne "print if m{$RUNNER_RELEASE} .. m{name = Release;}" "$PROJECT")
for SETTING in 'CODE_SIGN_STYLE = Manual;' 'CODE_SIGN_IDENTITY = "Developer ID Application";' \
  "PROVISIONING_PROFILE_SPECIFIER = $PROFILE_UUID;" "CODE_SIGN_ENTITLEMENTS = \"$WORK/DeveloperID.entitlements\";"; do
  [ "$(printf '%s\n' "$RUNNER_SETTINGS" | grep -cF "$SETTING")" -eq 1 ] \
    || fail "Could not set '$SETTING' in Runner's Release settings; has $PROJECT changed?"
done

# Notarization needs the hardened runtime.
xcodebuild -workspace macos/Runner.xcworkspace -scheme Runner -configuration Release \
  -archivePath "$ARCHIVE" ENABLE_HARDENED_RUNTIME=YES archive

cat > "$WORK/ExportOptions.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>developer-id</string>
	<key>signingStyle</key>
	<string>manual</string>
	<key>signingCertificate</key>
	<string>Developer ID Application</string>
	<key>teamID</key>
	<string>$TEAM</string>
	<key>provisioningProfiles</key>
	<dict>
		<key>$BUNDLE_ID</key>
		<string>$PROFILE_UUID</string>
	</dict>
</dict>
</plist>
EOF
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT" -exportOptionsPlist "$WORK/ExportOptions.plist"

APP="$EXPORT/$APP_NAME.app"
[ -d "$APP" ] || fail "The export made no $APP."
[ -f "$APP/Contents/embedded.provisionprofile" ] || fail "$APP has no provisioning profile; macOS would not launch it with push."
[ -d "$APP/Contents/Frameworks/Sparkle.framework" ] || fail "$APP has no Sparkle; it could not update itself."
codesign --verify --deep --strict --verbose=2 "$APP"

# macOS refuses a wrongly signed app only when it starts: start it once.
"$APP/Contents/MacOS/$APP_NAME" > "$WORK/launch.log" 2>&1 &
PID=$!
sleep 5
if ! kill -0 "$PID" 2> /dev/null; then
  cat "$WORK/launch.log" >&2
  fail "$APP quit at launch; macOS may have refused its signature (see Console, process amfid or taskgated)."
fi
kill "$PID"
wait "$PID" 2> /dev/null || true

mkdir -p "$WORK/dmg" "$DMG_DIR"
ditto "$APP" "$WORK/dmg/$APP_NAME.app"
ln -s /Applications "$WORK/dmg/Applications"
hdiutil create -volname "$APP_NAME" -srcfolder "$WORK/dmg" -format UDZO -ov "$DMG"
codesign --force --sign "$IDENTITY" --timestamp "$DMG"

xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json > "$WORK/notary.json"
NOTARY_STATUS=$(plutil -extract status raw "$WORK/notary.json" 2> /dev/null || true)
if [ "$NOTARY_STATUS" != "Accepted" ]; then
  cat "$WORK/notary.json" >&2
  NOTARY_ID=$(plutil -extract id raw "$WORK/notary.json" 2> /dev/null || true)
  [ -z "$NOTARY_ID" ] || xcrun notarytool log "$NOTARY_ID" --keychain-profile "$NOTARY_PROFILE" >&2 || true
  fail "Notarization was not accepted (status: ${NOTARY_STATUS:-none})."
fi
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
spctl --assess --type open --context context:primary-signature --verbose "$DMG"

echo "Built $DMG: Quantus Wallet $VERSION, mainnet, commit $(git rev-parse --short HEAD), notarized."
