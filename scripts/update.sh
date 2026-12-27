#!/bin/sh
# Rebuilds tabmux and restarts it, for trying a change on this Mac.
set -eu
cd "$(dirname "$0")/.."
. scripts/public-keys.env
# macOS ties the Accessibility permission to the certificate. Clear one from an older build.
old=$(codesign -d -r- build/tabmux.app 2>/dev/null || true)
./scripts/build-app.sh
defaults read sh.tabmux.app license >/dev/null 2>&1 \
  || defaults write sh.tabmux.app license "$(./scripts/make-license.sh developer)"
pkill -x tabmux && sleep 1 || true
case "$old" in
  *"$CERTIFICATE_SHA1"*) ;;
  *) tccutil reset Accessibility sh.tabmux.app
     echo "Turn on tabmux in System Settings > Privacy & Security > Accessibility. This is only needed once." ;;
esac
open build/tabmux.app
