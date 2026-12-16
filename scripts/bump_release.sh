#!/bin/sh
# Starts a release of a phone app: raises its build number, and with --major,
# --minor or --patch also its version, then records the commit that did so in
# <app-dir>/build_commits.txt, as a line "<version> <commit>".
#
#   bump_release.sh mobile-app               # 1.8.0+180 → 1.8.0+181
#   bump_release.sh mobile-app --patch       # 1.8.0+180 → 1.8.1+181
#   bump_release.sh cold-wallet-app --minor  # 1.3.1+25 → 1.4.0+26
#
# The upload scripts (check_build.sh) and the Release Wallet APK workflow only
# take that commit for the version. It makes two commits, the version and then
# its record: a commit cannot hold its own hash.
set -eu

fail() { echo "Error: $*" >&2; exit 1; }

[ $# -ge 1 ] || fail "usage: $0 <app-dir> [--major | --minor | --patch]"
RECORD="$1/build_commits.txt"
[ -f "$RECORD" ] || fail "There is no $RECORD"
APP=$(basename "$(cd "$1" && pwd)")
git diff --quiet HEAD || fail "There are uncommitted changes, which the recorded commit would not have. Commit or stash them first."

VERSION=$(sh "$(dirname "$0")/bump_version.sh" "$@")
git commit -q -m "$APP: version $VERSION" -- "$1/pubspec.yaml" "$1/lib/generated/version.g.dart"
COMMIT=$(git rev-parse HEAD)
echo "$VERSION $COMMIT" >> "$RECORD"
git commit -q -m "$APP: record the commit of $VERSION" -- "$RECORD"
echo "$VERSION is commit $COMMIT. Push, then build."
