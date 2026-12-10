# Release

This document owns how each unit is versioned, released and rolled back,
and the release checklist. It describes the procedure; the rules it
satisfies are in `docs/ARCHITECTURE_PRINCIPLES.md` §"Release and
versioning". A release is performed by following this document, and a step
it lacks is added in the release that needed it.

Releases are distributed outside the Mac App Store as Developer ID-signed,
notarized DMGs attached to a GitHub release (ADR 0007). The first was
1.0.0 on 2026-12-10.

## Versioning

- The app exposes to users: the session file format, the CSV and RAW
  export formats and the keyboard shortcuts. A change that makes an older
  session file unreadable or changes an export column is breaking.
- The app–helper XPC contract is internal (both ship in one bundle) but
  is kept additive (`AGENTS.md` §"The app–helper contract").
- The version is `MARKETING_VERSION` in `LogicFlow.xcodeproj` (every
  target), currently `1.1.0`, bumped by hand: major for a breaking
  user-facing format change, minor for features, patch for fixes. The
  build number is `CURRENT_PROJECT_VERSION`, raised by one with every
  release: Sparkle offers an update only for a higher build number.

## Review

Single-person project: the maintainer reviews every change before it lands
on `main`, checking the plan's Definitions of Done, the living documents
and the ADRs against the diff. An agent's change is reviewed through its
summary and diff before it is pushed.

## Release procedure

Once per Mac: a **Developer ID Application** certificate of team
`95ZC649QPM` in the login keychain, `brew install libsigrok
libsigrokdecode`, and an App Store Connect API key for notarization. The
maintainer's releases use the Admin key `WS7R9337FC` of issuer
`a667ee65-1a94-4b6c-a59f-9b56a5f36f21`, whose `.p8` is the login
keychain's generic password `outloud-app-store-connect-key` (shared with
Outloud); the IDs are no secrets, the key stays in the keychain. The
Sparkle EdDSA key is the login keychain item of account `logicflow`
(created by Sparkle's `generate_keys --account logicflow`); it exists only
there (ADR 0011). `gh` signed in with push rights to `maxnowack/LogicFlow`
and `maxnowack/homebrew-tap`.

1. Bump `MARKETING_VERSION` (and `CURRENT_PROJECT_VERSION`) and commit.
2. Run, holding the machine's build lock:
   `ASC_KEY_ID=WS7R9337FC ASC_ISSUER_ID=a667ee65-1a94-4b6c-a59f-9b56a5f36f21 ASC_KEY_KEYCHAIN_ITEM=outloud-app-store-connect-key scripts/release.sh <output dir>`.
   It builds the Release configuration signed with Developer ID and the
   hardened runtime (the helper's bundled libraries, Python, firmware and
   decoders included, `scripts/bundle-helper-runtime.sh`; Sparkle's
   helpers re-signed), packs `LogicFlow-<version>.dmg`, signs, notarizes
   and staples it, checks it with Gatekeeper, writes its SHA-256 next to it
   and writes the signed Sparkle feed `appcast.xml`.
3. Tag the release commit `v<version>`, push the branch and the tag.
4. `gh release create v<version> <dmg> <dmg>.sha256 <out>/appcast.xml
   --title "LogicFlow <version>" --notes-file <notes>`; the notes say what
   changed and what is not verified on hardware. Installed apps find the
   update through the appcast of the latest release.
5. `scripts/update-homebrew-cask.sh <version> <dmg>.sha256` points
   `brew install --cask maxnowack/tap/logicflow` at the new DMG.

## Rollback procedure

Mark the faulty GitHub release as a pre-release (or delete its DMG) so
the previous release is "Latest" again, and say why in its notes; the
appcast of the previous release is then the one apps read, so no further
installs of the faulty version happen (installed copies stay until the
fix ships). Point the cask back with `scripts/update-homebrew-cask.sh`. Session
files stay readable by the previous version as long as format changes are
additive. A fix ships as a new patch version; a tag is never moved.

## Release checklist

1. Every end-to-end test plan in `e2e/` executed, outcomes recorded; the
   hardware-blocked items executed on a real FX2 analyzer.
2. The changelog written or generated, and read.
3. The version bumped per the rules above.
4. The rollback procedure confirmed to apply to this release.
5. A session file saved by the previous release opens in this one.
6. GPL duties met (ADR 0007): the release is tagged and the tagged source
   is public; the license texts of every bundled library, runtime and
   firmware are in the app bundle.
