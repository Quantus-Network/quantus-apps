#!/bin/bash

## Manage the desktop release signing key. Run it in a Terminal on the Mac
## that holds the key; gpg asks for the key's passphrase in its own prompt.
## README.md beside it says when to run which command.
##
##   ./manage_release_key.sh create --backup <folder>
##   ./manage_release_key.sh status
##   ./manage_release_key.sh extend
##   ./manage_release_key.sh rotate --backup <folder>
##   ./manage_release_key.sh revoke-subkey <subkey fingerprint>
##   ./manage_release_key.sh revoke-key <quantus-release-key-REVOKE.rev>
##   ./manage_release_key.sh ci-secret
##   ./manage_release_key.sh check-backup <backup file>...
##   ./manage_release_key.sh restore <quantus-release-key-SECRET.asc>
##   ./manage_release_key.sh remove-secrets --backup <quantus-release-key-SECRET.asc>
##
## Every command that changes the key rewrites quantus-desktop-release-key.asc
## beside this script: commit it.

set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
PUBLIC_KEY=$HERE/quantus-desktop-release-key.asc
KEY_NAME="Quantus Labs Desktop Releases <security@quantus.com>"
REPO=Quantus-Network/quantus-apps
USAGE="Usage: manage_release_key.sh create --backup <folder> | status | extend | rotate --backup <folder> | revoke-subkey <fingerprint> | revoke-key <file.rev> | ci-secret | check-backup <backup file>... | restore <SECRET.asc> | remove-secrets --backup <SECRET.asc>"

fail() { echo "Error: $*" >&2; exit 1; }

command -v gpg > /dev/null || fail "gpg is not installed (brew install gnupg)."
# Where gpg's passphrase prompt appears when it is not a window.
if [ -t 0 ]; then GPG_TTY=$(tty); export GPG_TTY; fi

TMPFILE=""
# The throwaway GnuPG homes made by new_home, one per line.
HOMES=""
cleanup() {
  [ -z "$TMPFILE" ] || rm -f "$TMPFILE"
  printf '%s' "$HOMES" | while IFS= read -r home; do
    gpgconf --homedir "$home" --kill all 2> /dev/null || true
    rm -rf "$home"
  done
}
trap cleanup EXIT

# Makes a throwaway GnuPG home, removed on exit, and puts its path in NEW_HOME.
new_home() {
  NEW_HOME=$(mktemp -d)
  chmod 700 "$NEW_HOME"
  HOMES="$HOMES$NEW_HOME
"
}

# gpg for what needs the key's passphrase: from QUANTUS_RELEASE_KEY_PASSPHRASE
# when it is set (the tests set it), otherwise from gpg's own prompt.
run_gpg() {
  if [ -n "${QUANTUS_RELEASE_KEY_PASSPHRASE+set}" ]; then
    gpg --batch --pinentry-mode loopback --passphrase "$QUANTUS_RELEASE_KEY_PASSPHRASE" "$@"
  else
    gpg "$@"
  fi
}

# The main key fingerprint of each release key that is not revoked.
live_keys() {
  { gpg --batch --with-colons --fixed-list-mode --list-keys "=$KEY_NAME" 2> /dev/null || true; } \
    | awk -F: '/^pub:/ { live = ($2 != "r"); want = 1; next } want && /^fpr:/ { if (live) print $10; want = 0 }'
}

# The one release key's main key fingerprint.
release_key() {
  local keys
  keys=$(live_keys)
  [ -n "$keys" ] || fail "No release key \"$KEY_NAME\" here. Run restore with the backup's quantus-release-key-SECRET.asc, or create for a new key."
  [ "$(printf '%s\n' "$keys" | wc -l | tr -d ' ')" = 1 ] || fail "More than one release key is not revoked: $(echo $keys)."
  printf '%s\n' "$keys"
}

# Each subkey of the key $1, one per line:
# <fingerprint> <validity: r revoked, e expired> <created> <expires or never> <capabilities>
subkeys() {
  gpg --batch --with-colons --fixed-list-mode --list-keys "$1" \
    | awk -F: '/^sub:/ { s = $2 " " $6 " " ($7 == "" ? "never" : $7) " " $12; next }
               s != "" && /^fpr:/ { print $10 " " s; s = "" }'
}

