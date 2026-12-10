# Waveform

Covers `docs/SPEC.md` §"Waveform".

## Setup

Demo build, one completed capture.

## Steps

1. ⌘0. **Expect:** whole capture visible; fast channels render as a filled band, not as a slower fake square wave.
2. Zoom in on D0 until single periods are visible. **Expect:** the readout shows frequency and duty cycle (demo D0: 250 kHz, about 50 %).
3. Select a channel with a very long visible range (> 8 M samples). **Expect:** "Zoom in to measure" instead of a value.
4. Add a cursor (⌥⌘C) twice. **Expect:** labels show Δt and 1/Δt.
5. Drag a cursor near an edge of the selected channel. **Expect:** it snaps to the edge; with ⌥ held it does not.
6. Drag a selection. **Expect:** badge with Δt and frequency; ⇧⌘0 zooms to it.
7. Right-click the waveform. **Expect:** context menu with Add/Remove Cursor, Zoom to Selection, Clear Selection, Zoom to Fit, Rename channel.
8. Rename a channel, then ⌘Z. **Expect:** the old name returns.
9. VoiceOver on the waveform. **Expect:** one element per channel, cursor and decoder event.
