# Contributing

Thanks for taking an interest in InputPilot. Bug reports, ideas and pull requests are all welcome.

## Reporting bugs

Use the [bug report template](https://github.com/LucaGerlich/InputPilot/issues/new/choose). The most useful thing you can attach is an exported debug log: menu bar icon → Diagnostics → **Open Debug Log…** → reproduce the problem → **Export…**. It never contains anything you typed. It does contain your keyboards' names, so check them if you named one after yourself.

Please include your macOS version, the InputPilot version (Settings → About) and which keyboards are involved. Device identity behaves differently over USB, Bluetooth and on built-in keyboards.

Report security problems privately, as described in [SECURITY.md](SECURITY.md).

## Development setup

You need **Xcode 26** or newer.

```bash
xcodebuild -scheme InputPilot -destination 'platform=macOS' build
xcodebuild -scheme InputPilot -destination 'platform=macOS' -only-testing:InputPilotTests test
```

An app launched from Xcode runs under the debugger, and macOS attributes Input Monitoring to **Xcode**, not to InputPilot. Test anything that touches the permission with a build launched from Finder.

## How it works

1. A HID callback reports which keyboard produced a key press, and whether the key was a modifier.
2. `AppState` looks up the input source for that keyboard: its **mapping**, then its **own fallback**, then the **global fallback**. If none applies, nothing happens.
3. `SwitchController` waits 400 ms for the keyboard to settle, and at least 1.5 s between two switches.
4. The input source is changed through Text Input Sources (TIS), and `AppState` remembers what it applied. If the current source differs the next time, someone else chose it, and the user's setting decides what happens.

```text
InputPilot/
  App/          AppState (every switching decision), InputPilotApp (windows, menu bar icon)
  Services/     HID, input sources, permission, login item, updates, debug log
  Models/       Device identity, events, settings types
  Persistence/  Mappings and settings in UserDefaults
  UI/           Menu, Settings, welcome window, debug log window
InputPilotTests/  Unit tests; ServiceMocks.swift holds the mocks and clocks
Config/         AppInfo.plist (Sparkle settings)
Scripts/        release.sh, release notes, generators for the website's keyboard art
docs/           The website, served by GitHub Pages. Anything placed here is public on it
audits/         Reviews of the code and their open items
```

`AppState` reaches keyboards, input sources, the permission, the mappings and the clock only through protocols, so switching can be tested without hardware.

## Pull requests

- Branch from `main`, keep commits small, and use `feat:` / `fix:` / `docs:` / `chore:` prefixes.
- CI builds Debug and Release and runs all tests on every pull request. It must be green.
- Add tests for logic changes. Use `waitFor` for things that should happen and `settle()` for things that should not; for timing, use `ControlledClock` instead of real waits.
- Some things cannot be tested automatically: the permission flow, real HID events, the updater and the release pipeline. If you touch those, say in the pull request how you checked them.

## Before you change these

**Device identity.** Mappings are stored as JSON that contains the whole `KeyboardDeviceKey` and its `KeyboardFingerprint`, and are looked up by equality. Renaming or removing a stored property, or changing what `matchesPrimary` compares, breaks existing users' settings. `MappingStoreTests` pins the format earlier releases wrote.

**Privacy.** Only the device and a modifier flag leave the HID callback. Please keep it that way. If you change what it reads, the sentences in README.md, SECURITY.md, the website and Settings have to change in the same commit.

**`appcast.xml`.** It is signed, and the app rejects a feed whose signature does not verify. **Never edit it by hand**, not even to resolve a merge conflict: any change stops updates for every user. Only the release script writes it, and a test checks the signature.

## Releases

Only the maintainer can release: it needs the Developer ID certificate, notary credentials, the Sparkle signing key and a logged-in `gh`.

```bash
Scripts/release.sh <version>
```

The script checks versions and signatures, notarizes and staples the app and the DMG, and writes the signed appcast. It then prints the remaining steps: tag, GitHub release, appcast pull request and Homebrew cask.
