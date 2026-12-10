# Mac integration

Covers `docs/SPEC.md` §"Mac integration".

## Setup

Demo build, run once from its build folder so macOS registers the app and
its extensions. A saved session (⌘S after a capture) in a Finder window.

## Steps

1. Finder, icon view. **Expect:** the session's icon shows the channels' waveform, not a generic document.
2. Select it, press Space. **Expect:** a preview with the title, "8 channels · 8 MHz · 10.0 ms" (plus "Decoded: …" when the session was decoded) and one named lane per channel.
3. Double-click the file with LogicFlow closed. **Expect:** LogicFlow opens it.
4. Shortcuts: new shortcut with *Capture* (duration 5) then *Export Capture* (CSV) then *Save File*. Run it. **Expect:** LogicFlow captures 40,000 samples and the saved file starts with `sample,time_seconds,value_hex`.
5. Add *Decode Capture* (Recognized Protocol) after *Capture* and show its result. **Expect:** CSV text of the transactions with the decoded data panel's columns; it contains the UART line "Hello from LogicFlow!".
6. Run *Export Capture* in a fresh launch with no capture. **Expect:** the shortcut stops with "There is no capture yet. Run “Capture” first."
7. Spotlight: type "Capture with LogicFlow". **Expect:** the action is offered.

## Updates (release build only)

8. Install the previous release, then LogicFlow ▸ Check for Updates…. **Expect:** Sparkle offers the new version with its notes; Install and Relaunch replaces the app and opens the new version (About shows it).
9. `brew trust maxnowack/tap`, then `brew install --cask maxnowack/tap/logicflow` on a Mac without LogicFlow. **Expect:** the notarized app in /Applications opens without a Gatekeeper warning.
