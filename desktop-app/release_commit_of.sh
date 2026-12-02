#!/bin/bash

## Print the commit that the tag desktop-v<version> on origin names.
##
##   ./release_commit_of.sh desktop-v<X.Y.Z+N>
##
## The release workflow asks it when it is run by hand for a tag, as after a
## run that failed on the workflow itself; release_tag_of.sh then checks that
## commit as it does a merged pull request's.

set -euo pipefail

[ $# -eq 1 ] || { echo "usage: $0 desktop-v<X.Y.Z+N>" >&2; exit 2; }
TAG="$1"
[[ "$TAG" =~ ^desktop-v[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+$ ]] || { echo "'$TAG' is not desktop-vX.Y.Z+N." >&2; exit 1; }

# An annotated tag is listed twice: its own object, and (with ^{}) the commit
# it names; a lightweight tag once, with the commit. The pattern also matches
# longer names, such as +30 for +3.
REFS=$(git ls-remote --tags origin "refs/tags/$TAG*")
COMMIT=$(printf '%s\n' "$REFS" | awk -v ref="refs/tags/$TAG" '
  $2 == ref "^{}" { named = $1 }
  $2 == ref { own = $1 }
  END { print (named != "" ? named : own) }')

[ -n "$COMMIT" ] || { echo "No tag $TAG on origin." >&2; exit 1; }
echo "$COMMIT"
