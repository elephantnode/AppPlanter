import XCTest
@testable import AppPlanter

final class CLIInstallerTests: XCTestCase {

    private var root: URL!
    private var bundledScript: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("CLIInstallerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        bundledScript = root.appendingPathComponent("plant.sh")
        try "#!/bin/zsh\nprint hello\n".write(to: bundledScript, atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        root = nil
        bundledScript = nil
        try super.tearDownWithError()
    }

    // MARK: - PATH の解釈

    func testSearchPathsSplitsAndDropsEmptyEntries() {
        XCTAssertEqual(
            CLIInstaller.searchPaths(fromPathVariable: "/usr/bin::/usr/local/bin:"),
            ["/usr/bin", "/usr/local/bin"]
        )
    }

    func testSearchPathsFromNilIsEmpty() {
        XCTAssertEqual(CLIInstaller.searchPaths(fromPathVariable: nil), [])
    }

    func testIsOnSearchPathExpandsTilde() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let directory = home.appendingPathComponent(".local/bin")
        XCTAssertTrue(CLIInstaller.isOnSearchPath(directory, searchPaths: ["~/.local/bin"]))
        XCTAssertTrue(CLIInstaller.isOnSearchPath(directory, searchPaths: [directory.path]))
        XCTAssertFalse(CLIInstaller.isOnSearchPath(directory, searchPaths: ["/usr/local/bin"]))
    }

    /// 末尾スラッシュ違いで「PATH に無い」と誤判定しないこと。
    func testIsOnSearchPathIgnoresTrailingSlash() {
        let directory = URL(fileURLWithPath: "/usr/local/bin")
        XCTAssertTrue(CLIInstaller.isOnSearchPath(directory, searchPaths: ["/usr/local/bin/"]))
    }

