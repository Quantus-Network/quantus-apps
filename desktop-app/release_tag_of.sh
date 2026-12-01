#!/bin/bash

## Print the desktop-v<version> tag on origin that names <commit>.
##
##   ./release_tag_of.sh <commit>
##
## The release workflow asks it for the last commit of a merged pull request
## labelled desktop-release: upload_macos_build.sh tags each commit it uploads,
## so that tag is the TestFlight build the DMG is released for. Fails unless
## exactly one desktop-v tag on origin names the commit, as when commits were
## pushed after the last upload.

set -euo pipefail

[ $# -eq 1 ] || { echo "usage: $0 <commit>" >&2; exit 2; }
COMMIT="$1"

# An annotated tag is listed twice: its own object, and (with ^{}) the commit
# it names; a lightweight tag once, with the commit.
REFS=$(git ls-remote --tags origin 'refs/tags/desktop-v*')
TAGS=$(printf '%s\n' "$REFS" | awk -v commit="$COMMIT" '
  $1 == commit {
    name = $2
    sub(/^refs\/tags\//, "", name)
    sub(/\^\{\}$/, "", name)
    print name
  }' | sort -u)

COUNT=$(printf '%s' "$TAGS" | grep -c . || true)
if [ "$COUNT" -eq 0 ]; then
  echo "No desktop-v tag on origin names $COMMIT. Its pull request's last commit is not an uploaded build: run upload_macos_build.sh on the branch, then merge." >&2
  exit 1
fi
if [ "$COUNT" -gt 1 ]; then
  echo "More than one desktop-v tag on origin names $COMMIT: $(printf '%s' "$TAGS" | tr '\n' ' ')" >&2
  exit 1
fi
[[ "$TAGS" =~ ^desktop-v[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+$ ]] || { echo "The tag $TAGS is not desktop-vX.Y.Z+N." >&2; exit 1; }
echo "$TAGS"
