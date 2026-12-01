#!/bin/bash

## Build the Linux packages of the desktop app, a .deb and an .rpm for x86-64,
## on mainnet, at the commit checked out. CI runs it on Ubuntu 22.04, the
## oldest system the packages support, so that they run on newer ones too (see
## .github/workflows/desktop_linux_build.yml).
##
##   ./build_linux_packages.sh
##
## Needs Flutter's Linux toolchain, dpkg-dev and rpm. The packages are
## build/linux/packages/quantus-wallet_<X.Y.Z+N>_amd64.deb and
## build/linux/packages/quantus-wallet-<X.Y.Z>-<N>.x86_64.rpm. Both install
## the app in /opt/quantus-wallet, the command quantus-wallet, the launcher
## entry and the PAM service that checks the login password
## (linux/packaging/).

set -euo pipefail

cd "$(dirname "$0")"

NAME=quantus-wallet
APP_ID=com.quantus.desktop-wallet
BINARY=quantus_desktop_wallet
PREFIX=/opt/$NAME
MAINTAINER="Quantus Labs <security@quantus.com>"
HOMEPAGE=https://www.quantus.com
SUMMARY="Quantus Wallet"
DESCRIPTION="Hold, send and receive Quantus, the post-quantum blockchain."
BUNDLE=build/linux/x64/release/bundle
OUT=build/linux/packages
WORK=build/linux/packaging

fail() { echo "Error: $*" >&2; exit 1; }

