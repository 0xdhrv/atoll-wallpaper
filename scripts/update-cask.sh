#!/usr/bin/env bash
# Writes the Homebrew cask for the release in dist/ into a checkout of the
# tap (github.com/0xdhrv/homebrew-tap), so that
#
#   brew install --cask 0xdhrv/tap/atoll
#
# installs it. Run after scripts/release.sh and after the GitHub release
# holding dist/Atoll.dmg is published: the cask points at that download.
#
#   scripts/update-cask.sh [path/to/homebrew-tap]
#
# The version comes from the built app, the checksum from
# dist/Atoll.dmg.sha256. ATOLL_REPO (default 0xdhrv/atoll-wallpaper) is the GitHub
# repository whose releases hold Atoll.dmg.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TAP="${1:-$ROOT/../homebrew-tap}"
REPO="${ATOLL_REPO:-0xdhrv/atoll-wallpaper}"
APP="$ROOT/.build/release/Build/Products/Release/Atoll.app"
DMG="$ROOT/dist/Atoll.dmg"

[ -f "$DMG" ] && [ -f "$DMG.sha256" ] && [ -d "$APP" ] \
  || { echo "error: no release in dist/ (run scripts/release.sh first)" >&2; exit 1; }
[ -d "$TAP" ] || { echo "error: no tap checkout at $TAP (gh repo clone 0xdhrv/homebrew-tap)" >&2; exit 1; }

VERSION="$(defaults read "$APP/Contents/Info" CFBundleShortVersionString)"
SHA="$(cut -d ' ' -f 1 "$DMG.sha256")"
[ "$SHA" = "$(shasum -a 256 "$DMG" | cut -d ' ' -f 1)" ] \
  || { echo "error: $DMG doesn't match $DMG.sha256" >&2; exit 1; }

# The cask must point at the file that was notarized: check the published
# download, when it is reachable, has the same checksum.
URL="https://github.com/$REPO/releases/download/v$VERSION/Atoll.dmg"
if REMOTE="$(curl -fsSL "$URL" 2>/dev/null | shasum -a 256 | cut -d ' ' -f 1)" && [ -n "$REMOTE" ]; then
  [ "$REMOTE" = "$SHA" ] || { echo "error: $URL doesn't match dist/Atoll.dmg" >&2; exit 1; }
else
  echo "warning: couldn't download $URL to check it; publish the release before pushing the cask" >&2
fi

mkdir -p "$TAP/Casks"
cat > "$TAP/Casks/atoll.rb" <<RUBY
cask "atoll" do
  version "$VERSION"
  sha256 "$SHA"

  url "https://github.com/$REPO/releases/download/v#{version}/Atoll.dmg"
  name "Atoll"
  desc "Live wallpaper that grows land around your desktop icons"
  homepage "https://atoll.dhrv.pw/"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "Atoll.app"

  uninstall quit: "app.atoll.Atoll"

  zap trash: [
    "~/Library/Application Support/Atoll",
    "~/Library/Preferences/app.atoll.Atoll.plist",
  ]
end
RUBY

echo "Wrote $TAP/Casks/atoll.rb (Atoll $VERSION)"
echo "Then: cd \"$TAP\" && git add Casks/atoll.rb && git commit -m \"feat(atoll): $VERSION\" && git push"
