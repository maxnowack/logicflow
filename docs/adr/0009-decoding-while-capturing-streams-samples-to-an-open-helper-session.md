# 0009 – Decoding while capturing streams samples to an open helper session

- Status: accepted
- Date: 2026-12-10

## Context

A capture should be able to stop when the decoded data shows something —
text on a UART, a write to an I2C address, a decoder warning — and run
until then ("until stopped"). That needs decoding while samples arrive.
libsigrokdecode decoders keep state between samples (a byte half received,
a transfer open), so the capture cannot be decoded in independent windows:
a frame across a window edge would be lost or invented.

Alternatives considered:

- Re-decode the whole capture so far after every chunk: correct, but the
  work grows with the square of the capture length.
- Decode independent windows with an overlap: cheaper, but a transaction
  longer than the overlap decodes wrong, silently.
- Evaluate the stop condition in the helper and stop the capture there:
  the condition would need the transaction grouping and the Find syntax,
  which live in the app, twice — and the helper's demo engine and the
  app's mock would each need their own copy to be testable.

## Decision

We keep one libsigrokdecode session open per live decode in the helper
and feed it the capture's chunks as they arrive, numbering samples on from
the previous part. The XPC protocol gains `openDecodeStream`,
`feedDecodeStream` and `closeDecodeStream`; a feed answers with the
annotations that part completed, as a `DecodeResult`. The helper keeps at
most four streams and drops the oldest, so a lost close cannot pile up
decoder sessions. The one-shot `decode` is a stream opened, fed once and
released.

The app evaluates the stop condition on the annotations, building
transactions from those not yet ruled out (`LiveDecodeMonitor`), stops the
capture through the existing `stopCapture`, and stores the stream's
annotations as the capture's decoded data. "Until stopped" sets the
capture limit to the in-memory sample budget
(`CaptureConfiguration.maximumSampleCount`); the stop condition and the
mode stay in the app and are not part of the capture configuration sent
to the helper.

## Consequences

- The contract change is additive. A helper older than 1.1 does not know
  the stream methods; the app's stream calls resume on the connection's
  error handler, so the capture then runs without stopping on data.
- The stop takes effect after the matching chunk has been decoded and the
  stop reached the analyzer; samples after the match are kept, and the
  match is shown centered. On hardware this latency is unmeasured.
- Both demo engines (the helper's and the app's mock) generate chunks on
  demand from a repeating pattern, since a capture until stopped can ask
  for 100 million samples.
- The live decode uses the decoder settings of the capture before; a
  capture's first decode still happens after it.
