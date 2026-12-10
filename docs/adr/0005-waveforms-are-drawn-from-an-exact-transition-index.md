# 0005 – Zoomed-out waveforms are drawn from an exact transition index

- Status: accepted
- Date: 2026-12-10

## Context

Zoomed out, one pixel column covers thousands of samples. The renderer
used to probe five samples per column and drew nothing when the first and
last sample matched. Fast signals therefore aliased into slower,
plausible-looking square waves, and short glitches disappeared — a wrong
picture that looks right is the worst failure a measurement instrument can
have (UX review S1-3, `plans/done/UX_REVIEW_MAIN_FLOW.md`).

Alternatives considered:

- **More probes per column** — rejected: still a sample, still aliases.
- **Scan every sample per frame** — rejected: 100 million samples per
  redraw are too slow for panning.
- **Min/max per column** — rejected: for one-bit channels it says only
  "both levels occurred", not whether a transition happened in between.

## Decision

We keep `SampleActivityIndex`, a hierarchy of change masks over blocks of
64ᵏ samples, built incrementally while a capture streams in. A column's
"any transition per channel" mask is answered exactly from the coarsest
blocks that fit; a column with a transition draws a full-height stroke.

Measured 2026-12-10: 2,000 random range queries over 300,000 samples match
a brute-force scan exactly (`SampleActivityIndexTests`).

## Consequences

- Rendering cost depends on the zoom, not the capture length.
- Extra memory: about 1/63 of the sample buffer.
- Any new zoomed-out drawing mode uses the index, never a sample
  (`AGENTS.md` §"Waveform rendering").
