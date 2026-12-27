#!/bin/sh
# Prepares the version in VERSION for tabmux.sh. Add --publish to put it, and the rest of
# the site, live. Everyone's tabmux then offers the update.
set -eu
cd "$(dirname "$0")/.."
. scripts/keychain.sh
version=${TABMUX_VERSION:-$(cat VERSION)}
out=${TABMUX_SITE:-site}
url=${TABMUX_URL:-https://tabmux.sh}
app=$(mktemp -d)/tabmux.app

swift test
TABMUX_OUT="$app" TABMUX_ARCHITECTURES="--arch arm64 --arch x86_64" ./scripts/build-app.sh
rm -rf "$out/download"
mkdir -p "$out/download"
zip="$out/download/tabmux-$version.zip"
ditto -c -k --keepParent "$app" "$zip"
cp "$zip" "$out/download/tabmux.zip"
unlock_keychain
signature=$(secret tabmux-update-key | swift scripts/sign.swift update "$zip")

cat > "$out/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>tabmux</title>
    <item>
      <title>tabmux $version</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$version</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <enclosure url="$url/download/tabmux-$version.zip" length="$(stat -f %z "$zip")" type="application/octet-stream" sparkle:edSignature="$signature"/>
    </item>
  </channel>
</rss>
XML
rm -rf "$(dirname "$app")"
echo "Prepared tabmux $version ($(du -h "$zip" | cut -f1 | tr -d ' '))"
if [ "${1:-}" = --publish ]; then npx wrangler deploy; else echo "Not published. Use --publish to put it live."; fi
