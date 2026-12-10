# Architecture Decision Records (ADR)

Architecture decisions are recorded here. The binding rule for when an ADR
must be written is in `AGENTS.md` §"Plan and ADR rules".

## Format

One file per decision, numbered consecutively:
`NNNN-short-kebab-case-title.md`. Language is English. Every ADR contains
exactly these sections:

```markdown
# NNNN – Title of the decision

- Status: accepted | superseded by [NNNN](NNNN-….md)
- Date: YYYY-MM-DD

## Context

What problem was at hand, which forces/alternatives existed. Name rejected
alternatives with the reason for rejection.

## Decision

What was decided, in full sentences and active voice ("We use …").

## Consequences

What follows — positives, negatives, new duties, affected modules.
```

The title is a sentence that states the decision, not a topic: "The socket
is the app's transport", not "Transport". A reader of the index should be
able to tell what was decided without opening the file.

## Rules

- An accepted ADR is not rewritten. A revised decision gets a new ADR; the
  old one gets the status "superseded by" with a link.
- ADRs record the decision and its rationale, not the implementation —
  implementation detail belongs in the corresponding plan under `plans/`.
- Where a decision was set by a *measurement* — a limit, a floor, a threshold
  — the ADR records the measurement and its date, so a later reader can tell
  whether the reason still holds.
- A number collision after a rebase is resolved in the commit that created
  the file, with every reference rewritten repo-wide (`docs/COMMITS.md`).

## Index

- [0001 – LogicFlow does not maintain a technical dossier](0001-no-technical-dossier.md)
- [0002 – LogicFlow is a native SwiftUI and AppKit app for macOS](0002-logicflow-is-a-native-swiftui-and-appkit-mac-app.md)
- [0003 – Device access runs in an embedded XPC helper that loads libsigrok at runtime](0003-device-access-runs-in-an-xpc-helper-that-loads-libsigrok.md)
- [0004 – LogicFlow supports one device family: FX2 analyzers running fx2lafw](0004-logicflow-supports-one-device-family.md)
- [0005 – Zoomed-out waveforms are drawn from an exact transition index](0005-waveforms-are-drawn-from-an-exact-transition-index.md)
- [0006 – Sessions are saved as JSON `.logicflowsession` files](0006-sessions-are-saved-as-json-files.md)
- [0007 – LogicFlow is GPL-3.0-or-later and distributed outside the Mac App Store](0007-logicflow-is-gpl-and-distributed-outside-the-app-store.md)
- [0008 – Protocol decoding runs libsigrokdecode with a bundled Python in the helper](0008-protocol-decoding-runs-libsigrokdecode-with-a-bundled-python-in-the-helper.md)
- [0009 – Decoding while capturing streams samples to an open helper session](0009-decoding-while-capturing-streams-samples-to-an-open-helper-session.md)
- [0010 – Finder previews read session files in Quick Look extensions of their own](0010-finder-previews-read-session-files-in-quick-look-extensions.md)
- [0011 – Updates come from a signed Sparkle feed and a Homebrew tap](0011-updates-come-from-a-signed-sparkle-feed-and-a-homebrew-tap.md)
