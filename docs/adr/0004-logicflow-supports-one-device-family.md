# 0004 – LogicFlow supports one device family: FX2 analyzers running fx2lafw

- Status: accepted
- Date: 2026-12-10 (recorded retroactively)

## Context

sigrok supports hundreds of devices; its frontends therefore show a generic
instrument model (drivers, device instances, configuration keys). The
product's thesis is that a focused app for the most common cheap analyzer —
CY7C68013A boards such as the WeAct Logic Analyzer V1, 8 channels up to
24 MHz — can be far simpler and better than a generic one.

Alternative considered: **a generic sigrok frontend for Mac** — rejected:
every screen would have to handle device capabilities it does not know,
which is exactly the complexity the product removes.

## Decision

We support FX2-based analyzers with the fx2lafw firmware only. Sample rates
(1–24 MHz), the channel count (8) and the firmware handling are product
constants, described in the device profile, not discovered generically.

## Consequences

- The UI uses product vocabulary ("analyzer", "capture") and fixed choices.
- Owners of other sigrok devices are pointed to PulseView (`README.md`).
- Adding a second family is a new decision (ADR), not a configuration.
