# 0011 – Updates come from a signed Sparkle feed and a Homebrew tap

- Status: accepted
- Date: 2026-12-10

## Context

LogicFlow is distributed outside the App Store as a notarized DMG on
GitHub (ADR 0007). Users of 1.0 learn about a new version only by looking.
Mac developers, the audience, often install tools with Homebrew.

Alternatives considered:

- A "new version available" check against the GitHub API: tells, but
  leaves download, replacement and quarantine to the user, and gives the
  sandboxed app network access for it.
- The official Homebrew cask repository: needs a notable project and
  stars; a tap works today and can move there later.
- Keeping the EdDSA private key in a password manager or CI secret: the
  maintainer chose the login keychain only; whoever loses that Mac loses
  the ability to sign updates, and a new key means 1.1-era apps no longer
  accept updates.

## Decision

We embed Sparkle 2 (MIT, Swift package) in the app. The release
procedure signs every Sparkle helper with Developer ID and writes
`appcast.xml`, signed with the EdDSA key kept in the maintainer's login
keychain (account `logicflow`), and attaches it to the GitHub release; the
app reads `releases/latest/download/appcast.xml`. The sandboxed app talks
to Sparkle's installer and downloader services, so it keeps no network
entitlement of its own. The updater runs only in Release builds.

A tap repository, `maxnowack/homebrew-tap`, holds `Casks/logicflow.rb`;
`scripts/update-homebrew-cask.sh` points it at each release. The cask
declares `auto_updates`, so Homebrew leaves updates to Sparkle.

## Consequences

- Each release now has three assets: the DMG, its SHA-256 and the appcast,
  and one more step: the cask update.
- The build number (`CURRENT_PROJECT_VERSION`) must grow with every
  release; Sparkle compares it.
- The public key is in `LogicFlow/LogicFlow-Info.plist`; replacing the
  key needs a release signed with both, which Sparkle supports.
- Sparkle's license text ships in the app's resources.
- 1.0 has no updater: its users update once by hand.
