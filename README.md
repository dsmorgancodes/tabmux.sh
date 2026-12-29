# tabmux.sh

Replaces Command-Tab on the Mac. Your windows stay in the order you set, each with a
number, and split evenly from the keyboard. It takes the place of
[Amethyst](https://github.com/ianyh/Amethyst).

**Status:** first version.

## Shortcuts

These are the defaults. To change or turn off any of them, click the tabmux logo in
the menu bar and choose Settings, or open tabmux again while it is running. The letters
and signs are for a US keyboard; Settings shows the keys on yours.

| Keys | What happens |
|---|---|
| Command 1–9 | Go to the window in that slot |
| Option-Shift-Return | Swap the current window with window 1 |
| Control-Command 1–9 | Move the current window to that slot |
| Command-Tab, quick tap | Flip between your last two windows |
| Command-Tab, keep holding Command | Show the list in your order; each Tab moves along it |
| Shift-Command-Tab | Move back along the list |
| Escape, while the list is open | Cancel |
| Shift-Command 2, 3, 4 | Split the screen evenly between that many windows |
| The same split again | Bring in the next group of windows |
| Option-Shift + and - | Make the current window wider or narrower; the others fill the rest |
| Option-Shift E | Keep this desktop filled evenly, on or off |
| Option-Shift H | Keep window 1 on half, with the rest stacked in the other half, on or off |

- Even filling puts up to three windows side by side, or four on a very wide screen.
  With more, they form a grid.
- Splits, layouts and resizing only touch the desktop you're on. Each monitor has its own.
- A layout stays on for its desktop, and after a restart, until you turn it off. Settings
  can turn one on for every desktop. It rearranges when windows open, close or move to
  another desktop, not when you drag one.
- Windows that cannot be resized are left out of layouts.
- In half and stack, window 1 is on the right. Settings can put it on the left.
- In half and stack, making a stacked window wider widens the whole stack.
- Slots hold windows, not apps. New windows go to the end.
- Slots cover the windows you can see, across all your monitors.
- The order is forgotten when tabmux quits.
- With the defaults, Command 1–9 no longer switches tabs in browsers and terminals.
- Shift-Command 3 and 4 no longer take screenshots. Shift-Command 5 still does.

### Option 1–9 for desktops

macOS does this itself. In System Settings, open Keyboard > Keyboard Shortcuts >
Mission Control > Mission Control, turn on "Switch to Desktop 1" and the rest, and set
each one to Option and its number.

## Build it

Needs macOS 14 or later and Swift 6. `swift build` and `swift test` work for anyone.
[LICENSE.md](LICENSE.md) says what you may build tabmux for.

On the Mac with the release keys (below), quit Amethyst and run:

```bash
./scripts/update.sh
```

This builds tabmux, signs it with the release certificate and restarts it.

## Release a new version

1. Change the number in `VERSION`.
2. Run `./scripts/release.sh`. It tests, builds for Apple and Intel Macs, signs, and
   prepares the download and update files in `site/`. Nothing goes live.
3. Commit, then run `./scripts/release.sh --publish` to put it live and tag it. Every
   tabmux checks once a day and offers the update.

Use the same command, without changing `VERSION`, when only the site or server changed.

`./scripts/make-license.sh NAME` makes a free license key.

### Release keys

`scripts/setup-keys.sh` made these once. They are in
`~/Library/Keychains/tabmux-release.keychain-db`, whose password is saved in the login
keychain as `tabmux-release-keychain`. **Back up both.**

| Key | If it is lost |
|---|---|
| Certificate | Users must allow Accessibility again, and install one version by hand |
| Update key | Existing copies can no longer update themselves |
| License key | New purchases need an app update before their keys work |

### Payments

Stripe sends people to `https://tabmux.sh/thanks?session_id={CHECKOUT_SESSION_ID}`, where
`server/worker.js` checks the payment, shows the license key once, and emails it to the buyer
with Cloudflare Email Sending. `/lost-key` emails it again, only to the address on the purchase.
The worker needs `PAYMENT_LINK_URL` and `PAYMENT_LINK_ID` in `wrangler.jsonc`, and two secrets:
`STRIPE_KEY`, a restricted key that can only read Checkout Sessions, and `LICENSE_KEY`.
Its database records which purchases were shown and emailed, without names, addresses or keys.

Secrets never go in this repository. Cloudflare keeps them, encrypted, and gives them to
the server while it runs. Each command asks for the value or takes it from the keychain:

```bash
npx wrangler secret put STRIPE_KEY
```

```bash
(. scripts/keychain.sh; unlock_keychain; secret tabmux-license-key) | npx wrangler secret put LICENSE_KEY
```

A check in `scripts/hooks` stops commits that contain something like a key. Turn it on in
a new clone:

```bash
git config core.hooksPath scripts/hooks
```

## Support

Email [support@nerdypros.com](mailto:support@nerdypros.com?subject=TabMux%20Support), or report a
bug in [Issues](https://github.com/dsmorgancodes/tabmux.sh/issues).

## Code

| Path | What it is |
|---|---|
| `Sources/TabmuxCore` | Slots, splits and shortcuts, with no side effects |
| `Sources/TabmuxApp` | The background app |
| `Sources/tabmux` | The `tabmux list` command, for checking what macOS reports |
| `Tests/TabmuxCoreTests` | Tests; run with `swift test` |
| `server` | Payments and license keys; test with `node --test Tests/server` |
| `site` | The website at [tabmux.sh](https://tabmux.sh) |

## License

The code is public to read, but tabmux is not open source. It is free to try for 14 days, then needs a $5 license, and
sharing it or changed versions needs permission. See [LICENSE.md](LICENSE.md).
