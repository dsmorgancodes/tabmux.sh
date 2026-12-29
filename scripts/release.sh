#!/bin/sh
# Prepares the version in VERSION for tabmux.sh. Add --publish to put it, and the rest of
# the site, live. Everyone's tabmux then offers the update.
set -eu
cd "$(dirname "$0")/.."
. scripts/keychain.sh
version=${TABMUX_VERSION:-$(cat VERSION)}
out=${TABMUX_SITE:-site}
url=${TABMUX_URL:-https://tabmux.sh}

publish=; if [ "${1:-}" = --publish ]; then publish=yes; fi
zip="$out/download/tabmux-$version.zip"
# What goes into the app. A published version is tagged, and its app never changes after that.
parts="Sources Resources Package.swift Package.resolved LICENSE.md scripts/build-app.sh scripts/public-keys.env"

# shellcheck disable=SC2086
changed_since() { ! git diff --quiet "$1" -- $parts || [ -n "$(git ls-files --others --exclude-standard -- $parts)" ]; }

stop() { echo "$1" >&2; exit 1; }

build() {
  app=$(mktemp -d)/tabmux.app
  swift test
  TABMUX_OUT="$app" TABMUX_ARCHITECTURES="--arch arm64 --arch x86_64" ./scripts/build-app.sh
  # Older versions stay, because an update offered earlier may still point to one.
  mkdir -p "$out/download"
  rm -f "$zip"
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
}

node --test Tests/server
if [ -n "$publish" ] && changed_since HEAD; then stop "Commit the app's changes before publishing."; fi
if git rev-parse -q --verify "refs/tags/v$version" >/dev/null; then
  if changed_since "v$version"; then stop "The app has changed since $version was published. Change VERSION first."; fi
  # These are not in git, so they could be missing or left from a version that was only prepared.
  if ! cmp -s "$zip" "$out/download/tabmux.zip" || ! grep -q "<sparkle:version>$version<" "$out/appcast.xml"; then
    stop "The download or update file in $out is not the published $version. Copy tabmux.zip, tabmux-$version.zip and appcast.xml from $url first."
  fi
  echo "tabmux $version is already out, so only the site and server have changes."
else
  build
fi

if [ -z "$publish" ]; then echo "Not published. Use --publish to put it live."; exit; fi
npx wrangler d1 migrations apply tabmux --remote
npx wrangler d1 migrations list tabmux --remote 2>&1 | grep -q "No migrations to apply" \
  || stop "The database is not up to date, so nothing was published."
npx wrangler deploy
git tag "v$version" 2>/dev/null || true
