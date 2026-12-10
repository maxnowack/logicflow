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