    func testPathExportLineUsesHomeVariable() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let line = CLIInstaller.pathExportLine(for: home.appendingPathComponent(".local/bin"))
        XCTAssertEqual(line, "export PATH=\"$HOME/.local/bin:$PATH\"")
    }

    func testPathExportLineKeepsAbsolutePathOutsideHome() {
        let line = CLIInstaller.pathExportLine(for: URL(fileURLWithPath: "/opt/bin"))
        XCTAssertEqual(line, "export PATH=\"/opt/bin:$PATH\"")
    }

    // MARK: - 状態判定

    func testStateIsNotInstalledWhenNothingOnPath() {
        let state = CLIInstaller.state(searchPaths: [root.path], bundledScript: bundledScript)
        XCTAssertEqual(state, .notInstalled)
    }

    func testStateIsUpToDateAfterInstall() throws {
        let binDirectory = root.appendingPathComponent("bin")
        let installed = try CLIInstaller.install(bundledScript: bundledScript, into: binDirectory)

        let state = CLIInstaller.state(searchPaths: [binDirectory.path], bundledScript: bundledScript)
        XCTAssertEqual(state, .upToDate(installed))
    }

    /// アプリを更新してスクリプトが変わった状況。
    func testStateIsOutdatedWhenContentsDiffer() throws {
        let binDirectory = root.appendingPathComponent("bin")
        let installed = try CLIInstaller.install(bundledScript: bundledScript, into: binDirectory)

        try "#!/bin/zsh\nprint goodbye\n".write(to: bundledScript, atomically: true, encoding: .utf8)

        let state = CLIInstaller.state(searchPaths: [binDirectory.path], bundledScript: bundledScript)
        XCTAssertEqual(state, .outdated(installed))
    }

    /// 比較できないときは、あるものを最新扱いにして無用な更新を促さない。
    func testStateIsUpToDateWhenBundledScriptIsMissing() throws {
        let binDirectory = root.appendingPathComponent("bin")
        let installed = try CLIInstaller.install(bundledScript: bundledScript, into: binDirectory)

        let state = CLIInstaller.state(searchPaths: [binDirectory.path], bundledScript: nil)
        XCTAssertEqual(state, .upToDate(installed))
    }

    /// 実行ビットの無いファイルは PATH 上のコマンドとは見なさない。
    func testNonExecutableFileIsNotTreatedAsInstalled() throws {
        let binDirectory = root.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: binDirectory, withIntermediateDirectories: true)
        let decoy = binDirectory.appendingPathComponent(CLIInstaller.commandName)
        try "not executable".write(to: decoy, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: decoy.path)

        XCTAssertNil(CLIInstaller.installedCommandURL(searchPaths: [binDirectory.path]))
    }

    func testInstalledCommandURLUsesFirstMatchingPathEntry() throws {
        let first = root.appendingPathComponent("first")
        let second = root.appendingPathComponent("second")
        try CLIInstaller.install(bundledScript: bundledScript, into: first)
        try CLIInstaller.install(bundledScript: bundledScript, into: second)

        let found = CLIInstaller.installedCommandURL(searchPaths: [first.path, second.path])
        XCTAssertEqual(found, first.appendingPathComponent(CLIInstaller.commandName))
    }

    // MARK: - インストール

    func testInstallCreatesDirectoryAndSetsExecutableBit() throws {
        let binDirectory = root.appendingPathComponent("nested/deep/bin")
        let installed = try CLIInstaller.install(bundledScript: bundledScript, into: binDirectory)

        XCTAssertEqual(installed.lastPathComponent, "plant")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: installed.path))

        let permissions = try FileManager.default.attributesOfItem(atPath: installed.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.int16Value, 0o755)
    }

    /// 更新のたびに手で消さずに済むよう、既存ファイルは上書きできること。
    func testInstallOverwritesExistingFile() throws {
        let binDirectory = root.appendingPathComponent("bin")
        try CLIInstaller.install(bundledScript: bundledScript, into: binDirectory)

        try "#!/bin/zsh\nprint updated\n".write(to: bundledScript, atomically: true, encoding: .utf8)
        let installed = try CLIInstaller.install(bundledScript: bundledScript, into: binDirectory)

        XCTAssertEqual(try String(contentsOf: installed, encoding: .utf8), "#!/bin/zsh\nprint updated\n")
    }

    /// 実体をコピーする。バンドル内へのシンボリックリンクだと、
    /// chmod がリンク先（署名済みの本体）に及んでしまう。
    func testInstallCopiesRatherThanSymlinking() throws {
        let binDirectory = root.appendingPathComponent("bin")
        let installed = try CLIInstaller.install(bundledScript: bundledScript, into: binDirectory)

        let type = try FileManager.default.attributesOfItem(atPath: installed.path)[.type] as? FileAttributeType
        XCTAssertEqual(type, .typeRegular)
    }

    func testInstallWithoutBundledScriptThrows() {
        XCTAssertThrowsError(try CLIInstaller.install(bundledScript: nil, into: root)) { error in
            XCTAssertEqual(error as? CLIInstaller.InstallError, .bundledScriptMissing)
        }
    }

    func testUninstallRemovesTheFile() throws {
        let binDirectory = root.appendingPathComponent("bin")
        let installed = try CLIInstaller.install(bundledScript: bundledScript, into: binDirectory)

        try CLIInstaller.uninstall(at: installed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installed.path))
        XCTAssertEqual(CLIInstaller.state(searchPaths: [binDirectory.path], bundledScript: bundledScript), .notInstalled)
    }

    // MARK: - バンドル同梱

    /// `plant.sh` が .app に入っていること。同期フォルダ任せの同梱なので、
    /// リソースから外れたら気付けるようテストで縛る。
    func testBundledScriptIsPresentInTheAppBundle() throws {
        let url = try XCTUnwrap(CLIInstaller.bundledScriptURL(), "plant.sh が .app に同梱されていない")
        let contents = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(contents.hasPrefix("#!/bin/zsh"))
        XCTAssertTrue(contents.contains("plant add"))
    }

    // MARK: - AppPlanter のものか

    /// 「元に戻す」で消してよいのは、同梱と同じ内容か、古い同梱スクリプトの目印を持つものだけ。
    func testRecognizesOnlyAppPlanterScripts() throws {
        let same = root.appendingPathComponent("same")
        try FileManager.default.copyItem(at: bundledScript, to: same)
        let older = root.appendingPathComponent("older")
        try "#!/bin/zsh\n\(CLIInstaller.appPlanterScriptMarker)\nold version\n".write(to: older, atomically: true, encoding: .utf8)
        let other = root.appendingPathComponent("other")
        try "#!/bin/sh\necho someone else's plant\n".write(to: other, atomically: true, encoding: .utf8)

        XCTAssertTrue(CLIInstaller.isAppPlanterScript(at: same, bundledScript: bundledScript))
        XCTAssertTrue(CLIInstaller.isAppPlanterScript(at: older, bundledScript: bundledScript))
        XCTAssertFalse(CLIInstaller.isAppPlanterScript(at: other, bundledScript: bundledScript))
        XCTAssertFalse(CLIInstaller.isAppPlanterScript(at: root.appendingPathComponent("missing"), bundledScript: bundledScript))
    }

    /// スクリプトが組み立てる URL のスキームと、パーサが受けるスキームの一致。
    /// 片方だけ変えると CLI が黙って効かなくなるので、ここで縛っておく。
    func testBundledScriptUsesTheSchemeTheParserAccepts() throws {
        let url = try XCTUnwrap(CLIInstaller.bundledScriptURL())
        let contents = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(
            contents.contains(CLIInstaller.appPlanterScriptMarker),
            "plant.sh のスキームが URLCommandParser.scheme と食い違っている"
        )
    }
}
