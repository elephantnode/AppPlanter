import XCTest
@testable import AppPlanter

final class HostsFileDocumentTests: XCTestCase {

    /// 実機の /etc/hosts と同じ構造（既定行、Docker Desktop の区画、手書きのコメントと行、
    /// 空行、末尾の改行なし）を持つフィクスチャ。名前は架空のもの。
    static let fixture = """
    # ----------------------------
    # Default
    ##
    # Host Database
    #
    # localhost is used to configure the loopback interface
    # when the system is booting.  Do not change this entry.
    ##
    127.0.0.1\tlocalhost
    255.255.255.255\tbroadcasthost
    ::1             localhost
    # Added by Docker Desktop
    # To allow the same kube context to work on the host and the container:
    127.0.0.1 kubernetes.docker.internal
    # End of section


    # ============================
    # Docker

    # ----------------------------
    # proto-site
    127.0.0.1 alpha.proto
    127.0.0.1 beta.proto t1.beta.proto
    # corporate
    127.0.0.1 corp.test
    """

    private let begin = HostsFileDocument.beginMarker
    private let end = HostsFileDocument.endMarker

    private func entry(_ address: String, _ hostname: String) -> HostsEntry {
        HostsEntry(address: address, hostname: hostname)
    }

    // MARK: - blockState

    func testFixtureHasNoBlock() {
        XCTAssertEqual(HostsFileDocument.blockState(in: Self.fixture), .absent)
    }

    func testDetectsBlockRange() {
        let text = "a\n\(begin)\n127.0.0.1\tx.test\n\(end)\n"
        XCTAssertEqual(HostsFileDocument.blockState(in: text), .present(1...3))
    }

    func testDetectsMissingEnd() {
        XCTAssertEqual(HostsFileDocument.blockState(in: "\(begin)\n127.0.0.1 x.test\n"), .broken(.missingEnd))
    }

    func testDetectsMissingBegin() {
        XCTAssertEqual(HostsFileDocument.blockState(in: "127.0.0.1 x.test\n\(end)\n"), .broken(.missingBegin))
    }

    func testDetectsDuplicatedMarkers() {
        let text = "\(begin)\n\(end)\n\(begin)\n\(end)\n"
        XCTAssertEqual(HostsFileDocument.blockState(in: text), .broken(.duplicated))
    }

    func testDetectsEndBeforeBegin() {
        XCTAssertEqual(HostsFileDocument.blockState(in: "\(end)\n\(begin)\n"), .broken(.endBeforeBegin))
    }

    // MARK: - 読み取り

    func testUnmanagedEntriesSplitMultipleHostnamesAndSkipComments() {
        let entries = HostsFileDocument.unmanagedEntries(in: Self.fixture)
        XCTAssertTrue(entries.contains(entry("127.0.0.1", "beta.proto")))
        XCTAssertTrue(entries.contains(entry("127.0.0.1", "t1.beta.proto")))
        XCTAssertTrue(entries.contains(entry("::1", "localhost")))
        XCTAssertFalse(entries.contains { $0.hostname.hasPrefix("#") })
        XCTAssertEqual(entries.count, 8)
    }

    func testManagedAndUnmanagedEntriesAreSeparated() throws {
        let text = try HostsFileDocument.replacingManagedBlock(
            in: Self.fixture,
            with: [entry("127.0.0.1", "app.test")]
        )
        XCTAssertEqual(HostsFileDocument.managedEntries(in: text), [entry("127.0.0.1", "app.test")])
        XCTAssertFalse(HostsFileDocument.unmanagedEntries(in: text).contains(entry("127.0.0.1", "app.test")))
    }

    func testManagedEntriesIsNilWhenBroken() {
        XCTAssertNil(HostsFileDocument.managedEntries(in: "\(begin)\n"))
    }

    // MARK: - 書き換え

    /// 末尾に改行の無いファイルにも区画を足せる。区画外の行は 1 文字も変えない。
    func testInsertKeepsEverythingOutsideBlock() throws {
        let text = try HostsFileDocument.replacingManagedBlock(
            in: Self.fixture,
            with: [entry("127.0.0.1", "app.test"), entry("::1", "app.test")]
        )
        XCTAssertTrue(text.hasPrefix(Self.fixture + "\n"))
        XCTAssertTrue(text.hasSuffix("\(begin)\n127.0.0.1\tapp.test\n::1\tapp.test\n\(end)\n"))
    }

