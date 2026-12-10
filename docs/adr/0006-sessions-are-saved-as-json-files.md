# 0006 – Sessions are saved as JSON `.logicflowsession` files

- Status: accepted
- Date: 2026-12-10 (recorded retroactively)

## Context

A capture has to be saved and reopened with its samples, channel names,
cursors and decoder events. Alternatives considered:

- **sigrok's `.sr` format** — rejected for now: it would need libsigrok's
  output module in the app process or a round trip through the helper,
  and it cannot hold LogicFlow's cursors and annotations.
- **A document package (directory bundle) with binary samples** — deferred:
  smaller and faster for large captures, but more code than the first
  version needs.

## Decision

We encode `CaptureSession` as JSON with the extension `.logicflowsession`
(a UTType conforming to `public.json`). Only `SessionDocumentStore` reads
and writes it, and the format changes additively.

## Consequences

- Large captures make large, slow-to-parse files; this is a known
  limitation (`docs/SPEC.md`).
- Moving to a package format later is a new ADR with a migration that
  still opens old files.
