#!/bin/zsh
# Builds dist/Nestora.dmg and its SHA-256. Needs Xcode's Swift 6.2 or later. No administrator rights are used.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
[[ "$(uname -m)" == arm64 ]] || { echo "Build this on an Apple Silicon Mac." >&2; exit 1; }

# Source paths are replaced so nothing about the building Mac ends up in the app.
flags=(-c release --arch arm64 -Xswiftc -file-prefix-map -Xswiftc "$root=/nestora" -Xcc "-ffile-prefix-map=$root=/nestora" -Xswiftc -gnone)
swift build $flags --product Nestora
swift build $flags --product nestoractl
bin="$(swift build $flags --show-bin-path)"

app="dist/Nestora.app"
rm -rf dist
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources/Licenses"
cp "$bin/Nestora" "$app/Contents/MacOS/Nestora"
cp "$bin/nestoractl" "$app/Contents/Helpers/nestoractl"
cp Resources/Info.plist "$app/Contents/Info.plist"
printf 'APPL????' > "$app/Contents/PkgInfo"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp LICENSE NOTICE.md "$app/Contents/Resources/Licenses/"
cp README.md "$app/Contents/Resources/README.md"
strip -S -x "$app/Contents/MacOS/Nestora" "$app/Contents/Helpers/nestoractl"
# Only the system's own library folders are searched at run time.
for exe in "$app/Contents/MacOS/Nestora" "$app/Contents/Helpers/nestoractl"; do
  for p in $(otool -l "$exe" | awk '/LC_RPATH/{f=1} f&&/ path /{print $2; f=0}'); do
    [[ "$p" == /usr/lib/swift ]] || install_name_tool -delete_rpath "$p" "$exe" 2>/dev/null
  done
  if otool -L "$exe" | tail -n +2 | awk '{print $1}' | grep -vE '^(/usr/lib/|/System/Library/)'; then echo "A library outside macOS is needed." >&2; exit 1; fi
done
xattr -cr "$app"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --identifier app.nestora.nestoractl "$app/Contents/Helpers/nestoractl"
codesign --force --sign - "$app"
codesign --verify --deep --strict --verbose=2 "$app"

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cp -R "$app" "$stage/"
cp README.md LICENSE NOTICE.md "$stage/"
ln -s /Applications "$stage/Applications"
hdiutil create -volname Nestora -srcfolder "$stage" -fs HFS+ -format UDZO -ov dist/Nestora.dmg
hdiutil verify dist/Nestora.dmg
(cd dist && shasum -a 256 Nestora.dmg | tee Nestora.dmg.sha256)
