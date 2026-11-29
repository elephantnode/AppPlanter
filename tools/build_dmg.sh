#!/bin/bash
# 背景と Finder のレイアウトを毎回生成する。署名・公証は呼び出し元の release.sh が行う。
set -euo pipefail
repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "error: $1" >&2; exit 1; }
[[ $# -eq 2 ]] || fail "Usage: tools/build_dmg.sh APP OUTPUT.dmg | --artwork-only OUTPUT_DIRECTORY"
artwork_only=0
if [[ "$1" == --artwork-only ]]; then
    artwork_only=1
    mkdir -p "$2"
    artwork_output="$(cd "$2" && pwd)"
else
    [[ -d "$1/Contents" && -f "$1/Contents/Info.plist" ]] || fail "App bundle not found: $1"
    app_path="$(cd "$1" && pwd)"
    mkdir -p "$(dirname "$2")"
    output_path="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
    [[ "$output_path" == *.dmg ]] || fail "Output must end in .dmg"
    [[ ! -e "$output_path" ]] || fail "Output already exists: $output_path"
fi
work_dir="$(mktemp -d "${TMPDIR:-/tmp}/appplanter-dmg.XXXXXX")"
mount_point="$work_dir/volume"
mounted=0
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
cleanup() {
    local status=$?
    "$lsregister" -u "$work_dir/staging/AppPlanter.app" 2>/dev/null || true
    if (( mounted )); then
        "$lsregister" -u "$mount_point/AppPlanter.app" 2>/dev/null || true
        if ! hdiutil detach "$mount_point" -quiet; then
            echo "error: cannot eject $mount_point; kept temporary files at $work_dir" >&2
            exit 1
        fi
    fi
    rm -rf "$work_dir"
    exit "$status"
}
trap cleanup EXIT

echo "==> Render Digital Greenhouse artwork"
xcrun clang -Wno-deprecated-declarations -c "$repo_dir/tools/dmg/Alias.c" -o "$work_dir/Alias.o"
xcrun swiftc -swift-version 5 -module-cache-path "$work_dir/ModuleCache" \
    -import-objc-header "$repo_dir/tools/dmg/Alias.h" "$work_dir/Alias.o" -framework CoreServices \
    "$repo_dir/tools/dmg/Artwork.swift" "$repo_dir/tools/dmg/FinderStore.swift" \
    "$repo_dir/tools/dmg/main.swift" -o "$work_dir/dmg-tool"
"$work_dir/dmg-tool" artwork "$work_dir/artwork"
tiffutil -cathidpicheck "$work_dir/artwork/background.png" "$work_dir/artwork/background@2x.png" \
    -out "$work_dir/artwork/background.tiff" >/dev/null
if (( artwork_only )); then
    ditto "$work_dir/artwork" "$artwork_output"
    echo "$artwork_output"
    exit 0
fi

echo "==> Assemble writable image"
mkdir -p "$work_dir/staging/.background"
ditto "$app_path" "$work_dir/staging/AppPlanter.app"
ln -s /Applications "$work_dir/staging/Applications"
cp "$work_dir/artwork/background.tiff" "$work_dir/staging/.background/background.tiff"
hdiutil create -volname AppPlanter -fs HFS+ -srcfolder "$work_dir/staging" \
    -format UDRW "$work_dir/writable.dmg" -quiet
mkdir -p "$mount_point"
hdiutil attach "$work_dir/writable.dmg" -mountpoint "$mount_point" -nobrowse -noautoopen -quiet
mounted=1
"$work_dir/dmg-tool" layout "$mount_point"
"$lsregister" -u "$mount_point/AppPlanter.app" 2>/dev/null || true
hdiutil detach "$mount_point" -quiet
mounted=0

echo "==> Compress read-only DMG"
hdiutil convert "$work_dir/writable.dmg" -format UDZO -o "$work_dir/final.dmg" -quiet
hdiutil verify "$work_dir/final.dmg" -quiet
mv "$work_dir/final.dmg" "$output_path"
echo "$output_path"
