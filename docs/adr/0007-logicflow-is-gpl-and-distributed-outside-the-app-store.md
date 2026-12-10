# 0007 – LogicFlow is GPL-3.0-or-later and distributed outside the Mac App Store

- Status: accepted
- Date: 2026-12-10

## Context

LogicFlow ships `libsigrok` (GPL-3.0-or-later with GPL-2.0/LGPL parts) in
its helper and is about to ship `libsigrokdecode` (GPL-3.0-or-later) for
protocol decoding (ADR 0003). The fx2lafw firmware is GPL-2.0-or-later.
Distributing an app that bundles and loads GPL code makes the app's
distribution subject to the GPL.

Alternatives considered:

- **Mac App Store** — rejected: the App Store's terms of use add
  restrictions the GPL forbids; shipping libsigrok there would need the
  consent of every sigrok copyright holder. Technically the sandbox would
  allow USB access (`com.apple.security.device.usb`), so licensing is the
  only blocker.
- **Replace sigrok to reach the App Store** — rejected for now: an own FX2
  driver, a redistributable firmware and own protocol decoders are a much
  larger project than the product needs to be useful, and they would give
  up sigrok's 100+ decoders.
- **A proprietary license for LogicFlow itself** — rejected: incompatible
  with bundling GPL libraries.

## Decision

LogicFlow is licensed under the GNU General Public License, version 3 or
later (`LICENSE`). It is distributed outside the Mac App Store as a
Developer ID-signed, notarized app, with its source on GitHub. We use
libsigrokdecode for protocol decoding.

## Consequences

- Every release makes the corresponding source available (the tagged
  commit on GitHub) and includes the license texts of the bundled
  libraries (`docs/RELEASE.md`).
- A new dependency must be GPL-3.0-compatible (`AGENTS.md`
  §"Dependencies and licenses").
- Updates are delivered by our own channel (DMG, Homebrew cask, later an
  updater), not by the App Store.
- Revisiting the App Store means replacing every GPL component first; that
  is a new ADR.
