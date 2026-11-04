#!/bin/zsh
# Builds DexVM.xcframework (ios-arm64 + ios-arm64-simulator) from dexvm-ffi. Safe to re-run.
# Usage: build-xcframework.sh [output-dir]   (default: this folder)
# Needs rustup; the two iOS targets are added if missing. Launchd runners lack ~/.cargo/bin on PATH, so it is added here.
set -euo pipefail
export PATH="$HOME/.cargo/bin:/opt/homebrew/opt/rustup/bin:/opt/homebrew/bin:$PATH"
HERE=${0:A:h}
OUT=${1:-$HERE}
mkdir -p "$OUT"
OUT=${OUT:A}
# A local mirror path in DEXVM_GIT_URL is relative to where this was run, so resolve it before the cd below.
if [[ -n ${DEXVM_GIT_URL:-} && -d $DEXVM_GIT_URL ]]; then DEXVM_GIT_URL=${DEXVM_GIT_URL:A}; fi
rustup target add aarch64-apple-ios aarch64-apple-ios-sim >/dev/null
cd "$HERE/dexvm-ffi"

# dexvm is built from a checkout of the pinned rev with our shim patch applied as one local commit on top
# (Cargo.toml [patch] -> target/dexvm). The commit's subject carries the patch's hash, so a patch that changed
# since it was applied (a pull, a branch switch) is re-applied on a clean checkout, while edits made on top of
# the current patch are kept and built.
# Edit target/dexvm, then refresh the patch with:
#   git -C target/dexvm add -A && git -C target/dexvm diff --cached $REV > ../dexvm-shims.patch
REV=38d3438d7e36b5c2c17414029fd36b2d717eefcb
PATCH="$HERE/dexvm-shims.patch"
want=$(shasum -a 256 "$PATCH" | cut -c1-16)
# Where REV is fetched from, in order. Upstream (tachibana-shin/dexvm) stopped answering in November 2026: its GitHub
# account is gone, and git asks for credentials instead. REV, which is also the crates.io 0.2.1 release, is still
# served by these forks. Only REV itself is fetched, by its hash, so a mirror cannot substitute other code.
# DEXVM_GIT_URL tries another remote first, such as a fork you control or a local mirror (a path may be relative).
sources=(${DEXVM_GIT_URL:+$DEXVM_GIT_URL} https://github.com/DermonCode/dexvm https://github.com/Volkor3-16/dexvm https://github.com/tachibana-shin/dexvm)
if [[ ! -d target/dexvm/.git ]]; then
  rm -rf target/dexvm.fetch && mkdir -p target && git init -q target/dexvm.fetch
  failures=()
  for url in $sources; do
    # GIT_TERMINAL_PROMPT=0: a repository GitHub no longer serves anonymously fails at once instead of prompting.
    if out=$(GIT_TERMINAL_PROMPT=0 git -C target/dexvm.fetch fetch -q --depth=1 -- "$url" $REV 2>&1); then
      git -C target/dexvm.fetch -c advice.detachedHead=false checkout -q $REV
      rm -rf target/dexvm && mv target/dexvm.fetch target/dexvm
      echo "dexvm $REV fetched from $url" >&2
      break
    fi
    lines=(${(f)out})
    reason=${${(@M)lines:#fatal:*}[1]}
    [[ -n $reason ]] || reason=${lines[-1]:-no output}
    failures+=("  $url: $reason")
    echo "dexvm: $url did not serve $REV ($reason); trying the next source" >&2
  done
  if [[ ! -d target/dexvm/.git ]]; then
    rm -rf target/dexvm.fetch
    {
      echo "error: could not fetch dexvm at $REV, which the source engine is built from."
      printf '%s\n' $failures
      echo "None of the sources above served that commit. To fix it, set DEXVM_GIT_URL to any git remote that has it"
      echo "(a fork you control is best) and run this again, or add that remote to 'sources' in $0."
    } >&2
    exit 1
  fi
fi
(
  cd target/dexvm
  [[ "$(git log -1 --format=%s)" == "shims $want" ]] && exit 0
  git add -A
  if [[ "$(git diff --cached $REV | shasum -a 256 | cut -c1-16)" != $want ]]; then
    # The tree is neither the current patch nor a fresh refresh of it. Only an untouched clone is reset.
    if [[ "$(git rev-parse HEAD)" != $REV && -n "$(git status --porcelain)" ]]; then
      echo "target/dexvm has edits on top of an older dexvm-shims.patch: refresh the patch (see above) or discard them"
      exit 1
    fi
    git reset -q --hard $REV && git clean -qfd
    git apply "$PATCH"
    git add -A
  fi
  git reset -q --soft $REV
  git -c user.name=shims -c user.email=shims@invalid commit -qm "shims $want"
)
[[ "$(git -C target/dexvm rev-parse HEAD^)" == $REV ]] || { echo "target/dexvm is not at $REV"; exit 1; }
export IPHONEOS_DEPLOYMENT_TARGET=17.0
for t in aarch64-apple-ios aarch64-apple-ios-sim; do cargo build --release --locked --target $t; done
rm -rf "$OUT/DexVM.xcframework"
xcodebuild -create-xcframework \
  -library target/aarch64-apple-ios/release/libdexvm_ffi.a -headers include \
  -library target/aarch64-apple-ios-sim/release/libdexvm_ffi.a -headers include \
  -output "$OUT/DexVM.xcframework"
# scripts/update.sh and the Reader pre-build check compare this with cache-key.sh to spot a stale engine.
"$HERE/cache-key.sh" > "$OUT/DexVM.xcframework/.cache-key"
du -sh "$OUT/DexVM.xcframework"
