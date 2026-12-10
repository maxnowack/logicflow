# Decoding

Covers `docs/SPEC.md` §"Decoding". Events are simulated until libsigrokdecode is wired.

## Setup

Demo build, one completed capture, channels still named D0–D7.

## Steps

1. Decode… (⇧⌘D). **Expect:** sheet with Protocol I2C, SCL = D0, SDA = D1 prefilled.
2. Press Decode. **Expect:** D0/D1 renamed to SCL/SDA, a decoder lane "I2C" with events, the view jumps to the first event, status "I2C: <n> events decoded".
3. Inspector ▸ Decoded Events: click an event. **Expect:** the waveform centers on it.
4. ⌘Z. **Expect:** decode and renames undone.
5. Choose a mapping that cannot decode. **Expect:** an alert that explains the fix; Capture stays available.
