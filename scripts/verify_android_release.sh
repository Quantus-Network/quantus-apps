#!/bin/sh
# Verifies a published Android wallet release: the tag's commit, release immutability,
# checksums, build provenance for that commit, and the APK's signer, package and
# version against the sources at that commit.
# Usage: verify_android_release.sh <tag>   e.g. wallet-v1.7.4+158
# Needs gh (signed in), git, openssl, and apksigner, aapt2 and zipalign (build-tools 35+) on PATH.
set -eu

[ $# -eq 1 ] || { echo "usage: $0 <tag>" >&2; exit 2; }
TAG=$1
REPO=Quantus-Network/quantus-apps
REPO_URL="https://github.com/$REPO"

fail() { echo "error: $*" >&2; exit 1; }

case "$TAG" in
  wallet-v*) APP_DIR=mobile-app ;;
  cold-wallet-v*) APP_DIR=cold-wallet-app ;;
  *) fail "unknown tag prefix in $TAG (expected wallet-v or cold-wallet-v)" ;;
esac

ROOT=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

REFS=$(git ls-remote --tags "$REPO_URL" "refs/tags/$TAG*") || fail "could not query $REPO_URL for tag $TAG"
COMMIT=$(printf '%s\n' "$REFS" | awk -v ref="refs/tags/$TAG" '
  $2 == ref "^{}" { peeled = $1 }
  $2 == ref { direct = $1 }
  END { print (peeled != "" ? peeled : direct) }')
[ -n "$COMMIT" ] || fail "tag $TAG not found"
echo "tag $TAG is commit $COMMIT"

[ "$(gh release view "$TAG" --repo "$REPO" --json isImmutable --jq .isImmutable)" = true ] ||
  fail "release $TAG is not immutable, so its tag and assets can still change"

gh release download "$TAG" --repo "$REPO" --dir "$WORK/dist"
while read -r SUM NAME; do
  [ "$(openssl dgst -sha256 -r "$WORK/dist/$NAME" | cut -d' ' -f1)" = "$SUM" ] || fail "checksum mismatch for $NAME"
done < "$WORK/dist/SHA256SUMS"
echo "checksums match SHA256SUMS"

set -- "$WORK"/dist/*.apk
[ $# -eq 1 ] && [ -f "$1" ] || fail "expected exactly one APK in release $TAG"
APK=$1

# The attestation names the workflow's commit. build-info.txt, attested together
# with the APK, names the commit it was built from. Releases without a
# workflow_commit line were built from the workflow's own commit.
BUILD_INFO="$WORK/dist/build-info.txt"
WORKFLOW_COMMIT=$(sed -n 's/^workflow_commit=//p' "$BUILD_INFO")
verify_attestation() {
  gh attestation verify "$1" --bundle "$APK.sigstore.json" --repo "$REPO" \
    --signer-workflow "$REPO/.github/workflows/build_wallet_apk.yml" \
    --source-ref refs/heads/main --source-digest "${WORKFLOW_COMMIT:-$COMMIT}" --deny-self-hosted-runners
}
verify_attestation "$APK"
[ -z "$WORKFLOW_COMMIT" ] || verify_attestation "$BUILD_INFO"
grep -qxF "commit=$COMMIT" "$BUILD_INFO" || fail "build-info.txt does not name commit $COMMIT"
gh release verify-asset "$TAG" "$APK" --repo "$REPO"

git -C "$ROOT" cat-file -e "$COMMIT^{commit}" 2>/dev/null || git -C "$ROOT" fetch --quiet "$REPO_URL" "$COMMIT"
mkdir "$WORK/src"
git -C "$ROOT" archive "$COMMIT" "$APP_DIR/pubspec.yaml" "$APP_DIR/android" | tar -x -C "$WORK/src"
"$ROOT/scripts/verify_android_apk.sh" "$APK" "$WORK/src/$APP_DIR"

echo "OK: $(basename "$APK") was built from $COMMIT by $REPO's release workflow and signed with the pinned key"