[ $# -eq 0 ] || fail "Unknown option: $1"

# A failed run must not leave the packages of an earlier one behind.
rm -rf "$OUT" "$WORK"

VERSION_LINE=$(sed -n -E 's/^version: *([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+) *$/\1 \2/p' pubspec.yaml)
[ -n "$VERSION_LINE" ] || fail "pubspec.yaml has no version X.Y.Z+N."
read -r VERSION BUILD <<< "$VERSION_LINE"

[ "$(uname -m)" = x86_64 ] || fail "The packages are for x86-64; this machine is $(uname -m)."
for tool in flutter dpkg-deb dpkg-shlibdeps rpmbuild; do
  command -v "$tool" > /dev/null || fail "$tool is not installed."
done

# The app icon in the hicolor theme, at each size tool/flat_app_icons.swift
# draws.
ICONS=()
for size in 16 24 32 48 64 128 256 512; do
  icon="icons/hicolor/${size}x$size/apps/$APP_ID.png"
  [ -f "linux/packaging/$icon" ] || fail "linux/packaging/$icon is missing; run swift tool/flat_app_icons.swift."
  ICONS+=("$icon")
done

flutter pub get --enforce-lockfile
flutter build linux --release

[ -x "$BUNDLE/$BINARY" ] || fail "The build left no $BUNDLE/$BINARY."

mkdir -p "$OUT" "$WORK"
OUT=$(cd "$OUT" && pwd)
WORK=$(cd "$WORK" && pwd)

# The files as both packages install them.
ROOT=$WORK/root
mkdir -p "$ROOT$PREFIX" "$ROOT/usr/bin"
cp -a "$BUNDLE/." "$ROOT$PREFIX/"
# Flutter installs the bundle's libraries without the execute bit, and rpm
# reads the libraries a shared object needs only from executable files.
find "$ROOT$PREFIX/lib" -type f -name '*.so*' -exec chmod 755 {} +
ln -s "$PREFIX/$BINARY" "$ROOT/usr/bin/$NAME"
install -D -m 644 "linux/packaging/$APP_ID.desktop" "$ROOT/usr/share/applications/$APP_ID.desktop"
install -D -m 644 "linux/packaging/pam.d/$NAME" "$ROOT/etc/pam.d/$NAME"
for icon in "${ICONS[@]}"; do
  install -D -m 644 "linux/packaging/$icon" "$ROOT/usr/share/$icon"
done

# The app and the libraries it carries, whose own needs make the packages'
# dependencies.
ELF_FILES=("$ROOT$PREFIX/$BINARY")
while IFS= read -r -d '' lib; do ELF_FILES+=("$lib"); done \
  < <(find "$ROOT$PREFIX/lib" -type f -name '*.so*' -print0 | sort -z)

# --- .deb ---
DEB_ROOT=$WORK/deb
cp -a "$ROOT" "$DEB_ROOT"
mkdir -p "$DEB_ROOT/DEBIAN"

# dpkg-shlibdeps reads the system's packages for the libraries the app uses.
# It needs a debian/control beside it, and skips the libraries the app carries
# because they are in the package being built, outside the public library
# directories.
SHLIBDEPS=$WORK/shlibdeps
mkdir -p "$SHLIBDEPS/debian"
printf 'Source: %s\n\nPackage: %s\nArchitecture: amd64\n' "$NAME" "$NAME" > "$SHLIBDEPS/debian/control"
DEB_ELF_FILES=()
for file in "${ELF_FILES[@]}"; do DEB_ELF_FILES+=("$DEB_ROOT${file#"$ROOT"}"); done
DEPENDS=$(cd "$SHLIBDEPS" && dpkg-shlibdeps -O -l"$DEB_ROOT$PREFIX/lib" "${DEB_ELF_FILES[@]}" \
  | sed -n 's/^shlibs:Depends=//p')
[ -n "$DEPENDS" ] || fail "dpkg-shlibdeps found no dependencies."

cat > "$DEB_ROOT/DEBIAN/control" <<EOF
Package: $NAME
Version: $VERSION+$BUILD
Architecture: amd64
Maintainer: $MAINTAINER
Installed-Size: $(du -sk --exclude=DEBIAN "$DEB_ROOT" | cut -f1)
Depends: $DEPENDS
Recommends: gnome-keyring | kwalletmanager
Section: utils
Priority: optional
Homepage: $HOMEPAGE
Description: $SUMMARY
 $DESCRIPTION
EOF
# The PAM service is the system's configuration: an update keeps a changed one.
echo "/etc/pam.d/$NAME" > "$DEB_ROOT/DEBIAN/conffiles"
chmod 755 "$DEB_ROOT/DEBIAN"
chmod 644 "$DEB_ROOT/DEBIAN/control" "$DEB_ROOT/DEBIAN/conffiles"

dpkg-deb --root-owner-group -Zxz --build "$DEB_ROOT" "$OUT/${NAME}_${VERSION}+${BUILD}_amd64.deb"

# --- .rpm ---
RPM_TOP=$WORK/rpm
mkdir -p "$RPM_TOP/SPECS"

# rpm finds the libraries each file needs by itself. It must not ask for, nor
# offer to the system, the libraries the app carries.
BUNDLED=$(find "$ROOT$PREFIX/lib" -type f -name '*.so*' -exec basename {} \; | sort | sed 's/[.+]/\\&/g' | paste -sd '|' -)
[ -n "$BUNDLED" ] || fail "The build has no libraries in $BUNDLE/lib."

cat > "$RPM_TOP/SPECS/$NAME.spec" <<EOF
%global debug_package %{nil}
%global __os_install_post %{nil}
%define _build_id_links none
# SHA-256 file digests, as Fedora expects.
%define _binary_filedigest_algorithm 8
%global __provides_exclude_from ^$PREFIX/.*\$
%global __requires_exclude ^($BUNDLED)

Name: $NAME
Version: $VERSION
Release: $BUILD
Summary: $SUMMARY
License: MIT
URL: $HOMEPAGE
Packager: $MAINTAINER
Vendor: Quantus Labs
Recommends: (gnome-keyring or kwalletmanager5 or kwalletmanager)

%description
$DESCRIPTION

%install
cp -a "$ROOT/." "%{buildroot}/"

%files
%defattr(-,root,root,-)
$PREFIX
/usr/bin/$NAME
/usr/share/applications/$APP_ID.desktop
$(printf '/usr/share/%s\n' "${ICONS[@]}")
%config(noreplace) /etc/pam.d/$NAME
EOF

rpmbuild -bb --target x86_64 \
  --define "_topdir $RPM_TOP" \
  --define "_rpmdir $RPM_TOP/RPMS" \
  "$RPM_TOP/SPECS/$NAME.spec"
mv "$RPM_TOP/RPMS/x86_64/$NAME-$VERSION-$BUILD.x86_64.rpm" "$OUT/"

rm -rf "$WORK"
echo "Packages:"
ls -1 "$OUT"
