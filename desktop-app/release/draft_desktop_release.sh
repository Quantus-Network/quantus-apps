#!/bin/bash

## Draft the GitHub Release of a desktop version from the folder holding its
## files: the four builds, and the SHA256SUMS and SHA256SUMS.asc that
## sign_desktop_release.sh made of them.
##
##   GH_TOKEN=<token> GH_REPO=<owner>/<repository> \
##   ./draft_desktop_release.sh desktop-v<X.Y.Z+N> <folder>
##
## .github/workflows/publish_desktop_release.yml runs it once every build is
## in the folder and signed. The folder must hold exactly the builds named for
## the tag's version, with a SHA256SUMS that lists those four as they are:
##
##   Quantus-Wallet-<X.Y.Z>.dmg              macOS
##   Quantus-Wallet-<X.Y.Z>-Setup.exe        Windows
##   quantus-wallet_<X.Y.Z+N>_amd64.deb      Ubuntu, Debian
##   quantus-wallet-<X.Y.Z>-<N>.x86_64.rpm   Fedora
##
## The release is a draft, and never GitHub's "Latest": the phone wallet's
## releases keep that. Someone writes what's new above the marker line of its
## notes, tries the builds, and publishes it by hand; make_appcast.sh then
## shows Mac users only what is above that line. This repository's releases
## are immutable, so a published one can never be changed.
##
## Run again for a tag whose draft exists, as after a failed run, it replaces
## the draft's files and keeps its notes. It refuses a published release. Last,
## it checks that GitHub holds exactly the folder's files, byte for byte.

set -euo pipefail

# The line make_appcast.sh cuts the notes at; the same there.
MARKER="<!-- Write what's new above this line. The Mac app shows only that part when it offers this update. -->"

fail() { echo "Error: $*" >&2; exit 1; }

[ $# -eq 2 ] || fail "Usage: draft_desktop_release.sh desktop-v<X.Y.Z+N> <folder with the release's files>"
TAG=$1
DIR=$2
[[ "$TAG" =~ ^desktop-v([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)$ ]] || fail "The tag '$TAG' is not desktop-vX.Y.Z+N."
VERSION=${BASH_REMATCH[1]}
BUILD=${BASH_REMATCH[2]}
[ -d "$DIR" ] || fail "No such folder: $DIR"
for tool in gh sha256sum; do
  command -v "$tool" > /dev/null || fail "$tool is not installed."
done

DMG="Quantus-Wallet-$VERSION.dmg"
EXE="Quantus-Wallet-$VERSION-Setup.exe"
DEB="quantus-wallet_$VERSION+${BUILD}_amd64.deb"
RPM="quantus-wallet-$VERSION-$BUILD.x86_64.rpm"
BUILDS=("$DMG" "$EXE" "$DEB" "$RPM")
FILES=("${BUILDS[@]}" SHA256SUMS SHA256SUMS.asc)

PATHS=()
for name in "${FILES[@]}"; do
  [ -f "$DIR/$name" ] || fail "$DIR has no $name, a file of $TAG."
  PATHS+=("$DIR/$name")
done
shopt -s nullglob dotglob
for path in "$DIR"/*; do
  name=$(basename "$path")
  known=false
  for file in "${FILES[@]}"; do
    [ "$name" != "$file" ] || known=true
  done
  [ "$known" = true ] || fail "$DIR holds $name, which is not a file of $TAG."
done
shopt -u nullglob dotglob

LISTED=$(sed -E 's/^[0-9a-f]{64} [ *]//' "$DIR/SHA256SUMS" | LC_ALL=C sort)
[ "$LISTED" = "$(printf '%s\n' "${BUILDS[@]}" | LC_ALL=C sort)" ] \
  || fail "$DIR/SHA256SUMS must list the four builds of $TAG, each once, and nothing else."
(cd "$DIR" && sha256sum -c SHA256SUMS > /dev/null 2>&1) \
  || fail "A build in $DIR does not match SHA256SUMS."

WORK=$(mktemp -d "${TMPDIR:-/tmp}/draft-desktop-release.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

if IS_DRAFT=$(gh release view "$TAG" --json isDraft --jq .isDraft 2> "$WORK/view.err"); then
  case "$IS_DRAFT" in
    true) EXISTS=true ;;
    false) fail "The release $TAG is published; a published release is never changed." ;;
    *) fail "Could not tell whether the release $TAG is a draft: gh said '$IS_DRAFT'." ;;
  esac
elif grep -q 'release not found' "$WORK/view.err"; then
  EXISTS=false
else
  fail "Could not look up the release $TAG: $(cat "$WORK/view.err")"
fi

if [ "$EXISTS" = true ]; then
  gh release upload "$TAG" --clobber "${PATHS[@]}"
else
  cat > "$WORK/notes.md" << EOF
$MARKER

## Install

- **macOS 12 or later:** \`$DMG\`. Open it and drag Quantus Wallet to Applications. The app then offers each new version itself.
- **Windows 10 (version 1809) or later, 64-bit:** \`$EXE\`. The installer is not code-signed, so Windows says "Windows protected your PC": choose More info, then Run anyway.
- **Ubuntu 22.04 or later, Debian 12 or later, 64-bit:** \`$DEB\`. Install it with \`sudo apt install ./$DEB\`.
- **Fedora, 64-bit:** \`$RPM\`. Install it with \`sudo dnf install ./$RPM\`.

Quantus Wallet $VERSION (build $BUILD) runs on mainnet.

## Check your download

\`SHA256SUMS\` lists the SHA-256 of each build, and \`SHA256SUMS.asc\` is its signature by the Quantus release key. [Checking a download](https://github.com/Quantus-Network/quantus-apps/blob/main/desktop-app/release/README.md#checking-a-download) says how to check both.
EOF
  gh release create "$TAG" --verify-tag --draft --latest=false \
    --title "Quantus Desktop Wallet $VERSION+$BUILD" --notes-file "$WORK/notes.md" "${PATHS[@]}"
fi

# What GitHub holds, against the folder: "sha256:<digest>  <name>" for each.
gh release view "$TAG" --json assets --jq '.assets[] | "\(.digest)  \(.name)"' | LC_ALL=C sort > "$WORK/held"
for name in "${FILES[@]}"; do
  printf 'sha256:%s  %s\n' "$(sha256sum < "$DIR/$name" | cut -d' ' -f1)" "$name"
done | LC_ALL=C sort > "$WORK/local"
if ! cmp -s "$WORK/local" "$WORK/held"; then
  {
    echo "Error: the draft of $TAG on GitHub does not hold exactly the files of $DIR."
    echo "In the folder, not on GitHub as they are:"
    LC_ALL=C comm -23 "$WORK/local" "$WORK/held" | sed 's/^/  /'
    echo "On GitHub, not in the folder as they are:"
    LC_ALL=C comm -13 "$WORK/local" "$WORK/held" | sed 's/^/  /'
    echo "Delete from the draft any file that is not of this release, then run this again."
  } >&2
  exit 1
fi
echo "The draft of $TAG holds its ${#FILES[@]} files. Write what's new in its notes, try the builds, then publish it."