# The newest signing subkey of the key $1 that is neither revoked nor expired,
# or nothing.
signing_subkey() {
  subkeys "$1" | awk '$2 != "r" && $2 != "e" && $5 ~ /s/ && $3 >= newest { newest = $3; fpr = $1 } END { if (fpr != "") print fpr }'
}

# The fingerprints, one per line, of the main key and subkeys of key $2 whose
# secret the keyring in GnuPG home $1 holds. gpg's colon listing leaves field
# 15 empty for a secret that is there; it holds "#" for a stub without it, or a
# card's serial number.
secrets_in() {
  { gpg --homedir "$1" --batch --with-colons --fixed-list-mode --list-secret-keys "$2" 2> /dev/null || true; } \
    | awk -F: '/^(sec|ssb):/ { token = $15; want = 1; next }
        want && /^fpr:/ { if (token == "" || token == "+") print $10; want = 0 }'
}

# Whether the keyring in GnuPG home $1 holds the secret of $3, the main key or
# a subkey of key $2.
has_secret() { secrets_in "$1" "$2" | grep -x -- "$3" > /dev/null; }

# The main key fingerprint of each key that gpg lists in GnuPG home $1 with
# $2 (--list-keys or --list-secret-keys), one per line.
main_keys() {
  { gpg --homedir "$1" --batch --with-colons --fixed-list-mode "$2" 2> /dev/null || true; } \
    | awk -F: '/^(pub|sec):/ { want = 1; next } want && /^fpr:/ { print $10; want = 0 }'
}

# The GnuPG home this script works in: GNUPGHOME or ~/.gnupg.
gpg_home() { gpgconf --list-dirs homedir; }

# The committed public key, read into a throwaway home: sets REF_HOME, REF_FPR
# (its main key) and REF_NEWEST (its newest valid signing subkey, or empty).
read_committed_key() {
  new_home
  REF_HOME=$NEW_HOME
  gpg --homedir "$REF_HOME" --batch --quiet --import "$PUBLIC_KEY" 2> /dev/null || fail "gpg cannot read $PUBLIC_KEY."
  REF_FPR=$(main_keys "$REF_HOME" --list-keys)
  [ -n "$REF_FPR" ] && [ "$(printf '%s\n' "$REF_FPR" | wc -l | tr -d ' ')" = 1 ] \
    || fail "$PUBLIC_KEY does not hold exactly one key."
  REF_NEWEST=$(
    GNUPGHOME=$REF_HOME
    export GNUPGHOME
    signing_subkey "$REF_FPR"
  )
}

# What the backup file $1 is: secret (a secret key backup), revocation (a
# revocation certificate, guarded or not) or nothing.
backup_kind() {
  if grep -q -- '-----BEGIN PGP PRIVATE KEY BLOCK-----' "$1"; then
    echo secret
  elif grep -q -- '-----BEGIN PGP PUBLIC KEY BLOCK-----' "$1"; then
    echo revocation
  fi
}

