#!/bin/sh
# Refuses unless the sources of a phone app are exactly the commit that
# <app-dir>/build_commits.txt has for its version. The upload scripts run it
# before and after building.
# Usage: check_build.sh <app-dir>
set -eu

fail() { echo "Error: $*" >&2; exit 1; }

[ $# -eq 1 ] || { echo "usage: $0 <app-dir>" >&2; exit 2; }
cd "$1"
RECORD=build_commits.txt
VERSION=$(sed -n 's/^version: *//p' pubspec.yaml)
COMMIT=$(awk -v version="$VERSION" '$1 == version { print $2 }' "$RECORD")
[ -n "$COMMIT" ] || fail "$RECORD has no commit for $VERSION. Set a new build number with scripts/bump_release.sh."

differing() {
  git diff --name-only "$COMMIT" -- "$@" && git ls-files --others --exclude-standard --full-name -- "$@"
}
# The other apps are no part of this one's build. Everything else counts.
CHANGED=$(differing ':(top)' ':(top,exclude,glob)*-app/**' && differing . ":(exclude)$RECORD")
[ -z "$CHANGED" ] || fail "These files are not as in $COMMIT, the commit of $VERSION. Commit or undo your changes, then set a new build number with scripts/bump_release.sh.
$CHANGED"
[ -n "$(git branch -r --contains "$COMMIT")" ] || fail "$COMMIT, the commit of $VERSION, is not pushed. Push it first."
echo "$VERSION is commit $COMMIT"
