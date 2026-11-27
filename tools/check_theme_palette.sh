#!/bin/bash
# 本番アプリを起動しない配色のXCTest実行。ストア・通知・Hostsには触れない。
set -euo pipefail

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/appplanter-palette.XXXXXX")"
trap 'rm -rf "$check_dir"' EXIT
platform_dir="$(xcrun --sdk macosx --show-sdk-platform-path)"
framework_dir="$platform_dir/Developer/Library/Frameworks"
library_dir="$platform_dir/Developer/usr/lib"

sed '/^@testable import AppPlanter$/d' \
    "$repo_dir/AppPlanterTests/ThemePaletteTests.swift" > "$check_dir/ThemePaletteTests.swift"

cat > "$check_dir/Runner.swift" <<'SWIFT'
import XCTest

@main
struct PaletteTestRunner {
    static func main() {
        let suite = ThemePaletteTests.defaultTestSuite
        suite.run()
        exit(suite.testRun?.hasSucceeded == true ? 0 : 1)
    }
}
SWIFT

xcrun swiftc -parse-as-library -swift-version 5 \
    -module-cache-path "$check_dir/ModuleCache" \
    -I "$library_dir" -L "$library_dir" -lXCTestSwiftSupport -F "$framework_dir" \
    -Xlinker -rpath -Xlinker "$framework_dir" \
    -Xlinker -rpath -Xlinker "$library_dir" \
    "$repo_dir/AppPlanter/ThemePalette.swift" \
    "$repo_dir/AppPlanter/DesignTokens.swift" \
    "$repo_dir/AppPlanter/Theme.swift" \
    "$check_dir/ThemePaletteTests.swift" "$check_dir/Runner.swift" \
    -o "$check_dir/palette-tests"

"$check_dir/palette-tests"
