#!/usr/bin/env bash

## Build the Windows installer of the desktop app, for mainnet, at the version
## in pubspec.yaml: build/windows/installer/Quantus-Wallet-<X.Y.Z>-Setup.exe.
## It asks whether to install for all users (recommended, with an
## administrator prompt) or only for the current user.
##
## Runs on Windows, in Git Bash, with Flutter and Inno Setup 6 installed;
## CI's desktop_windows_installer_build.yml calls it. The installer is not
## signed yet.
##
## Usage: ./build_windows_installer.sh
##   ISCC, if set, is the path of Inno Setup's compiler (ISCC.exe).

set -euo pipefail

fail() {
  echo "Error: $*" >&2
  exit 1
}

[ "$#" -eq 0 ] || fail "This script takes no arguments."

case "$(uname -s)" in
  MINGW* | MSYS* | CYGWIN*) ;;
  *) fail "Run this on Windows, in Git Bash." ;;
esac

cd "$(dirname "$0")"

VERSION=$(sed -n -E 's/^version: ([0-9]+\.[0-9]+\.[0-9]+)\+[0-9]+\r?$/\1/p' pubspec.yaml)
[ -n "$VERSION" ] || fail "pubspec.yaml has no version of the form X.Y.Z+N."

ISCC="${ISCC:-/c/Program Files (x86)/Inno Setup 6/ISCC.exe}"
[ -f "$ISCC" ] || fail "Inno Setup 6's compiler is not at $ISCC; install Inno Setup 6 or set ISCC."

# A Windows executable's machine type, from its PE header: 8664 for x64.
pe_machine() {
  local header
  header=$(od -An -t u4 -j 60 -N 4 "$1" | tr -d ' ')
  od -An -t x2 -j $((header + 4)) -N 2 "$1" | tr -d ' '
}

# The Visual C++ runtime the app needs, shipped next to the .exe. Copied out
# of System32 by this 64-bit shell: Inno Setup's compiler is a 32-bit program,
# to which Windows shows the 32-bit SysWOW64 under the name System32.
SYSTEM_DIR=/c/Windows/System32
RUNTIME_DIR=build/windows/vc_runtime
rm -rf "$RUNTIME_DIR"
mkdir -p "$RUNTIME_DIR"
for dll in msvcp140.dll vcruntime140.dll vcruntime140_1.dll; do
  [ -f "$SYSTEM_DIR/$dll" ] || fail "$SYSTEM_DIR/$dll is missing; install the Visual C++ runtime."
  machine=$(pe_machine "$SYSTEM_DIR/$dll")
  [ "$machine" = 8664 ] || fail "$SYSTEM_DIR/$dll is not an x64 DLL (machine type $machine)."
  cp "$SYSTEM_DIR/$dll" "$RUNTIME_DIR/"
done

BUILD_DIR=build/windows/x64/runner/Release
OUT_DIR=build/windows/installer
SETUP="$OUT_DIR/Quantus-Wallet-$VERSION-Setup.exe"

echo "Building the Windows installer of $VERSION on mainnet from $(git rev-parse --short HEAD)"

# No RUN_ON_TESTNET: the app starts on mainnet.
flutter build windows --release
[ -f "$BUILD_DIR/quantus_desktop_wallet.exe" ] || fail "flutter build made no $BUILD_DIR/quantus_desktop_wallet.exe."

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

# Git Bash would rewrite ISCC's /D and /Q switches as paths.
MSYS2_ARG_CONV_EXCL='*' "$ISCC" /Qp \
  "/DAppVersion=$VERSION" \
  "/DBuildDir=$(cygpath -w "$PWD/$BUILD_DIR")" \
  "/DRuntimeDir=$(cygpath -w "$PWD/$RUNTIME_DIR")" \
  "/DOutputDir=$(cygpath -w "$PWD/$OUT_DIR")" \
  "$(cygpath -w "$PWD/windows/installer/quantus_wallet.iss")"

[ -f "$SETUP" ] || fail "Inno Setup made no $SETUP."
echo "Built $SETUP: Quantus Wallet $VERSION, mainnet, commit $(git rev-parse --short HEAD), not signed."
