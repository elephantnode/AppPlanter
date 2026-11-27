import XCTest
@testable import AppPlanter

final class SettingsBackupTests: XCTestCase {

    // MARK: - Fixtures

    private func makeApp(
        id: UUID = UUID(),
        name: String = "app",
        directory: String = "/tmp/app",
        command: String = "npm run dev",
        groupID: UUID? = nil
    ) -> DevApp {
        DevApp(id: id, name: name, workingDirectory: directory, shellCommand: command, groupID: groupID)
    }

    private func makeEditor(id: UUID = UUID(), name: String = "VS Code", path: String = "/Applications/Visual Studio Code.app") -> EditorApp {
        EditorApp(id: id, name: name, appPath: path, shortLabel: "VI")
    }

    private func makeArchive(
        apps: [DevApp] = [],
        groups: [AppGroup] = [],
        editors: [EditorApp] = [],
        preferredTerminal: EditorApp? = nil,
        preferences: SettingsArchive.Preferences = .init(showWindowAtLaunch: true, notifyOnCrash: false, notifyOnStart: false)
    ) -> SettingsArchive {
        SettingsBackup.makeArchive(
            apps: apps,
            groups: groups,
            editors: editors,
            preferredTerminal: preferredTerminal,
            preferences: preferences,
            appVersion: "1.0.0",
            at: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    // MARK: - File name

    func testFileNameIsStableForADateAndDiffersByTimestamp() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let name = SettingsBackup.fileName(at: date)

        XCTAssertEqual(name, SettingsBackup.fileName(at: date))
        XCTAssertTrue(name.hasPrefix("AppPlanter-Settings-"))
        XCTAssertTrue(name.hasSuffix(".json"))
        XCTAssertNotEqual(name, SettingsBackup.fileName(at: date.addingTimeInterval(60)))
    }

    // MARK: - Encoding

    func testRoundTripPreservesEverything() throws {
        let group = AppGroup(name: "frontend")
        let app = makeApp(name: "web", directory: "/tmp/web", groupID: group.id)
        let editor = makeEditor()
        let terminal = makeEditor(name: "iTerm", path: "/Applications/iTerm.app")
        let archive = makeArchive(apps: [app], groups: [group], editors: [editor], preferredTerminal: terminal)

        let decoded = try SettingsBackup.decode(try SettingsBackup.encode(archive))

        XCTAssertEqual(decoded.apps, [app])
        XCTAssertEqual(decoded.groups, [group])
        XCTAssertEqual(decoded.editors, [editor])
        XCTAssertEqual(decoded.preferredTerminal, terminal)
        XCTAssertEqual(decoded.preferences, archive.preferences)
        XCTAssertEqual(decoded.appVersion, "1.0.0")
        XCTAssertEqual(decoded.schemaVersion, SettingsArchive.currentSchemaVersion)
    }

    /// メニューバー非表示の設定もバックアップに乗ること。
    /// DevApp をそのまま格納しているので SettingsArchive 側の変更は不要だが、
    /// 手書き Codable なので取りこぼしを検知できるようにしておく。
    func testRoundTripPreservesShowsInMenuBar() throws {
        let hidden = DevApp(name: "hidden", workingDirectory: "/tmp/hidden", shellCommand: "x", showsInMenuBar: false)
        let shown = makeApp(name: "shown")
        let archive = makeArchive(apps: [hidden, shown])

        let decoded = try SettingsBackup.decode(try SettingsBackup.encode(archive))

        XCTAssertEqual(decoded.apps.first(where: { $0.id == hidden.id })?.showsInMenuBar, false)
        XCTAssertEqual(decoded.apps.first(where: { $0.id == shown.id })?.showsInMenuBar, true)
    }

    func testExportedFileIsReadableJSON() throws {
        let data = try SettingsBackup.encode(makeArchive(apps: [makeApp()]))
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))

