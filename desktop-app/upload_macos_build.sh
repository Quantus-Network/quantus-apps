#!/bin/bash

## Raise the version, archive the macOS app for the Mac App Store (TestFlight),
## tag and push the commit it was built from, open a pull request for it, and
## open the package in Transporter to upload it.
##
##   ./upload_macos_build.sh
##   ./upload_macos_build.sh --version 0.2.0
##   ./upload_macos_build.sh --testnet
##   ./upload_macos_build.sh --no-release
##   ./upload_macos_build.sh --no-pr
##
## Every run raises pubspec.yaml's build number by one (`version: 0.1.0+2` is
## version 0.1.0, build 2), as App Store Connect refuses a build number it has
## seen; --version also sets the version. Once the package is built, the new
## version is committed, tagged desktop-v<version> and pushed:
##
## - on main, to a new branch release/desktop-v<version>, as main takes only
##   pull requests; local main must be origin's main;
## - on any other branch, to that branch.
##
## A pull request to main is then opened for the branch, unless it has one or
## --no-pr is given. Merge it before the next build from main, or that build
## comes to the same version and stops at its tag.
##
## The build is for mainnet unless --testnet is given. A mainnet build's pull
## request is labelled desktop-release, unless --no-release is given: merging
## it then builds the desktop apps of the tagged commit in CI (the notarized
## DMG, the Windows installer, the .deb and .rpm) and drafts their GitHub
## Release (.github/workflows/publish_desktop_release.yml). A testnet build is
## never labelled, as a release is always on mainnet. On a branch that
## already has an open pull request, even with --no-pr, the label is put on or
## taken off to match the run.
##
## Signing is Xcode's, as for the phone: sign into Xcode (Settings › Accounts)
## with an Apple account on team 8BRRAHLVW5 that may distribute, and Xcode
## picks or makes the certificates and the provisioning profile.

set -euo pipefail

cd "$(dirname "$0")"

ARCHIVE="build/macos/Quantus Wallet.xcarchive"
EXPORT="build/macos/app-store"
VERSION_FILES=(pubspec.yaml lib/generated/version.g.dart)

fail() { echo "Error: $*" >&2; exit 1; }

NETWORK=""
VERSION_ARGS=()
OPEN_PR=true
RELEASE=true
while [ $# -gt 0 ]; do
  case "$1" in
    --testnet | --mainnet)
      [ -z "$NETWORK" ] || fail "Give --testnet or --mainnet once."
      NETWORK="${1#--}"
      shift
      ;;
    --version)
      [ $# -ge 2 ] || fail "--version needs a version, e.g. --version 0.2.0"
      VERSION_ARGS=(--version "$2")
      shift 2
      ;;
    --no-pr)
      OPEN_PR=false
      shift
      ;;
    --no-release)
      RELEASE=false
      shift
      ;;
    *) fail "Unknown option: $1" ;;
  esac
done
# A build without RUN_ON_TESTNET is on mainnet.
NETWORK="${NETWORK:-mainnet}"
NOT_RELEASED=""
if [ "$NETWORK" = "testnet" ]; then
  NOT_RELEASED="a testnet build; a release is always on mainnet"
elif [ "$OPEN_PR" = false ]; then
  NOT_RELEASED="--no-pr"
elif [ "$RELEASE" = false ]; then
  NOT_RELEASED="--no-release"
fi
[ -z "$NOT_RELEASED" ] || RELEASE=false

# What is uploaded must be a commit that can be found again.
git diff --quiet HEAD || fail "There are uncommitted changes. Commit or stash them first."
BRANCH=$(git symbolic-ref --short -q HEAD) || fail "HEAD is not on a branch. Switch to main or to a branch first."

if [ "$BRANCH" = "main" ]; then
  git fetch origin main
  [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] \
    || fail "Local main is not origin's main. Run 'git pull --ff-only' (or move your commits to a branch) first."
