#!/bin/sh
# Makes a free license key, for yourself, a friend or a lost purchase:
#   ./scripts/make-license.sh NAME
set -eu
cd "$(dirname "$0")/.."
. scripts/keychain.sh
unlock_keychain
secret tabmux-license-key | swift scripts/sign.swift license "gift-${1:?Say who it is for}"