    /// 適用して全解除すると、元のファイルに戻る（末尾改行がある場合は完全一致）。
    func testInsertThenRemoveRoundTrips() throws {
        let original = Self.fixture + "\n"
        let applied = try HostsFileDocument.replacingManagedBlock(in: original, with: [entry("127.0.0.1", "app.test")])
        XCTAssertEqual(applied, original + "\(begin)\n127.0.0.1\tapp.test\n\(end)\n")
        XCTAssertEqual(try HostsFileDocument.removingManagedBlock(in: applied), original)
    }

    /// 末尾改行の無いファイルは、解除後に改行が 1 つ増えるだけで内容は変わらない。
    func testRoundTripWithoutTrailingNewlineOnlyAddsNewline() throws {
        let applied = try HostsFileDocument.replacingManagedBlock(in: Self.fixture, with: [entry("127.0.0.1", "app.test")])
        XCTAssertEqual(try HostsFileDocument.removingManagedBlock(in: applied), Self.fixture + "\n")
    }

    /// 既存の区画は位置を保ったまま中身だけ差し替える。後ろの行は動かない。
    func testReplaceKeepsBlockPosition() throws {
        let text = "a\n\(begin)\n127.0.0.1\told.test\n\(end)\nz\n"
        let replaced = try HostsFileDocument.replacingManagedBlock(in: text, with: [entry("127.0.0.1", "new.test")])
        XCTAssertEqual(replaced, "a\n\(begin)\n127.0.0.1\tnew.test\n\(end)\nz\n")
    }

    func testEmptyEntriesRemoveBlock() throws {
        let text = "a\n\(begin)\n127.0.0.1\told.test\n\(end)\nz\n"
        XCTAssertEqual(try HostsFileDocument.replacingManagedBlock(in: text, with: []), "a\nz\n")
    }

    func testEmptyEntriesOnFileWithoutBlockChangesNothing() throws {
        XCTAssertEqual(try HostsFileDocument.replacingManagedBlock(in: Self.fixture, with: []), Self.fixture)
    }

    func testInsertIntoEmptyFile() throws {
        let text = try HostsFileDocument.replacingManagedBlock(in: "", with: [entry("127.0.0.1", "app.test")])
        XCTAssertEqual(text, "\(begin)\n127.0.0.1\tapp.test\n\(end)\n")
    }

    /// CRLF のファイルでは、足す行も CRLF にする。既存行の改行コードは変えない。
    func testPreservesCRLF() throws {
        let original = "127.0.0.1 localhost\r\n"
        let applied = try HostsFileDocument.replacingManagedBlock(in: original, with: [entry("127.0.0.1", "app.test")])
        XCTAssertEqual(applied, "127.0.0.1 localhost\r\n\(begin)\r\n127.0.0.1\tapp.test\r\n\(end)\r\n")
        XCTAssertEqual(HostsFileDocument.blockState(in: applied), .present(1...3))
        XCTAssertEqual(try HostsFileDocument.removingManagedBlock(in: applied), original)
    }

    /// マーカーが壊れていたら、どこが自分の区画か分からないので書き換えない。
    func testRefusesToEditBrokenMarkers() {
        XCTAssertThrowsError(
            try HostsFileDocument.replacingManagedBlock(in: "\(begin)\n127.0.0.1 x.test\n", with: [])
        ) { error in
            XCTAssertEqual(error as? HostsFileDocument.EditError, .brokenMarkers(.missingEnd))
        }
    }

    // MARK: - digest

    func testDigestChangesWithContent() {
        let a = HostsFileDocument.digest(of: Data("a".utf8))
        XCTAssertEqual(a.count, 64)
        XCTAssertEqual(a, HostsFileDocument.digest(of: Data("a".utf8)))
        XCTAssertNotEqual(a, HostsFileDocument.digest(of: Data("b".utf8)))
    }
}