# Checks the secret key backup $1 against the committed public key, in a
# throwaway home: it must be the release key, hold the main key's secret and,
# unless $2 is older-ok, the newest signing subkey's, and the passphrase must
# unlock them. Sets BACKUP_FPR, BACKUP_HOME (the throwaway home it is read
# into) and BACKUP_STALE (with older-ok, the newest signing subkey whose
# secret it lacks, or empty).
check_secret_backup() {
  local file=$1 mode=$2 keys
  read_committed_key
  new_home
  BACKUP_HOME=$NEW_HOME
  gpg --homedir "$BACKUP_HOME" --batch --quiet --import "$file" 2> /dev/null || fail "gpg cannot read $file."
  keys=$(main_keys "$BACKUP_HOME" --list-secret-keys)
  [ -n "$keys" ] || fail "$file holds no secret key."
  [ "$keys" = "$REF_FPR" ] \
    || fail "$file is a backup of key $(echo $keys), not of the release key $REF_FPR in $PUBLIC_KEY."
  has_secret "$BACKUP_HOME" "$REF_FPR" "$REF_FPR" \
    || fail "$file lacks the main key's secret (it may be the subkey export CI is given), so it cannot look after the key."
  BACKUP_STALE=""
  if [ -n "$REF_NEWEST" ] && ! has_secret "$BACKUP_HOME" "$REF_FPR" "$REF_NEWEST"; then
    [ "$mode" = older-ok ] \
      || fail "$file is older than the newest signing subkey $REF_NEWEST and lacks its secret. Use the backup written by the rotate that made it."
    BACKUP_STALE=$REF_NEWEST
  fi
  # gpg asks for the passphrase to export a secret, so the export proves it
  # unlocks each.
  run_gpg --homedir "$BACKUP_HOME" --armor --export-secret-keys "$REF_FPR!" > /dev/null 2>&1 \
    || fail "The passphrase does not unlock the main key in $file."
  if [ -n "$REF_NEWEST" ] && [ -z "$BACKUP_STALE" ]; then
    run_gpg --homedir "$BACKUP_HOME" --armor --export-secret-subkeys "$REF_NEWEST!" > /dev/null 2>&1 \
      || fail "The passphrase does not unlock signing subkey $REF_NEWEST in $file."
  fi
  BACKUP_FPR=$REF_FPR
}

# Checks that the revocation certificate $1 revokes the committed public key,
# in a throwaway home, so nothing here is revoked.
check_revocation() {
  read_committed_key
  # gpg starts the certificate's first line with ":" so that it is not
  # imported by accident.
  sed 's/^:-----BEGIN PGP PUBLIC KEY BLOCK-----$/-----BEGIN PGP PUBLIC KEY BLOCK-----/' "$1" > "$REF_HOME/revocation.asc"
  # gpg refuses to import a revocation of a key it does not hold: another
  # key's certificate fails here.
  gpg --homedir "$REF_HOME" --batch --quiet --import "$REF_HOME/revocation.asc" 2> /dev/null \
    || fail "$1 is not a revocation certificate of the release key $REF_FPR in $PUBLIC_KEY."
  [ "$(gpg --homedir "$REF_HOME" --batch --with-colons --list-keys "$REF_FPR" | awk -F: '/^pub:/ { print $2; exit }')" = r ] \
    || fail "$1 is not a revocation certificate of the release key $REF_FPR in $PUBLIC_KEY."
}

# The secret key file a backup holds: the main key and every subkey, each
# with its secret.
write_backup() {
  (
    umask 077
    run_gpg --armor --export-secret-keys "$1" > "$2/quantus-release-key-SECRET.asc"
  )
}

day_of() { date -u -r "$1" +%F 2> /dev/null || date -u -d "@$1" +%F; }

write_public() {
  gpg --batch --armor --export "$1" > "$PUBLIC_KEY.new"
  mv "$PUBLIC_KEY.new" "$PUBLIC_KEY"
  echo "Wrote $PUBLIC_KEY: commit it."
}

