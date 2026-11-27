import XCTest
@testable import AppPlanter

final class FolderAccessTests: XCTestCase {
    func testReadableAndMissingFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertEqual(FolderAccess.status(of: root.path), .readable)
        XCTAssertEqual(FolderAccess.status(of: root.appendingPathComponent("missing").path), .unreadable)
    }

    /// 所有者の権限が無いだけのフォルダを、プライバシーの設定のせいにしない。
    func testOrdinaryPermissionIsNotPrivacy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o000])
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: root)
        }
        XCTAssertEqual(FolderAccess.status(of: root.path), .unreadable)
    }

    func testOnlyEPERMMeansPrivacy() {
        XCTAssertEqual(FolderAccess.status(forErrno: EPERM), .blockedByPrivacy)
        for code in [EACCES, ENOENT, ENOTDIR, EMFILE] {
            XCTAssertEqual(FolderAccess.status(forErrno: code), .unreadable)
        }
    }

    func testOutputHints() {
        XCTAssertTrue(FolderAccess.suggestsBlocking(in: "shell-init: error retrieving current directory: getcwd: Operation not permitted"))
        XCTAssertTrue(FolderAccess.suggestsBlocking(in: "Error: EPERM: operation not permitted, scandir"))
        XCTAssertFalse(FolderAccess.suggestsBlocking(in: "Permission denied"))
        XCTAssertFalse(FolderAccess.suggestsBlocking(in: "ready on http://localhost:3000"))
    }

    func testSettingsURL() {
        XCTAssertEqual(FolderAccess.settingsURL.scheme, "x-apple.systempreferences")
    }

    /// 確認画面に出る説明文が、英語と日本語の両方で製品に入っている。
    func testUsageDescriptionsAreBundledInBothLanguages() throws {
        let keys = ["NSDesktopFolderUsageDescription", "NSDocumentsFolderUsageDescription", "NSDownloadsFolderUsageDescription",
                    "NSFileProviderDomainUsageDescription", "NSNetworkVolumesUsageDescription", "NSRemovableVolumesUsageDescription",
                    "NSLocalNetworkUsageDescription"]
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        func table(_ language: String) throws -> [String: String] {
            let url = try XCTUnwrap(Bundle.main.url(forResource: "InfoPlist", withExtension: "strings", subdirectory: nil, localization: language))
            return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String])
        }
        let english = try table("en"), japanese = try table("ja")
        for key in keys {
            let base = try XCTUnwrap(info[key] as? String, key)
            XCTAssertEqual(english[key], base, key)
            XCTAssertNotEqual(try XCTUnwrap(japanese[key], key), base, key)
        }
    }
}
