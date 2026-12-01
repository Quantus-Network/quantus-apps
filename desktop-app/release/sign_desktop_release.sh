#!/bin/bash

## Write SHA256SUMS for every file of a desktop release, sign it as
## SHA256SUMS.asc with the release key's signing subkey, and check that
## signature against the public key committed beside this script. The release
## job runs it once every build is in the folder; see README.md beside it.
##
##   DESKTOP_RELEASE_GPG_KEY=<secret signing subkey, armored> \
##   DESKTOP_RELEASE_GPG_PASSPHRASE=<its passphrase> \
##   ./sign_desktop_release.sh <folder>
##
## It works in throwaway keyrings, never the caller's, and writes nothing to
## the folder unless the signature checks out.

set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
PUBLIC_KEY=$HERE/quantus-desktop-release-key.asc

fail() { echo "Error: $*" >&2; exit 1; }

[ $# -eq 1 ] || fail "Usage: sign_desktop_release.sh <folder with the release's files>"
DIR=$1
[ -n "${DESKTOP_RELEASE_GPG_KEY:-}" ] || fail "DESKTOP_RELEASE_GPG_KEY is not set: the release key's secret signing subkey."
[ -n "${DESKTOP_RELEASE_GPG_PASSPHRASE:-}" ] || fail "DESKTOP_RELEASE_GPG_PASSPHRASE is not set: the signing subkey's passphrase."
[ -d "$DIR" ] || fail "No such folder: $DIR"
[ -f "$PUBLIC_KEY" ] || fail "No public key at $PUBLIC_KEY."
for tool in gpg gpgconf sha256sum; do
  command -v "$tool" > /dev/null || fail "$tool is not installed."
done
if [ -e "$DIR/SHA256SUMS" ] || [ -e "$DIR/SHA256SUMS.asc" ]; then
  fail "$DIR already holds SHA256SUMS or SHA256SUMS.asc."
fi

NAMES=()
shopt -s nullglob
for path in "$DIR"/*; do
  [ -f "$path" ] || fail "$path is not a file: the folder must hold only the release's files."
  NAMES+=("$(basename "$path")")
done
shopt -u nullglob
[ ${#NAMES[@]} -gt 0 ] || fail "$DIR has no files to sign."

WORK=$(mktemp -d)
SIGNER=$WORK/signer
VERIFIER=$WORK/verifier
mkdir -m 700 "$SIGNER" "$VERIFIER"
cleanup() {
  gpgconf --homedir "$SIGNER" --kill all 2> /dev/null || true
  gpgconf --homedir "$VERIFIER" --kill all 2> /dev/null || true
  rm -rf "$WORK"
}
trap cleanup EXIT

# The committed key's main key.
gpg --homedir "$VERIFIER" --batch --quiet --import "$PUBLIC_KEY" 2> /dev/null \
  || fail "Could not read the public key $PUBLIC_KEY."
EXPECTED=$(gpg --homedir "$VERIFIER" --batch --with-colons --list-keys \
  | awk -F: '/^pub:/ { main = 1; next } main && /^fpr:/ { print $10; exit }')
[ -n "$EXPECTED" ] || fail "$PUBLIC_KEY holds no key."

# The signing key must belong to that main key.
printf '%s\n' "$DESKTOP_RELEASE_GPG_KEY" | gpg --homedir "$SIGNER" --batch --quiet --import 2> /dev/null \
  || fail "Could not read the key in DESKTOP_RELEASE_GPG_KEY."
SIGNER_MAIN=$(gpg --homedir "$SIGNER" --batch --with-colons --list-secret-keys \
  | awk -F: '/^sec:/ { main = 1; next } main && /^fpr:/ { print $10; exit }')
[ "$SIGNER_MAIN" = "$EXPECTED" ] \
  || fail "The key in DESKTOP_RELEASE_GPG_KEY belongs to ${SIGNER_MAIN:-no key}, not to the release key $EXPECTED."

SORTED=()
while IFS= read -r name; do SORTED+=("$name"); done < <(printf '%s\n' "${NAMES[@]}" | LC_ALL=C sort)
(cd "$DIR" && sha256sum -- "${SORTED[@]}") > "$WORK/SHA256SUMS"

printf '%s' "$DESKTOP_RELEASE_GPG_PASSPHRASE" \
  | gpg --homedir "$SIGNER" --batch --quiet --pinentry-mode loopback --passphrase-fd 0 \
    --local-user "$EXPECTED" --armor --detach-sign --output "$WORK/SHA256SUMS.asc" "$WORK/SHA256SUMS" \
  || fail "Could not sign SHA256SUMS: a wrong passphrase, or no valid signing subkey in DESKTOP_RELEASE_GPG_KEY."

# GOODSIG only for a good signature by a key that is neither expired nor
# revoked in the committed public key; VALIDSIG ends with the main key.
STATUS=$(gpg --homedir "$VERIFIER" --batch --status-fd 1 --verify "$WORK/SHA256SUMS.asc" "$WORK/SHA256SUMS" 2> /dev/null || true)
if ! grep -q '^\[GNUPG:\] GOODSIG ' <<< "$STATUS" || ! grep -q "^\[GNUPG:\] VALIDSIG .* $EXPECTED\$" <<< "$STATUS"; then
  fail "The signature does not check out against $PUBLIC_KEY: is the signing subkey revoked or expired there?"
fi

mv "$WORK/SHA256SUMS" "$WORK/SHA256SUMS.asc" "$DIR/"
echo "Signed $DIR/SHA256SUMS (${#NAMES[@]} files) with the release key $EXPECTED."
