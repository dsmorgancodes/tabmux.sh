# Shared by the release scripts. Secrets live in their own keychain, whose password is in
# the login keychain. Nothing here prints a secret.
keychain="$HOME/Library/Keychains/tabmux-release.keychain-db"
identity="tabmux release"

unlock_keychain() {
  security find-generic-password -s tabmux-release-keychain -w | {
    read -r password
    printf 'unlock-keychain -p "%s" "%s"\n' "$password" "$keychain" | security -i
  }
}

# secret NAME: writes a stored secret to standard output, for piping only.
secret() {
  security find-generic-password -s "$1" -w "$keychain"
}
