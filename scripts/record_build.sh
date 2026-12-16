#!/bin/sh
# Runs a store build of <app-dir> and records the commit it was made from in
# <app-dir>/build_commits.txt, as a line "<version> <commit>". The Release
# Wallet APK workflow builds the GitHub APK from that commit.
#
#   record_build.sh mobile-app flutter build ipa --release
#
# Refuses a build that is not exactly a pushed commit, and a version that is
# already recorded with another commit.
set -eu

fail() { echo "Error: $*" >&2; exit 1; }

[ $# -ge 2 ] || fail "usage: $0 <app-dir> <build command>"
SCRIPTS=$(cd "$(dirname "$0")" && pwd)
cd "$1"
shift
RECORD=build_commits.txt
COMMIT=$(git rev-parse HEAD)
VERSION=$(sed -n 's/^version: *//p' pubspec.yaml)

# The records are no part of a build, so they may wait for the next commit.
check_tree() {
  [ "$(git rev-parse HEAD)" = "$COMMIT" ] || fail "HEAD moved from $COMMIT during the build. Build again."
  CHANGED=$(git diff --name-only HEAD -- ':(top)' ":(top,exclude,glob)*/$RECORD")
  [ -z "$CHANGED" ] || fail "$1
$CHANGED"
}

sh "$SCRIPTS/generate_version.sh" .
check_tree "These files differ from the last commit. Commit and push them, then build:"
[ -n "$(git branch -r --contains "$COMMIT")" ] || fail "$COMMIT is not pushed. Push it, then build."
RECORDED=$(awk -v version="$VERSION" '$1 == version { print $2 }' "$RECORD")
[ "${RECORDED:-$COMMIT}" = "$COMMIT" ] \
  || fail "$VERSION is already recorded as built from $RECORDED. Raise the version, or remove its line from $RECORD if that build was never uploaded."

"$@"

check_tree "The build changed these files, so it does not match $COMMIT. Commit and push them, then build again:"
[ -n "$RECORDED" ] || echo "$VERSION $COMMIT" >> "$RECORD"
echo "$VERSION was built from $COMMIT. Commit and push $RECORD."
