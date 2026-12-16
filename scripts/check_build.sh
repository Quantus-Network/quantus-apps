#!/bin/sh
# Refuses unless the sources of a phone app match the commit tagged
# wallet-v<version> or cold-wallet-v<version> on origin/main. The upload
# scripts run it before and after building.
# Usage: check_build.sh <app-dir>
set -eu

fail() { echo "Error: $*" >&2; exit 1; }

[ $# -eq 1 ] || { echo "usage: $0 <app-dir>" >&2; exit 2; }
cd "$1"
APP=$(basename "$(pwd)")
case "$APP" in
  mobile-app) TAG_PREFIX=wallet-v ;;
  cold-wallet-app) TAG_PREFIX=cold-wallet-v ;;
  *) fail "Unknown phone app '$APP' (expected mobile-app or cold-wallet-app)" ;;
esac

VERSION=$(sed -n 's/^version: *//p' pubspec.yaml)
[ -n "$VERSION" ] || fail "Could not read version from pubspec.yaml"
TAG="${TAG_PREFIX}${VERSION}"
COMMIT=$(git rev-parse --verify --quiet "refs/tags/$TAG^{commit}") \
  || fail "No tag $TAG. Set a new build number with scripts/bump_release.sh."

differing() {
  git diff --name-only "$COMMIT" -- "$@" && git ls-files --others --exclude-standard --full-name -- "$@"
}
# The other apps are no part of this one's build. Everything else counts.
CHANGED=$(differing ':(top)' ':(top,exclude,glob)*-app/**' && differing .)
[ -z "$CHANGED" ] || fail "These files are not as in $TAG ($COMMIT). Commit or undo your changes, then set a new build number with scripts/bump_release.sh (or check out $TAG to build it).
$CHANGED"

git merge-base --is-ancestor "$COMMIT" origin/main 2>/dev/null \
  || fail "$TAG ($COMMIT) is not on origin/main. Push main (or run 'git fetch origin main') first."

REFS=$(git ls-remote --tags origin "refs/tags/$TAG*") \
  || fail "Could not check tag $TAG on origin."
REMOTE_COMMIT=$(printf '%s\n' "$REFS" | awk -v ref="refs/tags/$TAG" '
  $2 == ref "^{}" { peeled = $1 }
  $2 == ref { direct = $1 }
  END { print (peeled != "" ? peeled : direct) }')
[ "$REMOTE_COMMIT" = "$COMMIT" ] \
  || fail "Tag $TAG is not pushed to origin at $COMMIT (origin has ${REMOTE_COMMIT:-nothing}). Push with: git push --atomic origin main refs/tags/$TAG"

echo "$VERSION is $TAG ($COMMIT)"
