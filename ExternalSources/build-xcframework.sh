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
rustup target add aarch64-apple-ios aarch64-apple-ios-sim >/dev/null
cd "$HERE/dexvm-ffi"

# dexvm is built from a checkout of the pinned rev with our shim patch applied (Cargo.toml [patch] -> target/dexvm).
# Edit target/dexvm, then refresh the patch with: git -C target/dexvm add -A && git -C target/dexvm diff --cached > ../dexvm-shims.patch
REV=38d3438d7e36b5c2c17414029fd36b2d717eefcb
if [[ ! -d target/dexvm/.git ]]; then
  mkdir -p target && git clone -q https://github.com/tachibana-shin/dexvm target/dexvm
  git -C target/dexvm checkout -q --detach $REV
  git -C target/dexvm apply "$HERE/dexvm-shims.patch"
fi
[[ "$(git -C target/dexvm rev-parse HEAD)" == $REV ]] || { echo "target/dexvm is not at $REV"; exit 1; }
export IPHONEOS_DEPLOYMENT_TARGET=17.0
for t in aarch64-apple-ios aarch64-apple-ios-sim; do cargo build --release --locked --target $t; done
rm -rf "$OUT/DexVM.xcframework"
xcodebuild -create-xcframework \
  -library target/aarch64-apple-ios/release/libdexvm_ffi.a -headers include \
  -library target/aarch64-apple-ios-sim/release/libdexvm_ffi.a -headers include \
  -output "$OUT/DexVM.xcframework"
du -sh "$OUT/DexVM.xcframework"
