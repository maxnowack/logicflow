# Sessions and export

Covers `docs/SPEC.md` §"Capture history, saving and quitting" and §"Export".

## Setup

Demo build, scenario *Ready Device*.

## Steps

1. Capture twice. **Expect:** Inspector ▸ Captures lists both, each marked unsaved; ⌘[ and ⌘] switch between them, channel names are kept per capture.
2. Quit (⌘Q). **Expect:** alert "2 captures are not saved" with Save…, Cancel, Quit Without Saving. Cancel keeps the app running.
3. ⌘S on a new capture. **Expect:** save panel for `.logicflowsession`; afterwards the subtitle no longer says "Not saved". A second ⌘S saves without a panel.
4. Open the saved file with ⌘O in a fresh launch. **Expect:** the capture, its names, cursors and decoder events are restored.
5. Delete the file in Finder, then File ▸ Open Recent ▸ it. **Expect:** a friendly error, no crash.
6. ⇧⌘E, choose CSV. **Expect:** file with header `sample,time_seconds,value_hex`; status "Exported …" with Show in Finder.
7. ⇧⌘E, choose RAW. **Expect:** binary file, one byte per sample for 8 channels.
8. Capture twice, Capture ▸ Compare With ▸ the first. **Expect:** the comparison bar says "no differences" (the demo signal repeats).
9. Align at "Cursor C1", then drag C1 a little. **Expect:** the bar shows a count of differences, red tints in the lanes, the orange reference trace shifted; ⌘' steps to "Difference 1 of …" and selects it.
10. Select a range, Edit ▸ Copy Waveform as Image, paste into Preview (File ▸ New from Clipboard). **Expect:** the selected samples with lane names on the left at Retina resolution. File ▸ Save Waveform as Image… writes the same PNG and offers Show in Finder.
