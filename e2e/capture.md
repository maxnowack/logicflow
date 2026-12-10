# Capture

Covers `docs/SPEC.md` §"Capture".

## Setup

Demo build, scenario *Ready Device*.

## Steps

1. Set Rate 8 MHz, Duration 10 ms. **Expect:** hint "80,000 samples · 156 KB" (number formatting per locale).
2. Enter a duration above the maximum for 24 MHz and commit. **Expect:** the value is clamped and the hint names the maximum.
3. Start: Immediately. Press Capture. **Expect:** status "Capturing", window title "Capture <timestamp>" with subtitle "Not saved"; on completion the waveform appears and no TRG marker is drawn.
4. Start: Rising edge, on D0. Capture. **Expect:** the TRG marker sits on a rising edge of D0; the Inspector shows "Rising edge on D0".
5. Start a capture and press Stop (⌘.). **Expect:** the partial capture is kept.
6. Scenario *Disconnect During Capture*, capture. **Expect:** partial samples visible, recoverable error with Reconnect.

## Hardware (blocked without an analyzer)

- Edge trigger: feed a known signal, verify the trigger position and the 10 % pre-trigger window.
- Accuracy: a known-frequency clock measures within one sample period at each rate.
