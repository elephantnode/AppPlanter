import XCTest
@testable import AppPlanter

/// 一時ファイルを hosts に見立てるバックエンド。権限ヘルパーと同じ `HostsFileUpdater` で書く。
nonisolated final class FileHostsBackend: HostsFileBackend, @unchecked Sendable {
    let url: URL
    private(set) var applyCount = 0
    /// 設定すると書き込みが失敗する（ヘルパー未承認などの再現）。
    var failure: HostsUpdateError?
    /// 読み取りから書き込みまでの間に割り込む処理（外部変更の再現）。
    var beforeApply: (() -> Void)?

    init(url: URL) {
        self.url = url
    }

    func read() throws -> Data {
        try Data(contentsOf: url)
    }

    func apply(entries: [HostsEntry], expectedDigest: String) async throws(HostsUpdateError) {
        beforeApply?()
        if let failure { throw failure }
        guard let current = try? Data(contentsOf: url) else { throw .unreadable }
        let updated = try HostsFileUpdater.updatedContents(of: current, expectedDigest: expectedDigest, entries: entries)
        do {
            try updated.write(to: url, options: .atomic)
        } catch {
            throw .writeFailed
        }
        applyCount += 1
    }
}

@MainActor
final class HostsStoreTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!
    private var directory: URL!
    private var backend: FileHostsBackend!

    private let original = HostsFileDocumentTests.fixture + "\n"
    private let appID = UUID()

    override func setUp() async throws {
        (suiteName, defaults) = TestDefaults.make("HostsStore")
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("HostsStoreTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("hosts")
        try Data(original.utf8).write(to: url)
        backend = FileHostsBackend(url: url)
    }

    override func tearDown() async throws {
        TestDefaults.tearDown(suiteName: suiteName, defaults: defaults)
        try? FileManager.default.removeItem(at: directory)
        backend = nil
        defaults = nil
        suiteName = nil
    }

    private func makeStore() -> HostsStore {
        HostsStore(defaults: defaults, backend: backend)
    }

    private func fileText() throws -> String {
        try String(contentsOf: backend.url, encoding: .utf8)
    }

    private func entry(_ address: String, _ hostname: String) -> HostsEntry {
        HostsEntry(address: address, hostname: hostname)
    }

    /// アプリのドメインを登録した状態のストア（まだ OFF）。
    private func makeStoreWithAppDomain(_ hostname: String = "myapp.test") async -> HostsStore {
        let store = makeStore()
        let saved = await store.setHostnames([hostname], forApp: appID)
        XCTAssertTrue(saved)
        return store
    }

    // MARK: - 永続化

    func testStartsEmptyAndInSync() {
        let store = makeStore()
        XCTAssertEqual(store.configuration, .empty)
        XCTAssertEqual(store.fileStatus, .inSync)
        XCTAssertEqual(store.fileText, original)
    }

    func testSavesAndLoadsConfiguration() async {
        let store = await makeStoreWithAppDomain()
        _ = await store.setAppDomain(appID, enabled: true)

        let reloaded = makeStore()
        XCTAssertEqual(reloaded.configuration, store.configuration)
        XCTAssertEqual(reloaded.fileStatus, .inSync)
    }

    /// 壊れた保存データを空の設定で上書きしない。
    func testCorruptDataIsLeftUntouched() {
        let corrupt = Data("not json".utf8)
        defaults.set(corrupt, forKey: HostsStore.userDefaultsKey)

        let store = makeStore()

        XCTAssertEqual(store.configuration, .empty)
        XCTAssertNotNil(store.persistenceError)
        XCTAssertEqual(defaults.data(forKey: HostsStore.userDefaultsKey), corrupt)
    }

    // MARK: - アプリのドメイン

    /// 登録だけでは hosts を書かない（OFF で作られる）。
    func testRegisteringDomainDoesNotWrite() async throws {
        _ = await makeStoreWithAppDomain()
        XCTAssertEqual(backend.applyCount, 0)
        XCTAssertEqual(try fileText(), original)
    }

    func testEnablingAndDisablingAppDomain() async throws {
        let store = await makeStoreWithAppDomain()

        let enabled = await store.setAppDomain(appID, enabled: true)
        XCTAssertTrue(enabled)
        XCTAssertEqual(HostsFileDocument.managedEntries(in: try fileText()), [
            entry("127.0.0.1", "myapp.test"), entry("::1", "myapp.test"),
        ])
        XCTAssertEqual(store.configuration.appDomain(for: appID)?.isEnabled, true)
        XCTAssertEqual(store.fileStatus, .inSync)

        let disabled = await store.setAppDomain(appID, enabled: false)
        XCTAssertTrue(disabled)
        XCTAssertEqual(try fileText(), original)
        XCTAssertEqual(backend.applyCount, 2)
    }

    /// 有効なドメインの名前を変えると、区画も書き換わる。
    func testRenamingEnabledDomainRewritesBlock() async throws {
        let store = await makeStoreWithAppDomain()
        _ = await store.setAppDomain(appID, enabled: true)
        _ = await store.setHostnames(["renamed.test"], forApp: appID)

        XCTAssertEqual(HostsFileDocument.managedEntries(in: try fileText())?.map(\.hostname), ["renamed.test", "renamed.test"])
    }

    // MARK: - グループ

    /// 排他グループの切り替えは 1 回の書き込みで済む。
    func testExclusiveSwitchWritesOnce() async throws {
        try XCTSkipUnless(HostsFeatures.exclusiveGroups, "「一つだけ有効」のグループは止めている（HostsFeatures）")
        let group = HostsGroup(name: "Projects", mode: .exclusive)
        let a = HostsProfile(groupID: group.id, name: "A", entries: [entry("127.0.0.1", "a.test")])
        let b = HostsProfile(groupID: group.id, name: "B", entries: [entry("127.0.0.1", "b.test")])
        let store = makeStore()
        _ = await store.commit { _ in HostsConfiguration(groups: [group], profiles: [a, b]) }
        XCTAssertEqual(backend.applyCount, 0)

        _ = await store.setProfile(a.id, enabled: true)
        _ = await store.setProfile(b.id, enabled: true)

        XCTAssertEqual(backend.applyCount, 2)
        XCTAssertEqual(HostsFileDocument.managedEntries(in: try fileText()), [entry("127.0.0.1", "b.test")])
        XCTAssertEqual(store.configuration.profiles.filter(\.isEnabled).map(\.name), ["B"])
    }

    /// 同時に来た切り替えは直列に処理される。後の適用が前の適用の書き込み前の内容を読んで
    /// 「外部変更」と誤判定したり、区画と設定が食い違ったりしない。
    func testConcurrentTogglesAreSerialized() async throws {
        let store = await makeStoreWithAppDomain()
        let other = UUID()
        _ = await store.setHostnames(["other.test"], forApp: other)

        async let first = store.setAppDomain(appID, enabled: true)
        async let second = store.setAppDomain(other, enabled: true)
        let results = await (first, second)

        XCTAssertTrue(results.0)
        XCTAssertTrue(results.1)
        XCTAssertEqual(backend.applyCount, 2)
        XCTAssertEqual(store.fileStatus, .inSync)
        XCTAssertEqual(Set(HostsFileDocument.managedEntries(in: try fileText())?.map(\.hostname) ?? []), ["myapp.test", "other.test"])
    }

    // MARK: - 失敗しても壊さない

    func testConflictBlocksWithoutWriting() async throws {
        // フィクスチャには `127.0.0.1 corp.test` があるので、別の IPv4 を求めると衝突する。
        let group = HostsGroup(name: "Common")
        let profile = HostsProfile(groupID: group.id, name: "Corp", entries: [entry("10.0.0.5", "corp.test")])
        let store = makeStore()
        _ = await store.commit { _ in HostsConfiguration(groups: [group], profiles: [profile]) }

        let enabled = await store.setProfile(profile.id, enabled: true)

        XCTAssertFalse(enabled)
        guard case .conflicts(let conflicts) = store.lastFailure else { return XCTFail("\(String(describing: store.lastFailure))") }
        XCTAssertEqual(conflicts.first?.hostname, "corp.test")
        XCTAssertEqual(store.configuration.profiles.first?.isEnabled, false)
        XCTAssertEqual(try fileText(), original)
    }

    /// 不正な行しか無いプロファイルも、「ON なのに何も書かれない」状態で確定させない。
    func testInvalidEntriesBlockEvenWithoutWrite() async {
        let group = HostsGroup(name: "Common")
        let profile = HostsProfile(groupID: group.id, name: "Bad", entries: [entry("127.0.0.1", "localhost")])
        let store = makeStore()
        _ = await store.commit { _ in HostsConfiguration(groups: [group], profiles: [profile]) }

        let enabled = await store.setProfile(profile.id, enabled: true)

        XCTAssertFalse(enabled)
        guard case .invalidEntries = store.lastFailure else { return XCTFail() }
        XCTAssertEqual(store.configuration.profiles.first?.isEnabled, false)
    }

    func testWriteFailureKeepsSwitchOff() async throws {
        let store = await makeStoreWithAppDomain()
        backend.failure = .helperUnavailable

        let enabled = await store.setAppDomain(appID, enabled: true)

        XCTAssertFalse(enabled)
        XCTAssertEqual(store.lastFailure, .update(.helperUnavailable))
        XCTAssertEqual(store.configuration.appDomain(for: appID)?.isEnabled, false)
        XCTAssertEqual(try fileText(), original)
    }

    /// hosts に影響しない編集は、ヘルパーが使えなくても確定できる。
    func testEditsNotAffectingFileDoNotNeedHelper() async {
        backend.failure = .helperUnavailable
        let store = makeStore()
        let group = HostsGroup(name: "Projects")

        let saved = await store.commit { _ in HostsConfiguration(groups: [group]) }

        XCTAssertTrue(saved)
        XCTAssertEqual(store.configuration.groups, [group])
    }

    /// 読んでから書くまでの間に他所で hosts が変わったら、上書きしない。
    func testExternalChangeDuringApplyIsDetected() async throws {
        let store = await makeStoreWithAppDomain()
        let edited = original + "127.0.0.1 someone-else.test\n"
        backend.beforeApply = { [url = backend.url] in try? Data(edited.utf8).write(to: url) }

        let enabled = await store.setAppDomain(appID, enabled: true)

        XCTAssertFalse(enabled)
        XCTAssertEqual(store.lastFailure, .update(.externallyModified))
        XCTAssertEqual(try fileText(), edited)
        XCTAssertEqual(store.configuration.appDomain(for: appID)?.isEnabled, false)
    }

    /// 区画が外部で書き換えられていたら、通常の切り替えでは上書きせず、再適用で戻せる。
    func testOutOfSyncBlockRequiresReapply() async throws {
        let store = await makeStoreWithAppDomain()
        _ = await store.setAppDomain(appID, enabled: true)
        let tampered = try fileText().replacingOccurrences(of: "::1\tmyapp.test\n", with: "")
        try Data(tampered.utf8).write(to: backend.url)
        store.refresh()
        XCTAssertEqual(store.fileStatus, .outOfSync(missing: [entry("::1", "myapp.test")], unexpected: []))

        let other = UUID()
        _ = await store.setHostnames(["other.test"], forApp: other)
        let enabled = await store.setAppDomain(other, enabled: true)
        XCTAssertFalse(enabled)
        XCTAssertEqual(store.lastFailure, .outOfSync)
        XCTAssertEqual(try fileText(), tampered)

        let reapplied = await store.reapply()
        XCTAssertTrue(reapplied)
        XCTAssertEqual(store.fileStatus, .inSync)
        XCTAssertNil(store.lastFailure)
    }

    func testBrokenMarkersBlockWriting() async throws {
        let broken = original + HostsFileDocument.beginMarker + "\n"
        try Data(broken.utf8).write(to: backend.url)
        let store = await makeStoreWithAppDomain()
        XCTAssertEqual(store.fileStatus, .brokenMarkers(.missingEnd))

        let enabled = await store.setAppDomain(appID, enabled: true)

        XCTAssertFalse(enabled)
        XCTAssertEqual(store.lastFailure, .brokenMarkers(.missingEnd))
        XCTAssertEqual(try fileText(), broken)
    }

    // MARK: - 全解除・削除・取り込み

    /// 全解除は AppPlanter の区画だけを取り除き、区画外は元のまま。
    func testDisableAllRemovesOnlyManagedBlock() async throws {
        let store = await makeStoreWithAppDomain()
        let group = HostsGroup(name: "Common")
        let profile = HostsProfile(groupID: group.id, name: "P", entries: [entry("127.0.0.1", "p.test")])
        _ = await store.commit { config in
            var config = config
            config.groups = [group]
            config.profiles = [profile]
            return config
        }
        _ = await store.setAppDomain(appID, enabled: true)
        _ = await store.setProfile(profile.id, enabled: true)
        XCTAssertNotEqual(try fileText(), original)

        let removed = await store.disableAllAndRemoveBlock()

        XCTAssertTrue(removed)
        XCTAssertEqual(try fileText(), original)
        XCTAssertEqual(store.configuration.appDomains.map(\.isEnabled), [false])
        XCTAssertEqual(store.configuration.profiles.map(\.isEnabled), [false])

        // 前回の状態に戻すと、同じ区画が書き直される。
        let restored = await store.restoreLastEnabled()
        XCTAssertTrue(restored)
        XCTAssertEqual(store.configuration.appDomains.map(\.isEnabled), [true])
        XCTAssertEqual(store.configuration.profiles.map(\.isEnabled), [true])
        XCTAssertNil(store.configuration.lastEnabled)
        XCTAssertTrue(try fileText().contains("p.test"))
        XCTAssertEqual(store.fileStatus, .inSync)
    }

    func testRemovingAppRemovesItsDomain() async throws {
        let store = await makeStoreWithAppDomain()
        _ = await store.setAppDomain(appID, enabled: true)

        await store.removeApp(appID)

        XCTAssertNil(store.configuration.appDomain(for: appID))
        XCTAssertEqual(try fileText(), original)
    }

    /// hosts へ反映できなくても、削除したアプリのドメインは設定から消える。残った行は食い違いとして見える。
    func testRemovingAppWhenWriteFailsStillRemovesSetting() async {
        let store = await makeStoreWithAppDomain()
        _ = await store.setAppDomain(appID, enabled: true)
        backend.failure = .helperUnavailable

        await store.removeApp(appID)

        XCTAssertNil(store.configuration.appDomain(for: appID))
        guard case .outOfSync(_, let unexpected) = store.fileStatus else { return XCTFail() }
        XCTAssertEqual(unexpected.count, 2)
    }

    /// 取り込みは書き込まない。
    func testReplacingConfigurationDoesNotWrite() async throws {
        let store = makeStore()
        let imported = HostsConfiguration(appDomains: [AppDomainBinding(appID: appID, hostnames: ["myapp.test"])])

        store.replaceConfigurationWithoutApplying(imported)

        XCTAssertEqual(store.configuration, imported)
        XCTAssertEqual(backend.applyCount, 0)
        XCTAssertEqual(store.fileStatus, .inSync)
        XCTAssertEqual(makeStore().configuration, imported)
    }
}
