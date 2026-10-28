#!/bin/zsh
# Prints the cache key for DexVM.xcframework: a hash of everything the build depends on
# (the script holds the dexvm pin).
set -euo pipefail
cd "${0:A:h}"
{ cat build-xcframework.sh dexvm-shims.patch dexvm-ffi/Cargo.toml dexvm-ffi/Cargo.lock dexvm-ffi/include/* dexvm-ffi/src/*; } | shasum -a 256 | cut -c1-16
