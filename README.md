# Auto Clicker

A small, native macOS auto-clicker that lives in the menu bar. Set a rate, press ⌥⌘C, and it
clicks until you tell it to stop.

- **Native and tiny** — Swift and SwiftUI, no runtime to install, under 1 MB.
- **Universal** — one build for Apple Silicon and Intel, macOS 13 or later.
- **Accurate** — deadlines accumulate from a fixed origin on a high-priority thread, so the
  rate doesn't sag over long runs.
- **Hard to lose control of** — a global hotkey and a corner-of-the-screen panic stop both
  work while something else is frontmost.

## Install

Download the latest `.dmg` from [Releases](../../releases), open it, and drag **Auto Clicker**
to Applications. Releases are signed with a Developer ID and notarized by Apple, so it opens
without security warnings.

On first use macOS asks for **Accessibility** access. This is not optional: macOS blocks
synthetic clicks from any app that doesn't have it, silently. The app shows a banner with a
button that takes you straight to System Settings → Privacy & Security → Accessibility.

> If you replace the app with a newer version and clicking stops working, remove Auto Clicker
> from that Accessibility list and add it again — macOS ties the grant to the exact app it saw.

## Using it

Click the menu bar icon to open the panel.

| Setting | What it does |
| --- | --- |
| **Clicks / second** | 0.05 to 200. The ceiling is deliberate — above it macOS coalesces events anyway, and a runaway loop gets hard to interrupt. |
| **Mouse button** | Left, right, or middle. |
| **Click type** | Single, or a real double-click (a proper click-state chain, not two separate clicks). |
| **Click at** | *Cursor* clicks wherever the pointer is and never moves it. *Fixed* clicks one screen point — set it by hand or with **Use pointer**. |
| **Stop after** | Run forever, stop after N clicks, or stop after N seconds. |

Under **Advanced**:

| Setting | What it does |
| --- | --- |
| **Randomize** | Varies each gap by up to ±N% so the rhythm isn't perfectly uniform. The average rate is unchanged. |
| **Start delay** | Counts down before the first click, giving you time to move the pointer where you want it. |
| **Hotkey** | Click, then press a new combination. Needs ⌘, ⌥, or ⌃ so it can't swallow ordinary typing. |
| **Corner stop** | Stops the run if you park the pointer in any screen corner. A panic stop that needs no keyboard. |
| **Launch at login** | Starts the app (idle, in the menu bar) when you log in. |

Settings persist across launches. The menu bar icon changes while a run is active.

### Stopping a run

Three ways, in order of how much you'll want them:

1. **⌥⌘C** — works from any app.
2. **Slam the pointer into a screen corner** — works even if the clicking is interfering with
   the keyboard. On by default.
3. Open the panel and press **Stop**.

## Building from source

Requires macOS 13+ and the Swift toolchain. Xcode is **not** needed — Command Line Tools are
enough (`xcode-select --install`).

```sh
make test     # run the test suite
make app      # build a signed universal .app into dist/
make dmg      # package it as a .dmg
make install  # copy the built app to /Applications
make icon     # regenerate the app icon from Scripts/make_icon.swift
```

`make app` looks for a "Developer ID Application" identity in your keychain and falls back to
ad-hoc signing. An ad-hoc build runs fine on the machine that built it, but macOS will block it
if you send it to someone else — that's what notarized releases are for.

### Layout

```
Sources/AutoClickerCore/   Engine, scheduler, event emitter, hotkeys, permissions
Sources/AutoClicker/       SwiftUI menu bar app
Sources/AutoClickerTests/  Test suite (a plain executable — see below)
Scripts/                   Icon generation, bundling, DMG, notarization
```

`AutoClickerCore` is deliberately free of UI and of the real mouse: the engine talks to a
`ClickEmitting` protocol and a `MonotonicClock`, so the tests drive whole runs against a fake
emitter and a virtual clock in microseconds, with no cursor movement and no flakiness.

The tests are a plain executable rather than a `.testTarget` because both XCTest and
swift-testing ship only with full Xcode, and this project builds and tests with Command Line
Tools alone. `make test` runs them; they exit non-zero on failure, so CI works normally.

## Releasing

Tag and push:

```sh
git tag v1.0.0
git push origin v1.0.0
```

`.github/workflows/release.yml` builds a universal binary, signs it, notarizes both the app and
the DMG, staples the tickets, verifies Gatekeeper accepts the result, and attaches the DMG plus
a SHA-256 checksum to a GitHub release.

It needs these repository secrets (Settings → Secrets and variables → Actions):

| Secret | Where it comes from |
| --- | --- |
| `MACOS_CERTIFICATE` | Your **Developer ID Application** certificate exported from Keychain Access as a `.p12`, then base64-encoded: `base64 -i cert.p12 \| pbcopy` |
| `MACOS_CERTIFICATE_PASSWORD` | The password you set when exporting the `.p12` |
| `AC_APPLE_ID` | The Apple ID email of your developer account |
| `AC_TEAM_ID` | Your 10-character Team ID, from [developer.apple.com/account](https://developer.apple.com/account) |
| `AC_PASSWORD` | An app-specific password from [appleid.apple.com](https://appleid.apple.com) → Sign-In and Security → App-Specific Passwords |

If you don't already have a Developer ID Application certificate, create one at
developer.apple.com → Certificates → **+** → Developer ID Application. It's separate from the
"Apple Development" certificate Xcode makes for you, and it's the one that permits distribution
outside the App Store.

## A note on scope

This app sends clicks; it can't read your screen, and it doesn't decide what to click. That
makes it useful for repetitive UI work, testing, accessibility, and games that permit it — and
it also means it can violate the terms of service of software that doesn't. That's on you.

## License

MIT — see [LICENSE](LICENSE).
