#!/bin/bash
# 本番アプリを起動せず、グループ・ドラッグ・エディタ・Ports・Hosts・設定バックアップ・CLI・配色の既存テストを実行する。
# ストア用UserDefaultsはメモリ内に隔離する。実バックアップを書く破損データテストは除外する。
set -euo pipefail
repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/appplanter-ui.XXXXXX")"
trap 'rm -rf "$check_dir"' EXIT
platform_dir="$(xcrun --sdk macosx --show-sdk-platform-path)"
framework_dir="$platform_dir/Developer/Library/Frameworks"
library_dir="$platform_dir/Developer/usr/lib"

sources=()
for file in "$repo_dir"/AppPlanter/*.swift "$repo_dir"/Shared/*.swift; do
    [[ "$(basename "$file")" == AppPlanterApp.swift ]] || sources+=("$file")
done
xcrun swiftc -parse-as-library -swift-version 5 -default-isolation MainActor \
    -enable-testing -emit-library -emit-module -module-name AppPlanter \
    -module-cache-path "$check_dir/ModuleCache" \
    "${sources[@]}" -emit-module-path "$check_dir/AppPlanter.swiftmodule" \
    -o "$check_dir/libAppPlanter.dylib"

cat > "$check_dir/TestDefaults.swift" <<'SWIFT'
import Foundation

enum TestDefaults {
    static func make(_ name: String) -> (suiteName: String, defaults: UserDefaults) {
        ("InMemory.\(name)", InMemoryDefaults())
    }
    static func tearDown(suiteName: String, defaults: UserDefaults) {}
}
private final class InMemoryDefaults: UserDefaults, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { lock.withLock { values[key] } }
    override func data(forKey key: String) -> Data? { object(forKey: key) as? Data }
    override func set(_ value: Any?, forKey key: String) { lock.withLock { values[key] = value } }
}
SWIFT
cat > "$check_dir/Runner.swift" <<'SWIFT'
import XCTest

@main
struct UIRegressionRunner {
    static func main() {
        let suite = XCTestSuite(name: "Application UI regressions (isolated)")
        [QuickSwitcherStateTests.defaultTestSuite, QuickSwitcherControllerTests.defaultTestSuite, QuickSwitcherSettingsTests.defaultTestSuite,
         AppListGroupingTests.defaultTestSuite, DevAppDragTests.defaultTestSuite,
         EditorIconTests.defaultTestSuite, ThemePaletteTests.defaultTestSuite,
         PortOwnerMatcherTests.defaultTestSuite, HostsModelsTests.defaultTestSuite,
         HostsConfigurationEditingTests.defaultTestSuite, HostsProfileTextTests.defaultTestSuite,
         HostsPlanBuilderTests.defaultTestSuite, HostsReconcilerTests.defaultTestSuite,
         HostsFileDocumentTests.defaultTestSuite, SettingsBackupHostsTests.defaultTestSuite, SettingsBackupTests.defaultTestSuite,
         CLIInstallerTests.defaultTestSuite].forEach { suite.addTest($0) }
        // 破損データの退避は実ホームへ書くため、この表示検証では実行しない。
        EditorRegistryStoreTests.defaultTestSuite.tests
            .filter { !$0.name.contains("testLoadFailureDoesNotOverwriteStoredData") }
            .forEach { suite.addTest($0) }
        HostsStoreTests.defaultTestSuite.tests
            .filter { !$0.name.contains("testCorruptDataIsLeftUntouched") }
            .forEach { suite.addTest($0) }
        suite.run()
        exit(suite.testRun?.hasSucceeded == true ? 0 : 1)
    }
}
SWIFT
# Bundle.mainのリソースを検証する2件も、実アプリを起動せず実行する。
runner_bundle="$check_dir/UIRegression.app/Contents"
mkdir -p "$runner_bundle/MacOS" "$runner_bundle/Resources"
cp "$repo_dir/AppPlanter/plant.sh" "$runner_bundle/Resources/plant.sh"
cat > "$runner_bundle/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.appplanter.UIRegression</string>
<key>CFBundleExecutable</key><string>ui-tests</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST

xcrun swiftc -parse-as-library -swift-version 5 \
    -module-cache-path "$check_dir/ModuleCache" \
    -I "$check_dir" -L "$check_dir" -lAppPlanter \
    -I "$library_dir" -L "$library_dir" -lXCTestSwiftSupport -F "$framework_dir" \
    -Xlinker -rpath -Xlinker "$check_dir" \
    -Xlinker -rpath -Xlinker "$framework_dir" \
    -Xlinker -rpath -Xlinker "$library_dir" \
    "$repo_dir/AppPlanterTests/QuickSwitcherTests.swift" \
    "$repo_dir/AppPlanterTests/AppListGroupingTests.swift" \
    "$repo_dir/AppPlanterTests/DevAppDragTests.swift" \
    "$repo_dir/AppPlanterTests/EditorIconTests.swift" \
    "$repo_dir/AppPlanterTests/EditorRegistryStoreTests.swift" \
    "$repo_dir/AppPlanterTests/ThemePaletteTests.swift" \
    "$repo_dir/AppPlanterTests/PortOwnerMatcherTests.swift" \
    "$repo_dir/AppPlanterTests/HostsModelsTests.swift" \
    "$repo_dir/AppPlanterTests/HostsConfigurationEditingTests.swift" \
    "$repo_dir/AppPlanterTests/HostsProfileTextTests.swift" \
    "$repo_dir/AppPlanterTests/HostsPlanBuilderTests.swift" \
    "$repo_dir/AppPlanterTests/HostsReconcilerTests.swift" \
    "$repo_dir/AppPlanterTests/HostsFileDocumentTests.swift" \
    "$repo_dir/AppPlanterTests/HostsStoreTests.swift" \
    "$repo_dir/AppPlanterTests/SettingsBackupHostsTests.swift" \
    "$repo_dir/AppPlanterTests/SettingsBackupTests.swift" \
    "$repo_dir/AppPlanterTests/CLIInstallerTests.swift" \
    "$check_dir/TestDefaults.swift" "$check_dir/Runner.swift" -o "$runner_bundle/MacOS/ui-tests"
"$runner_bundle/MacOS/ui-tests"
