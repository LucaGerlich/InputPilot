# InputPilot

**Type on the right keyboard, get the right language.** InputPilot is a small macOS menu bar app that notices which keyboard you are typing on and switches the input source to match.

[![InputPilot: the layout follows the keyboard](docs/og-card.png)](https://inputpilot.lucagerlich.dev)

[![Latest release](https://img.shields.io/github/v/release/LucaGerlich/InputPilot?label=download)](https://github.com/LucaGerlich/InputPilot/releases/latest)
[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black)](https://github.com/LucaGerlich/InputPilot/releases/latest)
[![CI](https://github.com/LucaGerlich/InputPilot/actions/workflows/ci.yml/badge.svg)](https://github.com/LucaGerlich/InputPilot/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue)](LICENSE)

If you keep a German external keyboard next to a US MacBook keyboard, you know the problem: every move between them means fixing the layout by hand. macOS switches input sources per app or per window, never per keyboard. Map each keyboard once and InputPilot does it for you.

## Install

With [Homebrew](https://brew.sh):

```bash
brew install --cask lucagerlich/tap/inputpilot
```

Or download the DMG from the [latest release](https://github.com/LucaGerlich/InputPilot/releases/latest) and drag InputPilot into Applications.

It needs macOS 13 (Ventura) or newer, on Apple silicon or Intel. The app is signed with a Developer ID certificate and notarized by Apple, so macOS only asks you to confirm the first launch. Updates arrive through [Sparkle](https://sparkle-project.org).

## Set up

1. **Open InputPilot.** It lives in the menu bar; there is no Dock icon. A welcome window opens.
2. **Allow Input Monitoring**, then click **Relaunch InputPilot**. macOS applies the permission only to a fresh start.
3. **Type a few keys on each keyboard**, open **Settings** from the menu bar icon, and pick an input source for each one.

That's it. When you move to another keyboard, the layout follows about 0.4 seconds after the first key press.

## What it does

- **One input source per keyboard**, set in Settings or with one click on "Use … for …" in the menu.
- **Fallbacks**, for a keyboard whose input source was removed and for every keyboard you have not mapped.
- **Respects your own choice.** Pick a layout by hand and InputPilot keeps it until you switch keyboards. Settings has three other options, including the opposite.
- **Remembers keyboards** across unplugging and other USB ports. Two keyboards of the same model each get their own layout.
- **No flapping.** Quick back-and-forth is smoothed out. Pressing only ⇧, ⌘, ⌥ or ⌃ never switches, and neither do F1–F12, which on Apple keyboards include brightness and volume. Both can be changed in Settings.
- **Undo and pause** from the menu, and **Open at login** if you want it.

## Your privacy

To tell your keyboards apart, InputPilot has to see that *a* key was pressed and on *which* device. macOS puts that behind the Input Monitoring permission.

**It never records what you type.** From each key press it keeps two things: the device that sent it, and whether the key was a modifier. The key's usage code is read only to work out the second and to skip F1–F12, then discarded. It is never stored, logged or transmitted.

The only network traffic is Sparkle's update check, once a day or when you ask for it, and the download of any update you accept. No telemetry, no analytics, no crash reporter. [SECURITY.md](SECURITY.md) describes what is read, stored and sent.

## Known limits

- **The first character or two** can still land in the old layout, because InputPilot reacts to a key press rather than preventing it.
- **Password fields.** While a password field is active, or an app's Secure Keyboard Entry is on (for example in Terminal), macOS hides key presses from InputPilot, so it cannot switch there. Type a key somewhere else on that keyboard first.
- **Bluetooth, cable and receiver count as different keyboards.** If you use one keyboard in several ways, give it an input source once for each.
- **A shared USB receiver** can make several wireless keyboards appear as a single one, usually named "USB Receiver". Connect them by Bluetooth, or give each its own receiver.
- **Two identical keyboards** are told apart by their USB port. If you move one, it keeps its layout as long as the other stays plugged in where you set it up; otherwise pick its input source again. Swapping the two swaps their layouts.
- **Karabiner-Elements** takes exclusive access to every keyboard whose events it modifies, so InputPilot cannot see which one you used. In Karabiner-Elements → Devices, turn off "Modify events" for each keyboard InputPilot should tell apart, then relaunch InputPilot.

## Troubleshooting

**Nothing switches.** Open the menu: it shows the keyboard you are typing on, what it maps to, and whether switching is off, paused, or holding a layout you chose yourself. The input source must still be enabled in System Settings → Keyboard → Input Sources.

**The menu bar icon is a warning triangle.** Input Monitoring is missing, or InputPilot needs a relaunch to use it. The menu says which.

**InputPilot is not listed under Input Monitoring.** Add it by hand: System Settings → Privacy & Security → Input Monitoring → **+** → InputPilot in Applications, then switch it on.

**The icon is nowhere to be seen.** macOS hides menu bar icons that do not fit. Open InputPilot again from Finder or Spotlight, and Settings appears.

**A keyboard is missing.** Press a letter key on it. InputPilot learns about a keyboard from its first key press.

**My layout changes back, or does not.** That is "When you change the input source yourself" in Settings → Switching. macOS's own "Automatically switch to a document's input source" also counts as a change you made.

**Something else?** Open the menu → Diagnostics → **Open Debug Log…**, reproduce the problem, export the log and attach it to a [new issue](https://github.com/LucaGerlich/InputPilot/issues/new/choose). It never contains what you typed. It does contain your keyboards' names, so check them if you named one after yourself.

## Contributing

Issues and pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) explains how to build InputPilot, how it is put together, and what to know before changing it.

```bash
git clone https://github.com/LucaGerlich/InputPilot.git
cd InputPilot
xcodebuild -scheme InputPilot -destination 'platform=macOS' test
```

## License

[Apache License 2.0](LICENSE) © 2026 Luca Gerlich. The app includes [Sparkle](https://github.com/sparkle-project/Sparkle), under [its own licence](InputPilot/Sparkle-LICENSE.txt).
