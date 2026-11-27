import XCTest
@testable import AppPlanter

final class EditorOpenScriptTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("EditorOpenScriptTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        root = nil
        try super.tearDownWithError()
    }

    // MARK: - プリセット

    func testOrcaHasPreset() {
        let script = EditorOpenScript.presetScript(forBundleIdentifier: "com.stablyai.orca")
        XCTAssertEqual(script, EditorOpenScript.orcaScript)
    }

    func testUnknownAppHasNoPreset() {
        XCTAssertNil(EditorOpenScript.presetScript(forBundleIdentifier: "com.microsoft.VSCode"))
        XCTAssertNil(EditorOpenScript.presetScript(forBundleIdentifier: nil))
    }

    /// Orca のプリセットは同梱 CLI を .app からの相対で指す。PATH 上の `orca` は
    /// インストール方法によって壊れていることがあり、頼れない。
    func testOrcaPresetUsesBundledCLI() {
        XCTAssertTrue(EditorOpenScript.orcaScript.contains(#"orca="$2/Contents/Resources/bin/orca""#))
    }

    // MARK: - フォルダを受け取れるか

    func testFolderContentTypeIsAccepted() {
        let info: [String: Any] = ["CFBundleDocumentTypes": [["LSItemContentTypes": ["public.folder"]]]]
        XCTAssertTrue(EditorOpenScript.acceptsFolders(infoDictionary: info))
    }

    func testFolderOSTypeIsAccepted() {
        let info: [String: Any] = ["CFBundleDocumentTypes": [["CFBundleTypeOSTypes": ["fold"]]]]
        XCTAssertTrue(EditorOpenScript.acceptsFolders(infoDictionary: info))
    }

    /// Orca の Info.plist と同じ形: Markdown の拡張子だけを宣言している。
    func testMarkdownOnlyAppIsNotAccepted() {
        let info: [String: Any] = [
            "CFBundleDocumentTypes": [
                ["CFBundleTypeExtensions": ["md"], "CFBundleTypeRole": "Editor"],
                ["CFBundleTypeExtensions": ["mdx"], "CFBundleTypeRole": "Editor"],
            ]
        ]
        XCTAssertFalse(EditorOpenScript.acceptsFolders(infoDictionary: info))
    }

    func testAppWithoutDocumentTypesIsNotAccepted() {
        XCTAssertFalse(EditorOpenScript.acceptsFolders(infoDictionary: [:]))
    }

    func testMissingAppIsTreatedAsAccepting() {
        let missing = root.appendingPathComponent("Missing.app")
        XCTAssertTrue(EditorOpenScript.acceptsFolders(appAt: missing))
    }

    // MARK: - 実行

    /// パスは位置引数で渡るので、引用符や `$` を含んでもコマンドとして解釈されない。
    func testArgumentsArePassedVerbatim() throws {
        let folder = root.appendingPathComponent(#"it's $HOME; echo pwned"#)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let output = root.appendingPathComponent("out.txt")

        let failure = EditorOpenScript.run(
            script: #"printf '%s\n%s\n%s' "$1" "$2" "$PWD" > "$OUT""#,
            folder: folder.path,
            appPath: "/Applications/Some App.app",
            environment: ["OUT": output.path]
        )

        XCTAssertNil(failure)
        let lines = try String(contentsOf: output, encoding: .utf8).components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0], folder.path)
        XCTAssertEqual(lines[1], "/Applications/Some App.app")
        // 作業ディレクトリもプロジェクトのフォルダになる。/var → /private/var の解決はされる。
        XCTAssertEqual(URL(fileURLWithPath: lines[2]).resolvingSymlinksInPath().path, folder.resolvingSymlinksInPath().path)
    }

    func testNonZeroExitReturnsOutput() {
        let failure = EditorOpenScript.run(
            script: "echo 'Not a valid git repository: x' >&2; exit 3",
            folder: root.path,
            appPath: "/Applications/Some.app",
            environment: [:]
        )

        XCTAssertNotNil(failure)
        XCTAssertTrue(failure?.contains("3") == true)
        XCTAssertTrue(failure?.contains("Not a valid git repository: x") == true)
    }

    /// タイムアウトでは子プロセスも止まり、呼び出しが返ってくる。
    /// バックグラウンドの子がパイプを握ったままだと、ここで固まる。
    func testTimeoutStopsWholeProcessGroup() {
        let started = Date()
        let failure = EditorOpenScript.run(
            script: "sleep 30 & wait",
            folder: root.path,
            appPath: "/Applications/Some.app",
            environment: [:],
            timeout: 0.5
        )

        XCTAssertNotNil(failure)
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
    }

    // MARK: - エラー文面

    func testLongOutputKeepsTail() {
        let output = String(repeating: "a", count: 5_000) + "the real error"
        let trimmed = EditorOpenScript.trimmedOutput(output)
        XCTAssertTrue(trimmed.hasPrefix("…"))
        XCTAssertTrue(trimmed.hasSuffix("the real error"))
        XCTAssertEqual(trimmed.count, EditorOpenScript.maxOutputLength + 1)
    }

    // MARK: - 永続化

    /// openScript を持たない古いデータも読めること。
    func testDecodesLegacyEditorWithoutOpenScript() throws {
        let json = #"[{"id":"4230534A-856B-4F96-A4C3-305955B52475","name":"Visual Studio Code","appPath":"\/Applications\/Visual Studio Code.app","shortLabel":"VI"}]"#
        let editors = try JSONDecoder().decode([EditorApp].self, from: Data(json.utf8))
        XCTAssertEqual(editors.count, 1)
        XCTAssertNil(editors.first?.openScript)
    }

    func testOpenScriptRoundTrips() throws {
        let editor = EditorApp(name: "Orca", appPath: "/Applications/Orca.app", shortLabel: "OR", openScript: EditorOpenScript.orcaScript)
        let decoded = try JSONDecoder().decode(EditorApp.self, from: JSONEncoder().encode(editor))
        XCTAssertEqual(decoded, editor)
    }

    func testEmptyAppPathMeansCommandOnly() {
        XCTAssertTrue(EditorApp(name: "Cursor", appPath: " ", shortLabel: "CU", openScript: "cursor .").isCommandOnly)
        XCTAssertFalse(EditorApp(name: "Cursor", appPath: "/Applications/Cursor.app", shortLabel: "CU").isCommandOnly)
    }

    /// コマンドだけのエディタは .app が無くても使える扱いにする。
    func testCommandOnlyEditorIsAlwaysAvailable() {
        let editor = EditorApp(name: "Cursor", appPath: "", shortLabel: "CU", openScript: "cursor .")
        XCTAssertTrue(EditorOpener.isInstalled(editor))
        XCTAssertTrue(EditorOpener.acceptsFolders(editor))
        XCTAssertNil(EditorOpener.appIcon(for: editor))
    }

    /// `cursor .` の `.` がプロジェクトを指すのは、作業ディレクトリがプロジェクトだから。
    /// アプリのパスが無いときは `$2` が空になる。
    func testCommandOnlyRunsInProjectFolder() throws {
        let output = root.appendingPathComponent("out.txt")

        let failure = EditorOpenScript.run(
            script: #"printf '%s\n%s' "$(cd . && pwd)" "$2" > "$OUT""#,
            folder: root.path,
            appPath: "",
            environment: ["OUT": output.path]
        )

        XCTAssertNil(failure)
        let lines = try String(contentsOf: output, encoding: .utf8).components(separatedBy: "\n")
        XCTAssertEqual(URL(fileURLWithPath: lines[0]).resolvingSymlinksInPath().path, root.resolvingSymlinksInPath().path)
        XCTAssertEqual(lines[1], "")
    }

    func testWhitespaceOnlyScriptIsIgnored() {
        let editor = EditorApp(name: "X", appPath: "/Applications/X.app", shortLabel: "X", openScript: "  \n ")
        XCTAssertNil(editor.effectiveOpenScript)
    }
}
