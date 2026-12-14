import XCTest
@testable import AppPlanter

/// 開発用ではない hosts の行は、書く前に見せて確かめる（Claude Security の F8）。
final class HostsWriteReviewTests: XCTestCase {
    private func entry(_ address: String, _ hostname: String) -> HostsEntry {
        HostsEntry(address: address, hostname: hostname)
    }

    func testDevelopmentLinesNeedNoConfirmation() {
        let entries = [entry("127.0.0.1", "myapp.test"), entry("::1", "api.localhost"), entry("192.168.1.5", "nas.home.arpa")]
        XCTAssertEqual(HostsWriteReview.entriesNeedingConfirmation(entries, alreadyWritten: []), [])
    }

    /// 実在の名前は、ループバックに向けるだけでも名前を潰せる。公開アドレスはどの名前でも確かめる。
    func testRealNamesAndPublicAddressesNeedConfirmation() {
        let entries = [
            entry("203.0.113.9", "github.com"),
            entry("127.0.0.1", "swscan.apple.com"),
            entry("192.168.1.50", "staging.example.com"),
            entry("203.0.113.9", "myapp.test"),
            entry("127.0.0.1", "myapp.test"),
        ]
        XCTAssertEqual(HostsWriteReview.entriesNeedingConfirmation(entries, alreadyWritten: []), Array(entries.prefix(4)))
    }

    /// すでに書かれている行は、もう一度は聞かない。大文字小文字と重複は区別しない。
    func testLinesAlreadyWrittenAreNotAskedAgain() {
        let written = [entry("192.168.1.50", "staging.example.com")]
        let entries = [entry("192.168.1.50", "Staging.Example.com"), entry("10.0.0.1", "intra.example.com"),
                       entry("10.0.0.1", "INTRA.example.com")]
        XCTAssertEqual(HostsWriteReview.entriesNeedingConfirmation(entries, alreadyWritten: written), [entries[1]])
    }

    /// 確かめる行は省かずに見せる。省いた行も書かれるので、21 行目以降に本命を置けば通ってしまう。
    func testDisplayLinesShowEveryEntry() {
        let entries = (1...25).map { entry("10.0.0.\($0)", "host\($0).example.com") }
        let lines = HostsWriteReview.displayLines(entries)
        XCTAssertEqual(lines.count, 25)
        XCTAssertEqual(lines.first, "10.0.0.1  host1.example.com")
        XCTAssertEqual(lines.last, "10.0.0.25  host25.example.com")
    }
}

