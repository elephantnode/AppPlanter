import XCTest
@testable import AppPlanter

/// `~/.appplanter` の下のログとバックアップを、同じ Mac の別アカウントから読めないようにする（F4、F6、F9）。
/// 本物の `~/.appplanter` には触れず、一時フォルダで確かめる。
final class PrivateFilesTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppPlanterPrivateFiles-\(UUID().uuidString)")
            .appendingPathComponent(".appplanter", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    private func permissions(_ url: URL) throws -> Int {
        let value = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        return try XCTUnwrap(value).intValue & 0o777
    }

    func testNewDirectoryAndItsParentAreOwnerOnly() throws {
        let logs = root.appendingPathComponent("logs", isDirectory: true)
        try PrivateFiles.prepareDirectory(logs)
        XCTAssertEqual(try permissions(logs), 0o700)
        XCTAssertEqual(try permissions(root), 0o700)
    }

    /// 前のバージョンが 0755 で作ったフォルダも、使うときに直す。
    func testExistingOpenDirectoryIsTightened() throws {
        let backups = root.appendingPathComponent("backups", isDirectory: true)
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o755])
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        try PrivateFiles.prepareDirectory(backups)
        XCTAssertEqual(try permissions(backups), 0o700)
        XCTAssertEqual(try permissions(root), 0o700)
    }

    func testFilesAreOwnerOnlyEvenWhenTheyExisted() throws {
        try PrivateFiles.prepareDirectory(root)
        let log = root.appendingPathComponent("site.log")
        try Data("old".utf8).write(to: log)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
        XCTAssertTrue(PrivateFiles.createFile(at: log))
        XCTAssertEqual(try permissions(log), 0o600)
        XCTAssertEqual(try Data(contentsOf: log), Data())

        let backup = root.appendingPathComponent("settings.json")
        XCTAssertTrue(PrivateFiles.createFile(at: backup, contents: Data("{}".utf8)))
        XCTAssertEqual(try permissions(backup), 0o600)
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), "{}")
    }

    /// 起動時の直しは、あるフォルダだけを閉じ、無いものは作らない。
    func testTightenExistingClosesOnlyWhatExists() throws {
        let logs = root.appendingPathComponent("logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o755])
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        PrivateFiles.tightenExisting(root: root)
        XCTAssertEqual(try permissions(root), 0o700)
        XCTAssertEqual(try permissions(logs), 0o700)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("backups").path))

        let missing = root.deletingLastPathComponent().appendingPathComponent("missing")
        PrivateFiles.tightenExisting(root: missing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
    }

    /// 壊れたデータの退避ファイルも本人だけが読める（テストでは一時フォルダに書かれる）。
    func testCorruptDataBackupIsOwnerOnly() throws {
        let url = try XCTUnwrap(RegistryPersistence.backUpCorruptData(Data("broken".utf8), for: "privateFilesTest"))
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(try permissions(url), 0o600)
        XCTAssertEqual(try permissions(url.deletingLastPathComponent()), 0o700)
    }
}
