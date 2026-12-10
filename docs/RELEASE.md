# Release

This document owns how each unit is versioned, released and rolled back,
and the release checklist. It describes the procedure; the rules it
satisfies are in `docs/ARCHITECTURE_PRINCIPLES.md` §"Release and
versioning". A release is performed by following this document, and a step
it lacks is added in the release that needed it.

LogicFlow has not been released yet. There is no signed, notarized build
and no download; users build from source (`README.md`).

## Versioning

- The app exposes to users: the session file format, the CSV and RAW
  export formats and the keyboard shortcuts. A change that makes an older
  session file unreadable or changes an export column is breaking.
- The app–helper XPC contract is internal (both ship in one bundle) but
  is kept additive (`AGENTS.md` §"The app–helper contract").
- The version is `MARKETING_VERSION` in `LogicFlow.xcodeproj`, currently
  `1.0`, bumped by hand: major for a breaking user-facing format change,
  minor for features, patch for fixes. The build number is
  `CURRENT_PROJECT_VERSION`.

## Review

Single-person project: the maintainer reviews every change before it lands
on `main`, checking the plan's Definitions of Done, the living documents
and the ADRs against the diff. An agent's change is reviewed through its
summary and diff before it is pushed.

## Release procedure

*(To be written with the first release. It needs: a Developer ID signing
identity, notarization, signing of the bundled libsigrok dylibs, a
distribution channel, and the real fx2lafw firmware bundled with its
license.)*

## Rollback procedure

*(To be written with the first release: re-publishing the previous build.
Session files stay readable by the previous version as long as format
changes are additive.)*

## Release checklist

1. Every end-to-end test plan in `e2e/` executed, outcomes recorded; the
   hardware-blocked items executed on a real FX2 analyzer.
2. The dossier verification pass done, `Last verified` lines updated —
   where the dossier is maintained (`docs/adr/0001-technical-dossier.md`).
3. The changelog written or generated, and read.
4. The version bumped per the rules above.
5. The rollback procedure confirmed to apply to this release.
6. A session file saved by the previous release opens in this one.
