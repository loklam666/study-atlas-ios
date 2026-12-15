#!/bin/bash
# Unsigned iPhone executable. No login configuration or real catalog is included.
set -euo pipefail
cd "$(dirname "$0")/.."
base="$PWD"
work="${RUNNER_TEMP:-$base/.build}"
mkdir -p "$work/build" "$base/out"
python3 Build/project.py --verify
plutil -lint Atlas.xcodeproj/project.pbxproj
plutil -lint Support/Info.plist
plutil -lint Support/PrivacyInfo.xcprivacy
sdk="${1:-device}"
if [ "$sdk" = device ]; then
  platform=iphoneos
  flags=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= ARCHS=arm64)
  config=Release
else
  platform=iphonesimulator
  flags=(CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- "ARCHS=$(uname -m)" SWIFT_ACTIVE_COMPILATION_CONDITIONS=ATLAS_PREVIEW)
  config=Debug
fi
log="$work/$platform.log"
if ! xcodebuild -quiet -project Atlas.xcodeproj -target Atlas -sdk "$platform" -configuration "$config" \
       "OBJROOT=$work/build/obj" "SYMROOT=$work/build/bin" "${flags[@]}" build >"$log" 2>&1; then
  grep -E 'error:|warning:|failure|failed:|Error' "$log" | head -80 || true
  tail -18 "$log" | cut -c1-340
  exit 1
fi
grep 'warning:' "$log" | head -18 || true
app="$work/build/bin/$config-$platform/Atlas.app"
test -x "$app/Atlas"
file "$app/Atlas"
xcrun vtool -show-build "$app/Atlas"
if [ "$platform" = iphoneos ]; then
  test ! -e "$app/catalog.sqlite"
  test ! -e "$app/config.json"
  test ! -e "$app/embedded.mobileprovision"
  test ! -d "$app/_CodeSignature"
  python3 - "$app" <<'PY'
import zipfile,sys,hashlib,plistlib
from pathlib import Path
a=Path(sys.argv[1])
info=plistlib.loads((a/'Info.plist').read_bytes())
assert info['CFBundleExecutable']=='Atlas' and info['CFBundleSupportedPlatforms']==['iPhoneOS']
assert b'ATLAS_SCREEN' not in (a/'Atlas').read_bytes()
with zipfile.ZipFile('out/AtlasDevice.zip','w',zipfile.ZIP_DEFLATED,compresslevel=6) as z:
    for f in sorted(a.rglob('*')):
        if f.is_file():
            assert not f.is_symlink()
            z.write(f,'Payload/Atlas.app/'+f.relative_to(a).as_posix())
print('DEVICE SHA256',hashlib.sha256(Path('out/AtlasDevice.zip').read_bytes()).hexdigest())
PY
else
  python3 Build/catalog.py "$app/catalog.sqlite"
  codesign --force --sign - "$app"
  bash Build/simulate.sh "$app"
fi
