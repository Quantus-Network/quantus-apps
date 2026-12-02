#!/bin/sh

## Write the Sparkle feed (appcast.xml) of one DMG release to standard output.
##
##   ./make_appcast.sh --version 0.1.0 --build 3 --url <DMG URL> \
##     --length <DMG bytes> --signature <EdDSA signature> \
##     --notes-file <release notes> --date "<RFC 822 date>"
##
## .github/workflows/publish_desktop_appcast.yml runs it when a desktop-v*
## release is published. The feed holds that release only: Sparkle offers the
## newest version, compared by build number (CFBundleVersion). The oldest macOS
## it asks for is the Xcode project's deployment target.
##
## The notes file is the release's notes. Sparkle's update window shows, as
## written, the part above the marker line that
## release/draft_desktop_release.sh starts them with: what's new, written by
## hand before publishing. The rest says how to install on every system, and
## is not for someone who is updating a Mac. Notes without the line, or with
## nothing above it, are refused.

set -eu

# The line the notes are cut at; the same in release/draft_desktop_release.sh.
MARKER="<!-- Write what's new above this line. The Mac app shows only that part when it offers this update. -->"

fail() { echo "Error: $*" >&2; exit 1; }

VERSION=""
BUILD=""
URL=""
LENGTH=""
SIGNATURE=""
NOTES=""
DATE=""
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || fail "$1 needs a value."
  case "$1" in
    --version) VERSION="$2" ;;
    --build) BUILD="$2" ;;
    --url) URL="$2" ;;
    --length) LENGTH="$2" ;;
    --signature) SIGNATURE="$2" ;;
    --notes-file) NOTES="$2" ;;
    --date) DATE="$2" ;;
    *) fail "Unknown option: $1" ;;
  esac
  shift 2
done

printf '%s' "$VERSION" | grep -Eqx '[0-9]+\.[0-9]+\.[0-9]+' || fail "--version must be X.Y.Z, not '$VERSION'."
printf '%s' "$BUILD" | grep -Eqx '[0-9]+' || fail "--build must be a number, not '$BUILD'."
# Nothing in the URL needs escaping in XML.
printf '%s' "$URL" | grep -Eqx 'https://[A-Za-z0-9._~:/?#@!$()*+,;=%-]+' || fail "--url must be an https URL, not '$URL'."
printf '%s' "$LENGTH" | grep -Eqx '[0-9]+' || fail "--length must be the DMG's size in bytes, not '$LENGTH'."
printf '%s' "$SIGNATURE" | grep -Eqx '[A-Za-z0-9+/]+={0,2}' || fail "--signature must be sign_update's base64 EdDSA signature."
printf '%s' "$DATE" | grep -Eqx '[A-Za-z0-9 ,:+-]+' || fail "--date must be an RFC 822 date, not '$DATE'."
[ -f "$NOTES" ] && [ -r "$NOTES" ] || fail "Cannot read the notes file '$NOTES'."

# GitHub saves notes edited on its site with Windows line endings.
WHATS_NEW=$(tr -d '\r' < "$NOTES" | awk -v marker="$MARKER" '
  $0 == marker { found = 1; exit }
  { print }
  END { exit !found }') \
  || fail "The notes in '$NOTES' have no marker line: $MARKER"
printf '%s' "$WHATS_NEW" | grep -q '[^[:space:]]' \
  || fail "The notes in '$NOTES' say nothing above the marker line: write what's new there."

PROJECT="$(dirname "$0")/macos/Runner.xcodeproj/project.pbxproj"
MINIMUM=$(sed -n 's/.*MACOSX_DEPLOYMENT_TARGET = \([0-9.]*\);.*/\1/p' "$PROJECT" | sort -u)
[ "$(printf '%s\n' "$MINIMUM" | grep -c .)" -eq 1 ] \
  || fail "Expected one MACOSX_DEPLOYMENT_TARGET in $PROJECT; found: $MINIMUM"

escape() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

# The description is HTML for Sparkle, kept as text in the XML: what's new
# escaped for HTML inside <pre>, and all of that escaped again for XML.
{
  cat << EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Quantus Wallet</title>
    <item>
      <title>Quantus Wallet $VERSION</title>
      <pubDate>$DATE</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$MINIMUM</sparkle:minimumSystemVersion>
EOF
  printf '      <description>'
  { printf '<pre>'; printf '%s\n' "$WHATS_NEW" | escape; printf '</pre>'; } | escape
  printf '</description>\n'
  cat << EOF
      <enclosure url="$URL" length="$LENGTH" type="application/octet-stream" sparkle:edSignature="$SIGNATURE"/>
    </item>
  </channel>
</rss>
EOF
}