/// 設定に仕込まれた行が、メニューバーの切り替えなどで黙って書かれないこと。
@MainActor
final class HostsWriteConfirmationTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var directory: URL!
    private var backend: FileHostsBackend!
    private let original = HostsFileDocumentTests.fixture + "\n"

    override func setUp() async throws {
        (suiteName, defaults) = TestDefaults.make("HostsWriteConfirmation")
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("HostsWriteConfirmation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("hosts")
        try Data(original.utf8).write(to: url)
        backend = FileHostsBackend(url: url)
    }

    override func tearDown() async throws {
        TestDefaults.tearDown(suiteName: suiteName, defaults: defaults)
        try? FileManager.default.removeItem(at: directory)
    }

    /// 別のプロセスが `defaults write` で、オフのプロファイルに行を足した状態を作る。
    private func plant(_ entries: [HostsEntry]) throws -> HostsProfile {
        let group = HostsGroup(name: "Common")
        let profile = HostsProfile(groupID: group.id, name: "staging", entries: entries)
        let configuration = HostsConfiguration(groups: [group], profiles: [profile])
        defaults.set(try JSONEncoder().encode(configuration), forKey: HostsStore.userDefaultsKey)
        return profile
    }

    private func fileText() throws -> String {
        try String(contentsOf: backend.url, encoding: .utf8)
    }

    func testPlantedLineIsShownAndNotWrittenWhenDeclined() async throws {
        let planted = HostsEntry(address: "203.0.113.9", hostname: "github.com")
        let profile = try plant([HostsEntry(address: "127.0.0.1", hostname: "staging.test"), planted])
        let store = HostsStore(defaults: defaults, backend: backend)
        var asked: [[HostsEntry]] = []
        store.confirmNewEntries = { asked.append($0); return false }

        let enabled = await store.setProfile(profile.id, enabled: true)

        XCTAssertFalse(enabled)
        XCTAssertEqual(asked, [[planted]])
        XCTAssertEqual(try fileText(), original)
        XCTAssertEqual(backend.applyCount, 0)
        XCTAssertEqual(store.configuration.profiles.first?.isEnabled, false)
        // 取りやめたのは利用者なので、失敗のアラートは重ねない。
        XCTAssertNil(store.lastFailure)
    }

    func testConfirmedLineIsWritten() async throws {
        let profile = try plant([HostsEntry(address: "192.168.1.50", hostname: "staging.example.com")])
        let store = HostsStore(defaults: defaults, backend: backend)
        store.confirmNewEntries = { _ in true }

        let enabled = await store.setProfile(profile.id, enabled: true)

        XCTAssertTrue(enabled)
        XCTAssertTrue(try fileText().contains("192.168.1.50\tstaging.example.com"))
        XCTAssertEqual(store.configuration.profiles.first?.isEnabled, true)
    }

    /// 開発用の行だけなら聞かない。ふだんの切り替えは今までどおり。
    func testDevelopmentLinesAreWrittenWithoutAsking() async throws {
        let profile = try plant([HostsEntry(address: "127.0.0.1", hostname: "staging.test")])
        let store = HostsStore(defaults: defaults, backend: backend)
        var askCount = 0
        store.confirmNewEntries = { _ in askCount += 1; return false }

        let enabled = await store.setProfile(profile.id, enabled: true)

        XCTAssertTrue(enabled)
        XCTAssertEqual(askCount, 0)
        XCTAssertTrue(try fileText().contains("127.0.0.1\tstaging.test"))
    }

    /// たくさんの行の後ろに仕込んだ行も、確認の画面に並ぶ。見せた行と書く行が一致する。
    func testLineHiddenBehindManyLinesIsShown() async throws {
        let filler = (1...25).map { HostsEntry(address: "192.168.1.\($0)", hostname: "svc\($0).example.com") }
        let planted = HostsEntry(address: "203.0.113.9", hostname: "github.com")
        let profile = try plant(filler + [planted])
        let store = HostsStore(defaults: defaults, backend: backend)
        var shown: [String] = []
        store.confirmNewEntries = { shown = HostsWriteReview.displayLines($0); return true }

        let enabled = await store.setProfile(profile.id, enabled: true)

        XCTAssertTrue(enabled)
        XCTAssertEqual(shown.count, 26)
        XCTAssertTrue(shown.contains("203.0.113.9  github.com"))
        for line in shown {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            XCTAssertTrue(try fileText().contains("\(parts[0])\t\(parts[1])"), line)
        }
    }

    /// 確認の画面がつながっていなければ、確かめる必要のある行は書かない。
    func testLinesNeedingConfirmationAreNotWrittenWithoutAConfirmation() async throws {
        let profile = try plant([HostsEntry(address: "203.0.113.9", hostname: "github.com")])
        let store = HostsStore(defaults: defaults, backend: backend)

        let enabled = await store.setProfile(profile.id, enabled: true)

        XCTAssertFalse(enabled)
        XCTAssertEqual(try fileText(), original)
        XCTAssertEqual(backend.applyCount, 0)
        XCTAssertEqual(store.configuration.profiles.first?.isEnabled, false)
    }

    /// 開発用の行だけなら、確認の画面がつながっていなくても今までどおり書く。
    func testDevelopmentLinesAreWrittenWithoutAConfirmation() async throws {
        let profile = try plant([HostsEntry(address: "127.0.0.1", hostname: "staging.test")])
        let store = HostsStore(defaults: defaults, backend: backend)

        let enabled = await store.setProfile(profile.id, enabled: true)

        XCTAssertTrue(enabled)
        XCTAssertTrue(try fileText().contains("127.0.0.1\tstaging.test"))
    }

    /// 有効なプロファイルの編集でも聞く。編集シートは取りやめたことを受け取り、シートを開いたままにできる。
    func testEditSheetPathReportsTheDeclinedWrite() async throws {
        let profile = try plant([HostsEntry(address: "127.0.0.1", hostname: "staging.test")])
        let store = HostsStore(defaults: defaults, backend: backend)
        store.confirmNewEntries = { _ in false }
        let enabled = await store.setProfile(profile.id, enabled: true)
        XCTAssertTrue(enabled)
        let before = try fileText()

        var edited = profile
        edited.entries.append(HostsEntry(address: "203.0.113.9", hostname: "github.com"))
        let failure = await store.attempt { HostsConfigurationEditing.savingProfile(edited, in: $0) }

        XCTAssertEqual(failure, .notConfirmed)
        XCTAssertEqual(try fileText(), before)
        XCTAssertEqual(store.configuration.profiles.first?.entries.count, 1)
    }
}
