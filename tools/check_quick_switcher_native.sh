#!/bin/bash
# 実NSPanelと登録解除を、設定・エディタ起動を隔離したGUIプロセスで確認する。
# macOSのログイン済みGUIセッションが必要。物理キーやSpacesの検証ではない。
set -euo pipefail
repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/appplanter-native.XXXXXX")"
trap 'rm -rf "$check_dir"' EXIT
build_dir="${APPPLANTER_NATIVE_DERIVED_DATA:-$check_dir/build}"
if ! xcodebuild -project "$repo_dir/AppPlanter.xcodeproj" -scheme AppPlanter -configuration Debug \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$build_dir" \
    CODE_SIGNING_ALLOWED=NO build-for-testing > "$check_dir/build.log" 2>&1; then
    tail -n 50 "$check_dir/build.log"
    exit 1
fi
objects=()
for object in "$build_dir"/Build/Intermediates.noindex/AppPlanter.build/Debug/AppPlanter.build/Objects-normal/arm64/*.o; do
    [[ "$(basename "$object")" == AppPlanterApp.o ]] || objects+=("$object")
done
bundle_dir="$check_dir/QuickSwitcherNativeCheck.app/Contents"
mkdir -p "$bundle_dir/MacOS"
cat > "$bundle_dir/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.appplanter.QuickSwitcherNativeCheck</string>
<key>CFBundleExecutable</key><string>native-check</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
xcrun swiftc -profile-generate -parse-as-library -swift-version 5 -default-isolation MainActor \
    -module-cache-path "$check_dir/ModuleCache" -I "$build_dir/Build/Products/Debug" \
    "${objects[@]}" "$repo_dir/tools/QuickSwitcherNativeCheck.swift" -o "$bundle_dir/MacOS/native-check"
LLVM_PROFILE_FILE="$check_dir/check.profraw" "$bundle_dir/MacOS/native-check"
