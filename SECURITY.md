# Security and Privacy

InputPilot asks for Input Monitoring, the permission that lets an app see keyboard events. That is a lot of trust to ask for, so here is exactly what the app does with it.

## What InputPilot reads

To decide which input source to activate, InputPilot needs to know **which keyboard** produced the most recent key press. Its HID callback takes two things from each event:

- the device that sent it (vendor ID, product ID, transport, product name, location)
- whether the key was a modifier

Nothing else leaves that callback. The key's usage code is read inside it, solely to decide whether the key was a modifier and, while **Ignore F1–F12** is on, to drop those twelve keys. It exists only as a local constant within the callback and is gone when the callback returns — it is never kept in a property, stored, logged or transmitted, and no character or typed text is derived from it anywhere in the app.

While a password field is active, or an app has turned on Secure Keyboard Entry, macOS keeps key presses from InputPilot altogether.

## What InputPilot stores

Settings and keyboard mappings live in `UserDefaults` (`com.lucagerlich.InputPilot`):

- for each keyboard you have mapped or given a fallback: its identifiers (vendor ID, product ID, transport, product name, location) and the input source mapped to it
- your fallbacks, the auto-switch, modifier-only, F-key and manual-change settings, the pause timestamp, and whether the first run is finished
- only if stored mappings ever fail to decode: a `.corrupted` backup of that data, so it is not lost

Sparkle keeps its own bookkeeping in the same place: when it last checked for updates, whether to check for and install them automatically, a version you chose to skip, whether the app has launched before, and a random number it uses for staged rollouts. Its downloads and web cache are in `~/Library/Caches` and `~/Library/HTTPStorages`. macOS itself saves the positions of the windows and the menu bar icon with the settings. Open at login, if you turn it on, is registered with macOS itself, not stored by InputPilot. Versions up to 1.1.0 also left a migration flag there, which nothing reads any more. No key or typing data is stored anywhere.

The debug log is an in-memory ring buffer of at most 200 entries, holding device names and identifiers, permission state, input source names, and errors. A keyboard's name can contain your own if you renamed it that way. It is never written to disk unless you explicitly export it, and only reaches the clipboard if you copy it. As each entry is recorded, a filter replaces any occurrence of `keycode`, `typedtext`, `characters`, `appcontents` and `keystroke` with `[redacted]`. That filter is a tripwire, not the guarantee — the guarantee is that no code path sends key data to the log in the first place.

## What leaves your Mac

Update checks against the appcast at `raw.githubusercontent.com` — automatically about once a day, and whenever you choose Check for Updates — and the download itself when you accept an update. Each check is an ordinary HTTPS request, so GitHub sees your IP address, a user agent naming the app and Sparkle versions, and the standard headers macOS adds to every request, including your preferred language. Nothing about your keyboards or typing is sent. There is no telemetry, no analytics, and no crash reporter.

Sparkle verifies every update before installing it: an EdDSA signature over the downloaded archive, checked against the public key built into the app, and a check that the new app carries a valid code signature. Each release is also notarized by Apple.

## Supply chain

One third-party dependency: [Sparkle](https://github.com/sparkle-project/Sparkle), the standard macOS updater, pinned to a major version via Swift Package Manager. Releases are built locally, signed with a Developer ID certificate, and notarized by Apple. Signing keys are never stored in the repository or in CI — the CI workflow builds and tests only, and cannot produce a signed artifact.

## Supported versions

Fixes go into the latest release. Please update before reporting a problem.

## Reporting a vulnerability

Report privately through [GitHub Security Advisories](https://github.com/LucaGerlich/InputPilot/security/advisories/new) rather than a public issue. Please include the version, your macOS version, and how to reproduce the problem. You can expect an initial response within a week.

If you find that InputPilot handles keystroke data in any way this document does not describe, treat it as a security issue and report it that way.
