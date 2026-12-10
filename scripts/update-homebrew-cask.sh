#!/bin/bash
# Points the Homebrew cask at a released DMG (docs/RELEASE.md §"Release procedure").
#
#   scripts/update-homebrew-cask.sh <version> <path to LogicFlow-<version>.dmg.sha256>
#
# Clones github.com/maxnowack/homebrew-tap, writes Casks/logicflow.rb, commits and pushes.
set -euo pipefail
VERSION="${1:?usage: update-homebrew-cask.sh <version> <sha256 file>}"
SHA="$(cut -d' ' -f1 <"${2:?usage: update-homebrew-cask.sh <version> <sha256 file>}")"
[[ "$SHA" =~ ^[0-9a-f]{64}$ ]] || { echo "error: no SHA-256 in $2" >&2; exit 1; }

WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
gh repo clone maxnowack/homebrew-tap "$WORK/tap" -- --quiet
mkdir -p "$WORK/tap/Casks"
cat >"$WORK/tap/Casks/logicflow.rb" <<CASK
cask "logicflow" do
  version "$VERSION"
  sha256 "$SHA"

  url "https://github.com/maxnowack/LogicFlow/releases/download/v#{version}/LogicFlow-#{version}.dmg"
  name "LogicFlow"
  desc "Logic analyzer for fx2lafw-compatible USB analyzers"
  homepage "https://github.com/maxnowack/LogicFlow"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on macos: ">= :tahoe"

  app "LogicFlow.app"

  zap trash: [
    "~/Library/Application Scripts/de.unsou.LogicFlow*",
    "~/Library/Containers/de.unsou.LogicFlow*",
  ]
end
CASK
cd "$WORK/tap"
git add Casks/logicflow.rb
git commit -q -m "logicflow $VERSION"
git push -q origin HEAD
echo "Cask updated to $VERSION"