fi

[ "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.app-sandbox' macos/Runner/Release.entitlements)" = "true" ] \
  || fail "macos/Runner/Release.entitlements is not sandboxed; the Mac App Store takes only sandboxed apps."

# Until the build is committed, a stop at any step puts the repository back as
# it was: the version files as in $START, in the index and checked out, and on
# $BRANCH without the release branch this run made.
START=$(git rev-parse HEAD)
CREATED_BRANCH=false
roll_back() {
  git checkout -q "$START" -- "${VERSION_FILES[@]}"
  if [ "$CREATED_BRANCH" = true ]; then
    git switch -q "$BRANCH"
    git branch -q -D "$RELEASE_BRANCH"
  fi
}
trap roll_back EXIT
trap 'exit 130' INT TERM
VERSION=$(sh ../scripts/bump_version.sh . "${VERSION_ARGS[@]+"${VERSION_ARGS[@]}"}")
TAG="desktop-v$VERSION"

# Whether origin has a ref: exit 2 from ls-remote is "no such ref", anything
# else but 0 is not being able to ask.
on_origin() {
  local status=0
  git ls-remote --exit-code origin "$1" > /dev/null || status=$?
  case "$status" in
    0) return 0 ;;
    2) return 1 ;;
    *) fail "Could not ask origin for $1 (git ls-remote exited $status)." ;;
  esac
}

git rev-parse -q --verify "refs/tags/$TAG" > /dev/null && fail "Tag $TAG already exists here."
on_origin "refs/tags/$TAG" && fail "Tag $TAG already exists on origin. Is the pull request of the last build merged?"
if [ "$BRANCH" = "main" ]; then
  RELEASE_BRANCH="release/$TAG"
  git rev-parse -q --verify "refs/heads/$RELEASE_BRANCH" > /dev/null && fail "Branch $RELEASE_BRANCH already exists here."
  on_origin "refs/heads/$RELEASE_BRANCH" && fail "Branch $RELEASE_BRANCH already exists on origin."
else
  RELEASE_BRANCH="$BRANCH"
fi

echo "Archiving $VERSION on $NETWORK from $(git rev-parse --short HEAD), to commit on $RELEASE_BRANCH"
if [ "$RELEASE" = true ]; then
  echo "Its pull request will be labelled desktop-release: merging it drafts the release of the desktop apps (DMG, Windows, Linux)."
else
  echo "This build is not labelled desktop-release ($NOT_RELEASED), so it releases no desktop apps."
fi

flutter pub get --enforce-lockfile
# Leftovers of earlier builds must not end up in the package.
rm -rf build/macos

# Writes pubspec.yaml's version and the network into Xcode's settings; the
# archive below then builds the Flutter part with them.
DEFINES=()
[ "$NETWORK" = "testnet" ] && DEFINES+=(--dart-define=RUN_ON_TESTNET=true)
flutter build macos --release --config-only "${DEFINES[@]+"${DEFINES[@]}"}"

# Without Sparkle, which only the DMG build has (build_macos_dmg.sh): the Mac
# App Store takes no app that updates itself. Again after the step above, as
# the pods may still hold it from a DMG built on this Mac.
(cd macos && env -u QUANTUS_SPARKLE pod install)

xcodebuild -workspace macos/Runner.xcworkspace -scheme Runner -configuration Release \
  -archivePath "$ARCHIVE" -allowProvisioningUpdates archive
[ ! -e "$ARCHIVE/Products/Applications/Quantus Wallet.app/Contents/Frameworks/Sparkle.framework" ] \
  || fail "The archive has Sparkle in it; the Mac App Store takes no app that updates itself. Run 'cd macos && pod install' without QUANTUS_SPARKLE, then try again."
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT" \
  -exportOptionsPlist macos/ExportOptions.plist -allowProvisioningUpdates

