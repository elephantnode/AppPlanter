import XCTest
@testable import AppPlanter

final class RegistryPersistenceTests: XCTestCase {

    func testBackupFileNameIsStableForAGivenKeyAndDate() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let name = RegistryPersistence.backupFileName(for: "registeredDevApps", at: date)

        XCTAssertTrue(name.hasPrefix("registeredDevApps-"))
        XCTAssertTrue(name.hasSuffix(".json"))
        XCTAssertEqual(name, RegistryPersistence.backupFileName(for: "registeredDevApps", at: date))
    }

    func testBackupFileNameDiffersByTimestamp() {
        let first = RegistryPersistence.backupFileName(for: "k", at: Date(timeIntervalSince1970: 1_700_000_000))
        let second = RegistryPersistence.backupFileName(for: "k", at: Date(timeIntervalSince1970: 1_700_000_060))
        XCTAssertNotEqual(first, second)
    }

    func testBackUpCorruptDataWritesFileThatCanBeReadBack() throws {
        let payload = Data([0x00, 0x01, 0x02, 0x03])
        let key = "testKey-\(UUID().uuidString)"

        let url = try XCTUnwrap(RegistryPersistence.backUpCorruptData(payload, for: key))
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertEqual(try Data(contentsOf: url), payload)
    }

    func testLoadFailureMessageIncludesBackupPath() {
        let error = NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "boom"])
        let url = URL(fileURLWithPath: "/tmp/backup.json")

        let message = RegistryPersistence.loadFailureMessage("Summary.", error: error, backupURL: url)

        XCTAssertTrue(message.contains("Summary."))
        XCTAssertTrue(message.contains("boom"))
        XCTAssertTrue(message.contains("/tmp/backup.json"))
    }

    func testLoadFailureMessageOmitsBackupSectionWhenBackupFailed() {
        let error = NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "boom"])

        let message = RegistryPersistence.loadFailureMessage("Summary.", error: error, backupURL: nil)

        XCTAssertTrue(message.contains("boom"))
        XCTAssertFalse(message.contains("backup copy"))
    }
}
