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

xcodegen generate --quiet --spec App/project.yml
did+=("project regenerated")

echo "update: ${(j:, :)did}. Press Run in Xcode."
