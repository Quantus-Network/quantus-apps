#!/bin/sh
# Writes <app-dir>/lib/generated/version.g.dart from the version in
# <app-dir>/pubspec.yaml (`version: 1.7.8+179` is version 1.7.8, build 179).
# Usage: generate_version.sh <app-dir>
set -eu

[ $# -eq 1 ] || { echo "usage: $0 <app-dir>" >&2; exit 2; }
cd "$1"
LINE=$(grep '^version:' pubspec.yaml)
RAW=$(echo "$LINE" | sed 's/version: *//')
VER=$(echo "$RAW" | cut -d'+' -f1)
BUILD=$(echo "$RAW" | cut -d'+' -f2)
mkdir -p lib/generated
printf "const appVersion = '%s';\nconst appBuildNumber = '%s';\n" "$VER" "$BUILD" > lib/generated/version.g.dart
