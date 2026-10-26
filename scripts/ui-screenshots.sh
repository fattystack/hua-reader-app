#!/bin/bash
# Runs the ReaderUITests UI tests and exports every screenshot attachment as <name>.png.
#
# Usage: scripts/ui-screenshots.sh [UDID] [OUTDIR] [extra xcodebuild args, e.g. -only-testing:ReaderUITests/SmokeTests]
# UDID defaults to the first available iPhone simulator, OUTDIR to build/ui-screenshots.
# Use your own simulator when several agents share the Mac: xcrun simctl create my-sim <type> <runtime>
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
udid="${1:-}"
out="${2:-$root/build/ui-screenshots}"
[ $# -gt 2 ] && extra=("${@:3}") || extra=()

if [ -z "$udid" ]; then
  udid="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
for runtime, devices in sorted(json.load(sys.stdin)["devices"].items(), reverse=True):
    for d in devices:
        if "iOS" in runtime and d["name"].startswith("iPhone"):
            print(d["udid"]); sys.exit()
sys.exit("No available iPhone simulator")')"
fi

mkdir -p "$out"
out="$(cd "$out" && pwd)"
bundle="$root/build/ui-tests.xcresult"
rm -rf "$bundle" "$root/build/attachments"

(cd "$root" && xcodegen generate --spec App/project.yml >/dev/null)

status=0
xcodebuild test \
  -project "$root/App/Reader.xcodeproj" \
  -scheme Reader \
  -destination "id=$udid" \
  -derivedDataPath "$root/build/DerivedData" \
  -resultBundlePath "$bundle" \
  -only-testing:ReaderUITests \
  ${extra[@]+"${extra[@]}"} \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  || status=$?

# Export even when tests failed: the failure screenshots are useful.
if [ -d "$bundle" ]; then
  xcrun xcresulttool export attachments --path "$bundle" --output-path "$root/build/attachments"
  python3 - "$root/build/attachments" "$out" <<'PY'
import json, os, shutil, sys
src, dst = sys.argv[1:3]
seen = set()
for test in json.load(open(os.path.join(src, "manifest.json"))):
    for att in test.get("attachments", []):
        name = att.get("suggestedHumanReadableName", "")
        # Xcode appends "_<index>_<UUID>.<ext>" to the name given in the test.
        stem, ext = os.path.splitext(name)
        parts = stem.rsplit("_", 2)
        base = parts[0] if len(parts) == 3 and len(parts[2]) == 36 else stem
        if ext.lower() != ".png" or base in seen:
            continue
        seen.add(base)
        shutil.copy(os.path.join(src, att["exportedFileName"]), os.path.join(dst, base + ".png"))
        print(base + ".png")
PY
fi
echo "Screenshots: $out"
exit $status