        XCTAssertTrue(text.contains("\"schemaVersion\""))
        // 手で直せることに意味があるので、パスがエスケープされていないことを確かめる
        XCTAssertTrue(text.contains("/tmp/app"))
    }

    // MARK: - Decoding failures

    func testDecodeRejectsDataThatIsNotJSON() {
        XCTAssertThrowsError(try SettingsBackup.decode(Data([0x00, 0x01, 0x02]))) { error in
            XCTAssertEqual(error as? SettingsBackup.ImportError, .notABackupFile)
        }
    }

    func testDecodeRejectsJSONWithoutSchemaVersion() throws {
        let data = try XCTUnwrap(#"{"apps":[]}"#.data(using: .utf8))

        XCTAssertThrowsError(try SettingsBackup.decode(data)) { error in
            XCTAssertEqual(error as? SettingsBackup.ImportError, .notABackupFile)
        }
    }

    func testDecodeRejectsNewerSchemaVersion() throws {
        let future = SettingsArchive.currentSchemaVersion + 1
        let data = try XCTUnwrap("{\"schemaVersion\":\(future)}".data(using: .utf8))

        XCTAssertThrowsError(try SettingsBackup.decode(data)) { error in
            XCTAssertEqual(error as? SettingsBackup.ImportError, .unsupportedSchemaVersion(found: future))
        }
    }

    func testDecodeReportsDamagedContentsSeparately() throws {
        let data = try XCTUnwrap(#"{"schemaVersion":1,"apps":[{"name":42}]}"#.data(using: .utf8))

        XCTAssertThrowsError(try SettingsBackup.decode(data)) { error in
            guard case .unreadableContents = error as? SettingsBackup.ImportError else {
                return XCTFail("Expected unreadableContents, got \(error)")
            }
        }
    }

    func testDecodeToleratesMissingSections() throws {
        let data = try XCTUnwrap(#"{"schemaVersion":1}"#.data(using: .utf8))

        let archive = try SettingsBackup.decode(data)

        XCTAssertTrue(archive.apps.isEmpty)
        XCTAssertTrue(archive.groups.isEmpty)
        XCTAssertTrue(archive.editors.isEmpty)
        XCTAssertNil(archive.preferredTerminal)
        XCTAssertTrue(archive.preferences.notifyOnCrash)
    }

    // MARK: - Merge

    func testMergeAddsOnlyEntriesThatAreNotRegistered() {
        let existing = makeApp(name: "web", directory: "/tmp/web")
        let incoming = makeApp(name: "api", directory: "/tmp/api")
        let archive = makeArchive(apps: [existing, incoming])

        let outcome = SettingsBackup.apply(archive, to: .init(apps: [existing]), mode: .merge)

        XCTAssertEqual(outcome.apps.map(\.name), ["web", "api"])
        XCTAssertEqual(outcome.summary.addedApps, 1)
        XCTAssertEqual(outcome.summary.skippedApps, 1)
    }

    func testMergeTreatsSameNameAndDirectoryAsDuplicateEvenWithADifferentID() {
        let existing = makeApp(name: "web", directory: "/tmp/web")
        let reRegistered = makeApp(name: "Web", directory: "/tmp/web/", command: "yarn dev")
        let archive = makeArchive(apps: [reRegistered])

        let outcome = SettingsBackup.apply(archive, to: .init(apps: [existing]), mode: .merge)

        XCTAssertEqual(outcome.apps, [existing])
        XCTAssertEqual(outcome.summary.addedApps, 0)
        XCTAssertEqual(outcome.summary.skippedApps, 1)
    }

    func testMergeDropsDuplicatesInsideTheFileItself() {
        let app = makeApp(name: "web", directory: "/tmp/web")
        let archive = makeArchive(apps: [app, app])

        let outcome = SettingsBackup.apply(archive, to: .init(), mode: .merge)

        XCTAssertEqual(outcome.apps.count, 1)
        XCTAssertEqual(outcome.summary.skippedApps, 1)
    }

    func testMergeDeduplicatesEditorsByPath() {
        let existing = makeEditor(path: "/Applications/Cursor.app")
        let archive = makeArchive(editors: [makeEditor(name: "Cursor", path: "/Applications/Cursor.app"), makeEditor()])

        let outcome = SettingsBackup.apply(archive, to: .init(editors: [existing]), mode: .merge)

        XCTAssertEqual(outcome.editors.map(\.appPath), ["/Applications/Cursor.app", "/Applications/Visual Studio Code.app"])
        XCTAssertEqual(outcome.summary.addedEditors, 1)
        XCTAssertEqual(outcome.summary.skippedEditors, 1)
    }

    /// コマンドだけのエディタは appPath が空。パスで比べると別のコマンドまで重複扱いになる。
    func testMergeDeduplicatesCommandOnlyEditorsByCommand() {
        let existing = EditorApp(name: "Cursor", appPath: "", shortLabel: "CU", openScript: "cursor .")
        let archive = makeArchive(editors: [
            EditorApp(name: "Cursor CLI", appPath: "", shortLabel: "CU", openScript: "  cursor .\n"),
            EditorApp(name: "Zed", appPath: "", shortLabel: "ZE", openScript: "zed ."),
        ])

        let outcome = SettingsBackup.apply(archive, to: .init(editors: [existing]), mode: .merge)

        XCTAssertEqual(outcome.editors.map(\.name), ["Cursor", "Zed"])
        XCTAssertEqual(outcome.summary.addedEditors, 1)
        XCTAssertEqual(outcome.summary.skippedEditors, 1)
    }

    func testMergeLeavesGeneralSettingsAlone() {
        let outcome = SettingsBackup.apply(makeArchive(), to: .init(), mode: .merge)

        XCTAssertNil(outcome.preferences)
    }

    func testMergeKeepsTheTerminalThatIsAlreadyChosen() {
        let current = makeEditor(name: "Terminal", path: "/System/Applications/Utilities/Terminal.app")
        let archive = makeArchive(preferredTerminal: makeEditor(name: "iTerm", path: "/Applications/iTerm.app"))

        let outcome = SettingsBackup.apply(archive, to: .init(preferredTerminal: current), mode: .merge)

        XCTAssertEqual(outcome.preferredTerminal, current)
    }

    func testMergeAdoptsTheTerminalFromTheFileWhenNoneIsChosen() {
        let imported = makeEditor(name: "iTerm", path: "/Applications/iTerm.app")

        let outcome = SettingsBackup.apply(makeArchive(preferredTerminal: imported), to: .init(), mode: .merge)

        XCTAssertEqual(outcome.preferredTerminal, imported)
    }

    // MARK: - Replace

    func testReplaceDiscardsCurrentSettingsAndAppliesPreferences() {
        let current = makeApp(name: "web", directory: "/tmp/web")
        let incoming = makeApp(name: "api", directory: "/tmp/api")
        let preferences = SettingsArchive.Preferences(showWindowAtLaunch: true, notifyOnCrash: false, notifyOnStart: true)
        let archive = makeArchive(apps: [incoming], preferences: preferences)

        let outcome = SettingsBackup.apply(archive, to: .init(apps: [current]), mode: .replace)

        XCTAssertEqual(outcome.apps, [incoming])
        XCTAssertEqual(outcome.preferences, preferences)
    }

    /// ログイン時の起動は、置き換えのときだけ反映する（結合では一般設定に触れない）。
    func testLaunchAtLoginTravelsOnlyWithReplace() throws {
        let preferences = SettingsArchive.Preferences(showWindowAtLaunch: false, notifyOnCrash: true, notifyOnStart: true, launchAtLogin: true)
        let archive = try SettingsBackup.decode(try SettingsBackup.encode(makeArchive(preferences: preferences)))

        XCTAssertEqual(archive.preferences.launchAtLogin, true)
        XCTAssertEqual(SettingsBackup.apply(archive, to: .init(), mode: .replace).preferences?.launchAtLogin, true)
        XCTAssertNil(SettingsBackup.apply(archive, to: .init(), mode: .merge).preferences)
    }

    /// この項目を持たない古いファイルは nil（今の設定を変えない）。壊れた値も同じ扱い。
    func testLaunchAtLoginIsNilForOldOrBrokenFiles() throws {
        for value in ["", #","launchAtLogin":"yes""#] {
            let json = #"{"schemaVersion":2,"preferences":{"showWindowAtLaunch":true"# + value + "}}"
            let archive = try SettingsBackup.decode(Data(json.utf8))
            XCTAssertNil(archive.preferences.launchAtLogin)
            XCTAssertTrue(archive.preferences.showWindowAtLaunch)
        }
    }

    func testReplaceClearsTheTerminalWhenTheFileHasNone() {
        let current = makeEditor(name: "iTerm", path: "/Applications/iTerm.app")

        let outcome = SettingsBackup.apply(makeArchive(), to: .init(preferredTerminal: current), mode: .replace)

        XCTAssertNil(outcome.preferredTerminal)
    }

    // MARK: - Group references

    func testAppsPointingAtAMissingGroupMoveToUngrouped() {
        let app = makeApp(name: "web", directory: "/tmp/web", groupID: UUID())
        let archive = makeArchive(apps: [app])

        let outcome = SettingsBackup.apply(archive, to: .init(), mode: .replace)

        XCTAssertNil(outcome.apps.first?.groupID)
        XCTAssertEqual(outcome.summary.removedGroupMembers, 1)
    }

    func testMergeKeepsGroupMembershipFromBothSides() {
        let currentGroup = AppGroup(name: "frontend")
        let currentApp = makeApp(name: "web", directory: "/tmp/web", groupID: currentGroup.id)
        let importedGroup = AppGroup(name: "backend")
        let importedApp = makeApp(name: "api", directory: "/tmp/api", groupID: importedGroup.id)
        let archive = makeArchive(apps: [importedApp], groups: [importedGroup])

        let outcome = SettingsBackup.apply(
            archive,
            to: .init(apps: [currentApp], groups: [currentGroup]),
            mode: .merge
        )

        XCTAssertEqual(outcome.groups.map(\.name), ["frontend", "backend"])
        XCTAssertEqual(outcome.apps.first(where: { $0.name == "web" })?.groupID, currentGroup.id)
        XCTAssertEqual(outcome.apps.first(where: { $0.name == "api" })?.groupID, importedGroup.id)
        XCTAssertEqual(outcome.summary.removedGroupMembers, 0)
    }

    /// 同名グループは 1 つに畳まれる。取り込むアプリは、畳まれて消えた側ではなく
    /// 生き残ったグループに所属しなければならない（未分類に落としてはいけない）。
    func testMergeRemapsGroupIDWhenAnIncomingGroupIsDeduplicatedByName() {
        let currentGroup = AppGroup(name: "Frontend")
        // 別の Mac で作り直した同名グループ。id だけが違う。
        let incomingGroup = AppGroup(name: "frontend")
        let importedApp = makeApp(name: "api", directory: "/tmp/api", groupID: incomingGroup.id)
        let archive = makeArchive(apps: [importedApp], groups: [incomingGroup])

        let outcome = SettingsBackup.apply(archive, to: .init(groups: [currentGroup]), mode: .merge)

        XCTAssertEqual(outcome.groups.map(\.id), [currentGroup.id])
        XCTAssertEqual(outcome.summary.skippedGroups, 1)
        XCTAssertEqual(outcome.apps.first?.groupID, currentGroup.id)
        XCTAssertEqual(outcome.summary.removedGroupMembers, 0)
    }

    // MARK: - Legacy (schema version 1) archives

    /// 旧形式は所属をグループ側の appIDs に持っていた。読み込み時に
    /// DevApp.groupID へ移すこと。
    func testImportingALegacyArchiveMovesMembershipOntoTheApp() throws {
        let group = AppGroup(name: "frontend")
        let app = makeApp(name: "web", directory: "/tmp/web")
        let legacyJSON = """
        {
          "schemaVersion": 1,
          "exportedAt": "2023-11-14T22:13:20Z",
          "appVersion": "1.0.0",
          "apps": [{
            "id": "\(app.id.uuidString)",
            "name": "web",
            "workingDirectory": "/tmp/web",
            "shellCommand": "npm run dev"
          }],
          "groups": [{
            "id": "\(group.id.uuidString)",
            "name": "frontend",
            "appIDs": ["\(app.id.uuidString)"]
          }],
          "editors": []
        }
        """

        let archive = try SettingsBackup.decode(Data(legacyJSON.utf8))
        XCTAssertEqual(archive.groups.first?.legacyAppIDs, [app.id])

        let outcome = SettingsBackup.apply(archive, to: .init(), mode: .replace)

        XCTAssertEqual(outcome.apps.first?.groupID, group.id)
        XCTAssertEqual(outcome.groups.first?.legacyAppIDs, [])
        XCTAssertEqual(outcome.summary.removedGroupMembers, 0)
    }

    /// 旧形式のグループが同名の既存グループへ畳まれても、その所属情報は
    /// 生き残った側へ引き継がれる。
    func testLegacyMembershipSurvivesGroupDeduplication() throws {
        let currentGroup = AppGroup(name: "frontend")
        let importedApp = makeApp(name: "api", directory: "/tmp/api")
        let legacyGroup = AppGroup(name: "Frontend", legacyAppIDs: [importedApp.id])
        let archive = makeArchive(apps: [importedApp], groups: [legacyGroup])

        let outcome = SettingsBackup.apply(archive, to: .init(groups: [currentGroup]), mode: .merge)

        XCTAssertEqual(outcome.groups.map(\.id), [currentGroup.id])
        XCTAssertEqual(outcome.apps.first?.groupID, currentGroup.id)
    }
}
