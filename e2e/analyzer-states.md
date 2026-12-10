# Analyzer states

Covers `docs/SPEC.md` §"Analyzer connection and preparation" and §"Diagnostics".

## Setup

Demo build, fresh launch. Scenarios are switched in the Inspector ▸ Demo ▸ Scenario picker.

## Steps

1. Launch with scenario *Ready Device*. **Expect:** status "Ready to capture"; empty state "Analyzer ready" with a Capture button.
2. Scenario *No Device*, then ⌘R. **Expect:** status "No analyzer connected"; empty state offers Reconnect and Open Session.
3. Scenario *Needs Firmware*, ⌘R. **Expect:** status passes "Analyzer restarting" and ends at "Ready to capture".
4. Scenario *Firmware Upload Failure*, ⌘R. **Expect:** alert "Analyzer needs attention" with primary button Reconnect, plus Not Now and Copy Details. Capture is not offered while the error stands.
5. Press Reconnect in the alert after switching to *Ready Device*. **Expect:** ready again, no alert.
6. Scenario *Re-enumeration Timeout*, ⌘R. **Expect:** recoverable error with Reconnect.
7. Help ▸ Copy Diagnostics. **Expect:** clipboard holds the state timeline, helper status and firmware search paths.

## Hardware (blocked without an analyzer)

- Plug in a bare FX2 board: firmware upload, re-enumeration, ready.
- Unplug and replug while ready: status follows; Reconnect recovers.
