#!/bin/sh
# Run once. Creates the certificate that signs tabmux, the key that signs updates and the
# key that signs licenses. Stops if they exist: replacing them would cut off current users.
set -eu
cd "$(dirname "$0")/.."
. scripts/keychain.sh
if [ -e "$keychain" ]; then echo "The tabmux keys already exist." >&2; exit 1; fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
chmod 700 "$work"
umask 077

password=$(/usr/bin/openssl rand -hex 24)
printf 'create-keychain -p "%s" "%s"\n' "$password" "$keychain" | security -i
printf 'add-generic-password -a tabmux -s tabmux-release-keychain -w "%s"\n' "$password" | security -i
security set-keychain-settings -lut 3600 "$keychain"
unlock_keychain

cat > "$work/cert.conf" <<CONF
[req]
distinguished_name = name
x509_extensions = ext
prompt = no
[name]
CN = $identity
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONF
/usr/bin/openssl req -x509 -newkey rsa:3072 -nodes -days 9125 -config "$work/cert.conf" \
  -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" -name "$identity" \
  -out "$work/cert.p12" -passout "pass:$password"
printf 'import "%s" -k "%s" -P "%s" -T /usr/bin/codesign\n' "$work/cert.p12" "$keychain" "$password" | security -i >/dev/null
# Lets codesign use the key without asking each time.
printf 'set-key-partition-list -S apple-tool:,apple: -s -k "%s" "%s"\n' "$password" "$keychain" | security -i >/dev/null

for name in tabmux-update-key tabmux-license-key; do
  swift scripts/make-key.swift > "$work/$name"
  printf 'add-generic-password -a tabmux -s %s -w "%s" "%s"\n' "$name" "$(sed -n 1p "$work/$name")" "$keychain" | security -i
done

cat > scripts/public-keys.env <<ENV
# Safe to share. Made by setup-keys.sh.
UPDATE_PUBLIC_KEY=$(sed -n 2p "$work/tabmux-update-key")
LICENSE_PUBLIC_KEY=$(sed -n 2p "$work/tabmux-license-key")
CERTIFICATE_SHA1=$(/usr/bin/openssl x509 -in "$work/cert.pem" -outform der | shasum | cut -d' ' -f1)
ENV
echo "Created. Back up $keychain and its password (tabmux-release-keychain in your login keychain)."
