#!/usr/bin/env bash
# Prepare a GitHub-hosted macOS (Apple silicon) runner for a Chromium iOS build:
# GNU tools (the shared CI scripts use GNU touch/timeout/sha256sum and bash 4+),
# the newest Xcode, and as much free disk as possible.
set -uo pipefail
echo "::group::Before"; df -h / "$HOME" 2>/dev/null; sw_vers; sysctl -n hw.ncpu hw.memsize; echo "::endgroup::"

brew install coreutils bash >/dev/null 2>&1 || true
BREW_PREFIX="$(brew --prefix)"
{ echo "$BREW_PREFIX/opt/coreutils/libexec/gnubin"; echo "$BREW_PREFIX/bin"; } >> "$GITHUB_PATH"

# Use the default (newest) Xcode and delete the others (~10-15 GB each).
DEFAULT_XCODE="$(xcode-select -p | sed 's|/Contents/Developer||')"
DEFAULT_XCODE="$(cd "$DEFAULT_XCODE" && pwd -P)"
echo "Using $DEFAULT_XCODE"
for x in /Applications/Xcode*.app; do
  [[ "$(cd "$x" && pwd -P)" == "$DEFAULT_XCODE" ]] && continue
  [[ -L "$x" ]] && continue
  sudo rm -rf "$x" &
done
# Other big preinstalled things Chromium does not use.
sudo rm -rf /Users/runner/Library/Android /usr/local/share/dotnet "$HOME/.dotnet" \
  /Users/runner/hostedtoolcache /usr/local/lib/node_modules /usr/local/share/powershell \
  "$HOME/.ghcup" "$HOME/.rustup" "$HOME/.cargo" &
wait
# Keep only the newest iOS simulator runtime (others are several GB each).
xcrun simctl runtime list 2>/dev/null | head -20 || true

echo "::group::After"; df -h / "$HOME" 2>/dev/null; echo "::endgroup::"
