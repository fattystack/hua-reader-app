#!/bin/zsh
# Builds DexVM.xcframework (ios-arm64 + ios-arm64-simulator) from dexvm-ffi. Spike script.
# Needs rustup with targets aarch64-apple-ios and aarch64-apple-ios-sim.
set -euo pipefail
cd "${0:A:h}/dexvm-ffi"
export IPHONEOS_DEPLOYMENT_TARGET=17.0
for t in aarch64-apple-ios aarch64-apple-ios-sim; do cargo build --release --locked --target $t; done
rm -rf ../DexVM.xcframework
xcodebuild -create-xcframework \
  -library target/aarch64-apple-ios/release/libdexvm_ffi.a -headers include \
  -library target/aarch64-apple-ios-sim/release/libdexvm_ffi.a -headers include \
  -output ../DexVM.xcframework
du -sh ../DexVM.xcframework
