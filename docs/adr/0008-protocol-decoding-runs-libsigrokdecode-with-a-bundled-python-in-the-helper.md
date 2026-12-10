# 0008 – Protocol decoding runs libsigrokdecode with a bundled Python in the helper

- Status: accepted
- Date: 2026-12-10

## Context

Decoding was simulated. libsigrokdecode offers about 100 maintained
protocol decoders, but they are Python modules: the library embeds a
Python interpreter and needs its standard library at runtime. A user's Mac
has no suitable Python, and Homebrew's lives at paths the app cannot rely
on. Captures run to millions of samples, and the helper already isolates
the native sigrok code from the UI (ADR 0003).

Alternatives considered:

- **Own decoders in Swift** — rejected: each protocol is its own project,
  and matching sigrok's coverage and edge cases would take years.
- **Use the system's or Homebrew's Python** — rejected: macOS ships no
  Python framework, and a Homebrew dependency breaks the app on every Mac
  without the same setup.
- **Decode in the app process** — rejected: a decoder fault or a Python
  crash would take the UI down, and Python's global interpreter state
  would live in the app.
- **sigrok-cli as a subprocess** — rejected for the reasons in ADR 0003.

## Decision

The acquisition helper loads libsigrokdecode with `dlopen` and decodes in
its own process. The build bundles a stripped copy of the Python framework
libsigrokdecode links (no tests, IDLE, tkinter, pip, site-packages, and no
extension modules that pull further Homebrew libraries), the decoders, and
the license text of every bundled component, through
`scripts/bundle-helper-runtime.sh`. The helper points `PYTHONHOME` at the
bundled framework and ignores the user's Python environment. The app sends
the samples with each decode request, so sessions opened from files decode
too. Only decoders with `logic` input are offered.

## Consequences

- About 100 protocols with their options work without anything installed.
- The helper grows by about 40 MB, most of it Python; every binary in it
  must be signed with the hardened runtime for notarization
  (`docs/RELEASE.md`).
- A Homebrew Python upgrade changes the bundled version at the next build;
  the script derives the version from what libsigrokdecode links.
- Decoders stacked on another decoder's output are not offered yet.
- Each decode copies the capture across XPC once (2 bytes per sample for
  up to 16 channels); the result is capped at 500,000 annotations.
