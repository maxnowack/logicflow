# 0002 – LogicFlow is a native SwiftUI and AppKit app for macOS

- Status: accepted
- Date: 2026-12-10 (recorded retroactively; the decision predates the first commit)

## Context

sigrok's own frontend, PulseView, runs on macOS through Qt and is the main
reason the product exists: it is hard to install, does not follow Mac
conventions and exposes the generic sigrok model. Alternatives considered:

- **Fork or restyle PulseView (Qt/C++)** — rejected: inherits the
  interaction model and the installation problem the product is meant to
  remove.
- **Electron or another web stack** — rejected: a waveform with tens of
  millions of samples needs native drawing, and the app would still not
  feel like a Mac app.
- **Mac Catalyst** — rejected: no benefit without an iPad target, and
  weaker AppKit integration (menus, inspector, accessibility).

## Decision

We build LogicFlow as a macOS-only app in Swift: SwiftUI for the window,
controls, inspector and sheets; AppKit (`NSView`) for the waveform surface,
where drawing and hit-testing performance matter. The model, service and
view-model layers are also compiled as the SwiftPM package
`LogicFlowCore` so they are tested with `swift test`.

## Consequences

- No Windows or Linux version; that is out of scope.
- The deployment target follows the current macOS (26.4).
- Code must compile in the Xcode targets (Swift 5 mode, main-actor default
  isolation) and in the package (Swift 6 mode) — `AGENTS.md` §"Toolchain".
