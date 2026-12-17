#!/bin/sh
# Starts a release of a phone app on main: raises its build number (and with
# --major, --minor, --patch or --version also its version), commits the change,
# and tags that commit wallet-v<version> or cold-wallet-v<version>.
#
#   bump_release.sh mobile-app               # 1.8.0+180 → 1.8.0+181, tag wallet-v1.8.0+181
#   bump_release.sh mobile-app --patch       # 1.8.0+180 → 1.8.1+181, tag wallet-v1.8.1+181
#   bump_release.sh cold-wallet-app --minor  # 1.3.1+25 → 1.4.0+26, tag cold-wallet-v1.4.0+26
#
# The upload scripts (check_build.sh) and the Release Wallet APK workflow only
# build the commit named by that tag.
set -eu

fail() { echo "Error: $*" >&2; exit 1; }

[ $# -ge 1 ] || fail "usage: $0 <app-dir> [--version X.Y.Z | --major | --minor | --patch]"
APP_DIR=$1
[ -d "$APP_DIR" ] || fail "No such directory: $APP_DIR"
APP=$(basename "$(cd "$APP_DIR" && pwd)")
case "$APP" in
  mobile-app) TAG_PREFIX=wallet-v ;;
  cold-wallet-app) TAG_PREFIX=cold-wallet-v ;;
  *) fail "Unknown phone app '$APP' (expected mobile-app or cold-wallet-app)" ;;
esac

BRANCH=$(git symbolic-ref --short -q HEAD || true)
[ "$BRANCH" = main ] || fail "Switch to main before bumping a release (currently on ${BRANCH:-detached HEAD})."

if [ -n "$(git status --porcelain)" ]; then
  fail "Working tree is not clean. Commit, stash or remove uncommitted/untracked changes first."
fi

VERSION=$(sh "$(dirname "$0")/bump_version.sh" "$@")
TAG="${TAG_PREFIX}${VERSION}"
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null 2>&1; then
  git checkout -q -- "$APP_DIR/pubspec.yaml" "$APP_DIR/lib/generated/version.g.dart"
  fail "Tag $TAG already exists."
fi

git commit -q -m "$APP: version $VERSION" -- "$APP_DIR/pubspec.yaml" "$APP_DIR/lib/generated/version.g.dart"
git tag "$TAG"
COMMIT=$(git rev-parse HEAD)
echo "$VERSION is commit $COMMIT, tagged $TAG."
echo "Push with: git push --atomic origin main refs/tags/$TAG"