cmd_create() {
  [ $# -eq 2 ] && [ "$1" = --backup ] \
    || fail "Usage: manage_release_key.sh create --backup <folder for the secret key and the revocation certificate>"
  local backup=$2 existing fpr revocation
  [ -d "$backup" ] || fail "No such folder: $backup"
  if [ -e "$backup/quantus-release-key-SECRET.asc" ] || [ -e "$backup/quantus-release-key-REVOKE.rev" ]; then
    fail "$backup already holds a key's backup."
  fi
  existing=$(live_keys)
  [ -z "$existing" ] \
    || fail "The release key already exists: $(echo $existing). Use status, extend or rotate; create makes a new key after revoke-key."

  run_gpg --quick-generate-key "$KEY_NAME" ed25519 cert 5y
  fpr=$(release_key)
  run_gpg --quick-add-key "$fpr" ed25519 sign 2y

  revocation="$(gpgconf --list-dirs homedir)/openpgp-revocs.d/$fpr.rev"
  [ -f "$revocation" ] || fail "gpg made no revocation certificate at $revocation."
  write_backup "$fpr" "$backup"
  (
    umask 077
    cp "$revocation" "$backup/quantus-release-key-REVOKE.rev"
  )
  write_public "$fpr"
  echo "Release key $fpr made."
  echo "Check them with: check-backup $backup/quantus-release-key-SECRET.asc $backup/quantus-release-key-REVOKE.rev"
  echo "Then move them to offline storage, apart, and run ci-secret."
}

cmd_status() {
  [ $# -eq 0 ] || fail "$USAGE"
  local fpr main_expires newest
  fpr=$(release_key)
  main_expires=$(gpg --batch --with-colons --fixed-list-mode --list-keys "$fpr" | awk -F: '/^pub:/ { print $7; exit }')
  if [ -n "$main_expires" ]; then main_expires=$(day_of "$main_expires"); else main_expires=never; fi
  echo "Release key $fpr ($KEY_NAME), expires $main_expires"
  subkeys "$fpr" | while read -r sub validity _created expires capabilities; do
    case "$validity" in
      r) state="REVOKED" ;;
      e) state="EXPIRED" ;;
      *) state="expires $([ "$expires" = never ] && echo never || day_of "$expires")" ;;
    esac
    echo "  subkey $sub [$capabilities] $state"
  done
  newest=$(signing_subkey "$fpr")
  if [ -n "$newest" ]; then
    echo "Signing subkey for CI: $newest (ci-secret sends it)."
  else
    echo "No valid signing subkey: run rotate, then ci-secret."
  fi
  if gpg --batch --armor --export "$fpr" | cmp -s - "$PUBLIC_KEY"; then
    echo "$PUBLIC_KEY is up to date."
  else
    echo "$PUBLIC_KEY is OUT OF DATE: write it with: gpg --armor --export $fpr > $PUBLIC_KEY"
  fi
}

