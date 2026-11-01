#!/bin/zsh
# One command after a merge: pull, rebuild the engine only when its inputs changed, regenerate the Xcode project.
# Usage: scripts/update.sh [--no-pull]   (--no-pull is what the post-merge hook uses)
set -euo pipefail
cd "${0:A:h}/.."
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

did=()
if [[ ${1:-} == --no-pull ]]; then
  did+=(merged)
else
  before=$(git rev-parse HEAD)
  git pull -q --ff-only
  n=$(git rev-list --count "$before..HEAD")
  did+=("pulled $n commit$([[ $n == 1 ]] || echo s)")
fi

want=$(ExternalSources/cache-key.sh)
have=$(cat ExternalSources/DexVM.xcframework/.cache-key 2>/dev/null || true)
if [[ $want == "$have" ]]; then
  did+=("engine unchanged ($want)")
else
  # build-xcframework.sh re-applies dexvm-shims.patch itself when it changed and writes .cache-key.
  ExternalSources/build-xcframework.sh >/dev/null
  did+=("engine rebuilt (${have:-none} -> $want)")
fi

# Xcode writes the Team picked in Signing & Capabilities into the generated project, which xcodegen is about to replace.
# Keep it in App/Local.xcconfig (not committed), where App/Signing.xcconfig reads it from.
project=App/Reader.xcodeproj/project.pbxproj
local_config=App/Local.xcconfig
picked=$(grep -oE 'DEVELOPMENT_TEAM = [A-Z0-9]+;' "$project" 2>/dev/null | head -1 | sed -E 's/.* = ([A-Z0-9]+);/\1/' || true)
kept=$(sed -nE 's/^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*([A-Za-z0-9]+).*/\1/p' "$local_config" 2>/dev/null | tail -1 || true)
if [[ -n $picked && $picked != "$kept" ]]; then
  {
    if [[ -f $local_config ]]; then
      grep -vE '^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=' "$local_config" || true
    else
      echo "// Your signing team, kept by scripts/update.sh. Not committed."
    fi
    echo "DEVELOPMENT_TEAM = $picked"
  } > "$local_config.tmp"
  mv "$local_config.tmp" "$local_config"
  kept=$picked
  did+=("team $picked saved")
fi

xcodegen generate --quiet --spec App/project.yml
did+=("project regenerated")
[[ -n $kept ]] || did+=("no signing team yet: pick one in Xcode once and the next update keeps it")

echo "update: ${(j:, :)did}. Press Run in Xcode."
