#!/bin/bash

## Offer a DMG release to the installs: commit the Sparkle feed <appcast.xml>
## (make_appcast.sh writes it) to origin's branch desktop-appcast, which holds
## that file and nothing else.
##
##   ./push_appcast.sh <appcast.xml>
##
## .github/workflows/publish_desktop_appcast.yml runs it. The DMG reads the
## feed at SPARKLE_FEED (build_macos_dmg.sh), an address of ours that redirects
## to the file on this branch. A branch, not a GitHub release: this repository's
## releases are immutable, so a file on one could never be replaced.
##
## Each feed is one more commit on the branch, never a forced push. It refuses
## a feed older than the one the branch offers: publishing an old release after
## a newer one must not take installs back. The same build may be offered
## again, as when its release notes were corrected. It builds the commit
## without checking the branch out, so the checkout it runs from stays as it is.

set -euo pipefail

BRANCH=desktop-appcast

fail() { echo "Error: $*" >&2; exit 1; }

[ $# -eq 1 ] || fail "Usage: push_appcast.sh <appcast.xml>"
FEED=$1
[ -f "$FEED" ] && [ -r "$FEED" ] || fail "Cannot read the feed '$FEED'."
command -v xmllint > /dev/null || fail "xmllint is not installed."

# What the one item of a feed says under <sparkle:NAME>.
feed_value() {
  xmllint --xpath "string(//*[local-name()=\"item\"]/*[local-name()=\"$2\"])" "$1" 2> /dev/null \
    || fail "$1 is not a feed: xmllint cannot read it."
}

# The build number (CFBundleVersion) a feed offers.
build_of() {
  local build
  build=$(feed_value "$1" version)
  [[ "$build" =~ ^[0-9]+$ ]] || fail "$1 is not a feed: its item has no build number in <sparkle:version>."
  echo "$build"
}

BUILD=$(build_of "$FEED")
VERSION=$(feed_value "$FEED" shortVersionString)
[ -n "$VERSION" ] || fail "$FEED is not a feed: its item has no <sparkle:shortVersionString>."

WORK=$(mktemp -d "${TMPDIR:-/tmp}/push-appcast.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

TREE=$(printf '100644 blob %s\tappcast.xml\n' "$(git hash-object -w -- "$FEED")" | git mktree)

PARENT=()
if [ -n "$(git ls-remote --heads origin "refs/heads/$BRANCH")" ]; then
  git fetch --quiet origin "refs/heads/$BRANCH"
  OFFERED_COMMIT=$(git rev-parse --verify --quiet 'FETCH_HEAD^{commit}') \
    || fail "Could not fetch origin's branch $BRANCH."
  git show "$OFFERED_COMMIT:appcast.xml" > "$WORK/offered.xml" 2> /dev/null \
    || fail "Origin's branch $BRANCH holds no appcast.xml; it is not the feed branch."
  OFFERED=$(build_of "$WORK/offered.xml")
  [ "$OFFERED" -le "$BUILD" ] \
    || fail "The feed on origin's branch $BRANCH offers build $OFFERED, newer than $BUILD."
  if [ "$(git rev-parse "$OFFERED_COMMIT^{tree}")" = "$TREE" ]; then
    echo "Origin's branch $BRANCH already holds this feed (build $BUILD)."
    exit 0
  fi
  PARENT=(-p "$OFFERED_COMMIT")
fi

COMMIT=$(git commit-tree "$TREE" ${PARENT[@]+"${PARENT[@]}"} -m "Offer Quantus Wallet $VERSION (build $BUILD)")
git push --quiet origin "$COMMIT:refs/heads/$BRANCH"
echo "Origin's branch $BRANCH now offers Quantus Wallet $VERSION (build $BUILD)."