PKGS=("$EXPORT"/*.pkg)
[ ${#PKGS[@]} -eq 1 ] && [ -f "${PKGS[0]}" ] || fail "Expected one package in $EXPORT; found: $(ls "$EXPORT")"
PKG="${PKGS[0]}"

if [ "$RELEASE_BRANCH" != "$BRANCH" ]; then
  git switch -c "$RELEASE_BRANCH"
  CREATED_BRANCH=true
fi
git add -- "${VERSION_FILES[@]}"
git commit -m "Desktop: version $VERSION"
trap - EXIT
git tag -a "$TAG" -m "Quantus Desktop $VERSION ($NETWORK)"
COMMIT=$(git rev-parse --short HEAD)
echo "Built $PKG: Quantus Wallet $VERSION, $NETWORK, commit $COMMIT, tagged $TAG."

git push --atomic -u origin "$RELEASE_BRANCH" "refs/tags/$TAG" \
  || fail "The push failed. Run 'git push --atomic -u origin $RELEASE_BRANCH refs/tags/$TAG', then upload $PKG in Transporter."

# A branch that was there before this run may have an open pull request, even
# with --no-pr; its desktop-release label must say what this run says.
if [ "$OPEN_PR" = true ] || [ "$RELEASE_BRANCH" = "$BRANCH" ]; then
  # The open pull request's url, title and whether it is labelled
  # desktop-release, a tab apart; nothing without one.
  PR_ROW=$(gh pr list --head "$RELEASE_BRANCH" --state open --json url,title,labels \
    --jq '.[0] // empty | [.url, .title, (any(.labels[]; .name == "desktop-release") | tostring)] | @tsv') \
    || fail "Could not look up the pull request of $RELEASE_BRANCH. See to it yourself (label desktop-release only to release the desktop apps), then upload $PKG in Transporter."
  PR=""
  PR_TITLE=""
  PR_LABELLED=false
  [ -z "$PR_ROW" ] || IFS=$'\t' read -r PR PR_TITLE PR_LABELLED <<< "$PR_ROW"
  if [ -n "$PR" ]; then
    echo "The push updated the open pull request $PR"
    if [ "$RELEASE" = true ] && [ "$PR_LABELLED" != true ]; then
      gh pr edit "$PR" --add-label desktop-release \
        || fail "Could not label $PR desktop-release. Label it yourself, then upload $PKG in Transporter."
    elif [ "$RELEASE" = false ] && [ "$PR_LABELLED" = true ]; then
      gh pr edit "$PR" --remove-label desktop-release \
        || fail "Could not take the desktop-release label off $PR; merging it would release the desktop apps. Take it off yourself, then upload $PKG in Transporter."
    fi
    # A title this script gave names the version it uploaded; keep it current.
    if [[ "$PR_TITLE" =~ ^Desktop:\ version\ [0-9]+\.[0-9]+\.[0-9]+\+[0-9]+$ ]] && [ "$PR_TITLE" != "Desktop: version $VERSION" ]; then
      gh pr edit "$PR" --title "Desktop: version $VERSION" \
        || fail "Could not rename $PR to 'Desktop: version $VERSION'. Rename it yourself, then upload $PKG in Transporter."
    fi
  elif [ "$OPEN_PR" = true ]; then
    LABEL_ARGS=()
    [ "$RELEASE" = true ] && LABEL_ARGS=(--label desktop-release)
    gh pr create --base main --head "$RELEASE_BRANCH" --reviewer n13 "${LABEL_ARGS[@]+"${LABEL_ARGS[@]}"}" \
      --title "Desktop: version $VERSION" \
      --body "Raises the desktop app to $VERSION, the version of the $NETWORK build for TestFlight tagged \`$TAG\`." \
      || fail "Could not open a pull request for $RELEASE_BRANCH. Open one yourself, then upload $PKG in Transporter."
  fi
fi

echo "Opening Transporter"
open -a "Transporter" "$PKG"
