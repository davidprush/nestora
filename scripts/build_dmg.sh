#!/bin/zsh
# Builds Nestora-2.0.0.dmg and its SHA-256. Needs Xcode's Swift 6.2 or later. No administrator rights are used.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
[[ "$(uname -m)" == arm64 ]] || { echo "Build this on an Apple Silicon Mac." >&2; exit 1; }

dist_dir="${DIST_DIR:-dist}"
dmg_name="${DMG_NAME:-Nestora-2.0.0.dmg}"

# Source paths are replaced so nothing about the building Mac ends up in the app.
flags=(-c release -j 2 --arch arm64 -Xswiftc -file-prefix-map -Xswiftc "$root=/nestora" -Xcc "-ffile-prefix-map=$root=/nestora" -Xswiftc -gnone)
swift build "${flags[@]}" --product Nestora
swift build "${flags[@]}" --product nestoractl
bin="$(swift build "${flags[@]}" --show-bin-path)"

app="$dist_dir/Nestora.app"
rm -rf "$dist_dir"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources/LICENSES"
cp "$bin/Nestora" "$app/Contents/MacOS/Nestora"
cp "$bin/nestoractl" "$app/Contents/Helpers/nestoractl"
cp Resources/Info.plist "$app/Contents/Info.plist"
printf 'APPL????' > "$app/Contents/PkgInfo"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp LICENSE "$app/Contents/Resources/LICENSE"
cp NOTICE "$app/Contents/Resources/NOTICE"
cp -R LICENSES/. "$app/Contents/Resources/LICENSES/"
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
cp README.md LICENSE NOTICE "$stage/"
cp -R LICENSES "$stage/"
ln -s /Applications "$stage/Applications"
hdiutil create -volname "Nestora 2.0.0" -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$dist_dir/$dmg_name"
hdiutil verify "$dist_dir/$dmg_name"
(cd "$dist_dir" && shasum -a 256 "$dmg_name" | tee "$dmg_name.sha256")