cmd_extend() {
  [ $# -eq 0 ] || fail "$USAGE"
  local fpr sub
  fpr=$(release_key)
  sub=$(signing_subkey "$fpr")
  [ -n "$sub" ] || fail "No valid signing subkey to extend: run rotate."
  has_secret "$(gpg_home)" "$fpr" "$sub" \
    || fail "The secret of signing subkey $sub is not here, so CI could not be given it again: restore the backup written by the rotate that made it (quantus-release-key-SECRET.asc), or run rotate --backup <folder>."
  run_gpg --quick-set-expire "$fpr" 2y "$sub"
  write_public "$fpr"
  echo "Subkey $sub now expires in 2 years. Run ci-secret: CI's copy still carries the old date."
}

cmd_rotate() {
  [ $# -eq 2 ] && [ "$1" = --backup ] \
    || fail "Usage: manage_release_key.sh rotate --backup <folder for the new secret key backup>"
  local backup=$2 fpr
  [ -d "$backup" ] || fail "No such folder: $backup"
  [ ! -e "$backup/quantus-release-key-SECRET.asc" ] || fail "$backup already holds a key's backup."
  fpr=$(release_key)
  run_gpg --quick-add-key "$fpr" ed25519 sign 2y
  # The new subkey's secret is only here until it is backed up.
  write_backup "$fpr" "$backup"
  write_public "$fpr"
  echo "New signing subkey $(signing_subkey "$fpr")."
  echo "Check it with: check-backup $backup/quantus-release-key-SECRET.asc"
  echo "Then replace the offline backup's quantus-release-key-SECRET.asc with it (the revocation certificate stays), and run ci-secret."
}

cmd_revoke_subkey() {
  [ $# -eq 1 ] || fail "Usage: manage_release_key.sh revoke-subkey <subkey fingerprint>"
  local target fpr index validity
  target=$(printf '%s' "$1" | tr -d ' ' | tr '[:lower:]' '[:upper:]')
  fpr=$(release_key)
  [ "$target" != "$fpr" ] \
    || fail "$target is the main key. To revoke the whole key, use revoke-key with the backup's revocation certificate."
  index=$(subkeys "$fpr" | awk -v target="$target" '{ n++ } $1 == target { print n; exit }')
  [ -n "$index" ] || fail "$target is not a subkey of the release key $fpr."
  validity=$(subkeys "$fpr" | awk -v target="$target" '$1 == target { print $2 }')
  [ "$validity" != r ] || fail "Subkey $target is already revoked."

  # gpg's prompts, answered in turn: revoke this subkey, because it was
  # compromised, with no description, and save.
  printf 'key %s\nrevkey\ny\n1\n\ny\nsave\n' "$index" | run_gpg --command-fd 0 --edit-key "$fpr"

  validity=$(subkeys "$fpr" | awk -v target="$target" '$1 == target { print $2 }')
  [ "$validity" = r ] || fail "gpg did not revoke subkey $target."
  write_public "$fpr"
  echo "Subkey $target revoked. Next: rotate, then ci-secret, then publish the public key wherever it is posted."
}

cmd_revoke_key() {
  [ $# -eq 1 ] || fail "Usage: manage_release_key.sh revoke-key <quantus-release-key-REVOKE.rev>"
  [ -f "$1" ] || fail "No such file: $1"
  local fpr
  fpr=$(release_key)
  # gpg starts the certificate's first line with ":" so that it is not
  # imported by accident.
  TMPFILE=$(mktemp)
  sed 's/^:-----BEGIN PGP PUBLIC KEY BLOCK-----$/-----BEGIN PGP PUBLIC KEY BLOCK-----/' "$1" > "$TMPFILE"
  gpg --batch --quiet --import "$TMPFILE" || fail "gpg could not import $1."
  [ "$(gpg --batch --with-colons --list-keys "$fpr" | awk -F: '/^pub:/ { print $2; exit }')" = r ] \
    || fail "$1 is not a revocation certificate of the release key $fpr."
  write_public "$fpr"
  echo "Release key $fpr revoked. Publish the public key wherever it is posted, then make a new key with create."
}

cmd_ci_secret() {
  [ $# -eq 0 ] || fail "$USAGE"
  command -v gh > /dev/null || fail "gh is not installed (brew install gh)."
  local fpr sub
  fpr=$(release_key)
  sub=$(signing_subkey "$fpr")
  [ -n "$sub" ] || fail "No valid signing subkey to give CI: run rotate first."
  has_secret "$(gpg_home)" "$fpr" "$sub" \
    || fail "The secret of signing subkey $sub is not here: restore the backup written by the rotate that made it (quantus-release-key-SECRET.asc). CI's secret is unchanged."

  TMPFILE=$(mktemp)
  chmod 600 "$TMPFILE"
  # The "!" exports that subkey alone, without the main key's secret.
  run_gpg --armor --export-secret-subkeys "$sub!" > "$TMPFILE"
  # What CI is given must hold that subkey's secret: read it back in a
  # throwaway keyring before either secret is changed.
  new_home
  gpg --homedir "$NEW_HOME" --batch --quiet --import "$TMPFILE" 2> /dev/null \
    || fail "gpg's export of subkey $sub cannot be read back. CI's secret is unchanged."
  has_secret "$NEW_HOME" "$fpr" "$sub" \
    || fail "gpg's export of subkey $sub holds no secret for it. CI's secret is unchanged."
  gh secret set DESKTOP_RELEASE_GPG_KEY --repo "$REPO" < "$TMPFILE"
  rm -f "$TMPFILE"
  echo "Sent signing subkey $sub as DESKTOP_RELEASE_GPG_KEY. Now paste the key's passphrase for DESKTOP_RELEASE_GPG_PASSPHRASE:"
  gh secret set DESKTOP_RELEASE_GPG_PASSPHRASE --repo "$REPO"
}

cmd_check_backup() {
  [ $# -ge 1 ] \
    || fail "Usage: manage_release_key.sh check-backup <quantus-release-key-SECRET.asc and/or quantus-release-key-REVOKE.rev>..."
  local file
  for file in "$@"; do
    [ -f "$file" ] || fail "No such file: $file"
  done
  for file in "$@"; do
    case "$(backup_kind "$file")" in
      secret)
        check_secret_backup "$file" current
        if [ -n "$REF_NEWEST" ]; then
          echo "$file: good. It holds the secrets of the release key $BACKUP_FPR and of its newest signing subkey $REF_NEWEST, and the passphrase unlocks them."
        else
          echo "$file: good. It holds the secret of the release key $BACKUP_FPR, and the passphrase unlocks it. The key has no valid signing subkey: run rotate --backup <folder>."
        fi
        ;;
      revocation)
        check_revocation "$file"
        echo "$file: good. It revokes the release key $REF_FPR."
        ;;
      *) fail "$file is neither a secret key backup nor a revocation certificate." ;;
    esac
  done
}

cmd_restore() {
  [ $# -eq 1 ] || fail "Usage: manage_release_key.sh restore <quantus-release-key-SECRET.asc>"
  [ -f "$1" ] || fail "No such file: $1"
  [ "$(backup_kind "$1")" = secret ] || fail "$1 is not a secret key backup (quantus-release-key-SECRET.asc)."
  check_secret_backup "$1" older-ok
  # The committed public key too, so the keyring knows every subkey, even
  # those newer than the backup.
  gpg --batch --quiet --import "$PUBLIC_KEY" "$1" || fail "gpg could not import $1."
  has_secret "$(gpg_home)" "$BACKUP_FPR" "$BACKUP_FPR" || fail "gpg did not import the main key's secret from $1."
  echo "Restored the release key $BACKUP_FPR from $1."
  echo "When done, remove its secrets from this Mac with: remove-secrets --backup <the newest quantus-release-key-SECRET.asc>"
  if [ -n "$BACKUP_STALE" ]; then
    echo "Warning: $1 is older than the newest signing subkey $BACKUP_STALE and lacks its secret: extend and ci-secret refuse until rotate --backup <folder> makes a new one." >&2
  fi
}

cmd_remove_secrets() {
  [ $# -eq 2 ] && [ "$1" = --backup ] \
    || fail "Usage: manage_release_key.sh remove-secrets --backup <quantus-release-key-SECRET.asc>"
  local file=$2 fpr here missing key
  [ -f "$file" ] || fail "No such file: $file"
  [ "$(backup_kind "$file")" = secret ] || fail "$file is not a secret key backup (quantus-release-key-SECRET.asc)."
  fpr=$(release_key)
  here=$(secrets_in "$(gpg_home)" "$fpr")
  [ -n "$here" ] || fail "No secret of the release key $fpr is on this Mac."
  check_secret_backup "$file" current
  [ "$BACKUP_FPR" = "$fpr" ] || fail "The release key here, $fpr, is not the one in $PUBLIC_KEY, $BACKUP_FPR."
  missing=""
  for key in $here; do
    has_secret "$BACKUP_HOME" "$fpr" "$key" || missing="$missing $key"
  done
  [ -z "$missing" ] \
    || fail "$file lacks the secret of$missing, which is on this Mac. Nothing was removed: back it up with rotate --backup <folder>, or use a newer backup."
  gpg --batch --yes --delete-secret-keys "$fpr"
  [ -z "$(secrets_in "$(gpg_home)" "$fpr")" ] || fail "gpg did not remove every secret of the release key $fpr."
  echo "Removed the release key's secrets from this Mac; its public key stays."
  echo "To work on the key again: restore <quantus-release-key-SECRET.asc>"
}

[ $# -ge 1 ] || fail "$USAGE"
COMMAND=$1
shift
case "$COMMAND" in
  create) cmd_create ${1+"$@"} ;;
  status) cmd_status ${1+"$@"} ;;
  extend) cmd_extend ${1+"$@"} ;;
  rotate) cmd_rotate ${1+"$@"} ;;
  revoke-subkey) cmd_revoke_subkey ${1+"$@"} ;;
  revoke-key) cmd_revoke_key ${1+"$@"} ;;
  ci-secret) cmd_ci_secret ${1+"$@"} ;;
  check-backup) cmd_check_backup ${1+"$@"} ;;
  restore) cmd_restore ${1+"$@"} ;;
  remove-secrets) cmd_remove_secrets ${1+"$@"} ;;
  *) fail "$USAGE" ;;
esac
