#!/bin/bash
set -euo pipefail
app="$1"
RUNNER_TEMP="${RUNNER_TEMP:-$PWD/out}"
id=$(xcrun simctl list devices available -j | python3 -c '
import sys,json
d=json.load(sys.stdin)["devices"]
runtimes=sorted((k for k in d if "iOS-" in k and d[k]),key=lambda k: tuple(map(int,k.split("iOS-")[-1].split("-"))),reverse=True)
print(next(i["udid"] for runtime in runtimes for n in ("iPhone 17","iPhone 17 Pro","iPhone 16","iPhone 16 Pro","iPhone 16e") for i in d[runtime] if i["name"]==n and i["isAvailable"]))')
echo "Booting simulator $id"
xcrun simctl boot "$id"
xcrun simctl bootstatus "$id" -b
xcrun simctl install "$id" "$app"
bundle=org.studyatlas.mobile
folder=$(xcrun simctl get_app_container "$id" "$bundle" data)
export SIMCTL_CHILD_ATLAS_SCREEN=proof
xcrun simctl launch "$id" "$bundle" -AppleLanguages "(zh-Hans)" -AppleLocale zh_CN
ok=0
for ((i=0;i<80;i++)); do
  if [ -s "$folder/Documents/proof.txt" ]; then
    cat "$folder/Documents/proof.txt"
    echo ""
    if grep -q '^PASS' "$folder/Documents/proof.txt"; then ok=1; fi
    break
  fi
  sleep 1
done
mkdir -p out/previews
for route in signin home college projects detail apply courses stats admissions rank compare selected records tools student night large nightDetail; do
  export SIMCTL_CHILD_ATLAS_SCREEN="$route"
  xcrun simctl launch --terminate-running-process "$id" "$bundle" -AppleLanguages "(zh-Hans)" -AppleLocale zh_CN
  sleep 2.4
  xcrun simctl io "$id" screenshot --type=png "$RUNNER_TEMP/$route.png"
  sips -s format jpeg -s formatOptions 92 -Z 1840 "$RUNNER_TEMP/$route.png" --out "out/previews/$route.jpg" >/dev/null
done
if [ "$ok" != 1 ]; then
  echo "FAIL: no successful PDF receipt from the simulator."
  find "$HOME/Library/Logs/DiagnosticReports" -iname 'Atlas*.ips' -type f -exec head -c 1700 {} \; || true
  exit 1
fi
echo "PASS simulator scenes"
