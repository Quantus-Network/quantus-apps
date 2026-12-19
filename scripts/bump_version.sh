#!/bin/sh
# Raises an app's build number by one, and with --version also sets its
# version, or with --major, --minor or --patch raises that part of it, in
# <app-dir>/pubspec.yaml and <app-dir>/lib/generated/version.g.dart.
# Prints the new version, e.g. 0.1.0+3.
#
#   bump_version.sh desktop-app                  # 0.1.0+2 → 0.1.0+3
#   bump_version.sh desktop-app --version 0.2.0  # 0.1.0+2 → 0.2.0+3
#   bump_version.sh desktop-app --patch          # 0.1.0+2 → 0.1.1+3
#
# The build number only goes up, also with a new version: App Store Connect
# refuses a build number it has seen.
set -eu

fail() { echo "Error: $*" >&2; exit 1; }

[ $# -ge 1 ] || fail "usage: $0 <app-dir> [--version X.Y.Z | --major | --minor | --patch]"
APP_DIR=$1
shift
NEW_VERSION=""
while [ $# -gt 0 ]; do
  [ -z "$NEW_VERSION" ] || fail "Give only one of --version, --major, --minor and --patch"
  case "$1" in
    --version)
      [ $# -ge 2 ] || fail "--version needs a version, e.g. --version 0.2.0"
      NEW_VERSION=$2
      shift 2
      ;;
    --major | --minor | --patch)
      NEW_VERSION=${1#--}
      shift
      ;;
    *) fail "Unknown option: $1" ;;
  esac
done

PUBSPEC="$APP_DIR/pubspec.yaml"
[ -f "$PUBSPEC" ] || fail "There is no $PUBSPEC"
CURRENT=$(sed -n 's/^version: *//p' "$PUBSPEC")
echo "$CURRENT" | grep -Eqx '[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+' || fail "$PUBSPEC has version '$CURRENT', not X.Y.Z+N"
VERSION=${CURRENT%+*}
BUILD=${CURRENT#*+}
case "$NEW_VERSION" in
  major) NEW_VERSION=$(echo "$VERSION" | awk -F. '{ print ($1 + 1) ".0.0" }') ;;
  minor) NEW_VERSION=$(echo "$VERSION" | awk -F. '{ print $1 "." ($2 + 1) ".0" }') ;;
  patch) NEW_VERSION=$(echo "$VERSION" | awk -F. '{ print $1 "." $2 "." ($3 + 1) }') ;;
esac

if [ -n "$NEW_VERSION" ]; then
  echo "$NEW_VERSION" | grep -Eqx '[0-9]+\.[0-9]+\.[0-9]+' \
    || fail "--version takes X.Y.Z, not '$NEW_VERSION'; the build number is raised by itself"
  # Exits 0 when $2 is lower than $1, part by part.
  if awk -v a="$VERSION" -v b="$NEW_VERSION" 'BEGIN {
    split(a, x, "."); split(b, y, ".")
    for (i = 1; i <= 3; i++) { if (y[i] + 0 < x[i] + 0) exit 0; if (y[i] + 0 > x[i] + 0) exit 1 }
    exit 1
  }'; then
    fail "--version $NEW_VERSION is lower than the current $VERSION"
  fi
  VERSION=$NEW_VERSION
fi

NEXT="$VERSION+$((BUILD + 1))"
TMP=$(mktemp "$PUBSPEC.XXXXXX")
sed "s/^version: .*/version: $NEXT/" "$PUBSPEC" > "$TMP"
# Copied back rather than moved, so pubspec.yaml keeps its permissions.
cat "$TMP" > "$PUBSPEC"
rm "$TMP"
sh "$(dirname "$0")/generate_version.sh" "$APP_DIR"
echo "$NEXT"
