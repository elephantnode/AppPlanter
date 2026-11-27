import XCTest
@testable import AppPlanter

final class SettingsBackupHostsTests: XCTestCase {

    private let preferences = SettingsArchive.Preferences(showWindowAtLaunch: false, notifyOnCrash: true, notifyOnStart: true)

    private func makeArchive(apps: [DevApp] = [], hosts: HostsConfiguration?) -> SettingsArchive {
        SettingsBackup.makeArchive(
            apps: apps,
            groups: [],
            editors: [],
            preferredTerminal: nil,
            preferences: preferences,
            hosts: hosts,
            appVersion: "1.0.0",
            at: Date(timeIntervalSince1970: 0)
        )
    }

    private func entry(_ hostname: String) -> HostsEntry {
        HostsEntry(address: "127.0.0.1", hostname: hostname)
    }

    // MARK: - 書き出しと読み込み

    func testHostsRoundTripThroughArchive() throws {
        let app = DevApp(name: "Web", workingDirectory: "/tmp/web", shellCommand: "npm run dev")
        let group = HostsGroup(name: "Projects", mode: .exclusive)
        let hosts = HostsConfiguration(
            appDomains: [AppDomainBinding(appID: app.id, hostnames: ["web.test"], isEnabled: true)],
            groups: [group],
            profiles: [HostsProfile(groupID: group.id, name: "A", entries: [entry("a.test")], isEnabled: true)]
        )
        let decoded = try SettingsBackup.decode(try SettingsBackup.encode(makeArchive(apps: [app], hosts: hosts)))

        // 書き出しは状態ごと残す。無効にするのは取り込むとき。
        XCTAssertEqual(decoded.hosts, hosts)
        XCTAssertEqual(decoded.schemaVersion, 2)
    }

    /// hosts を持たない既存のファイルも読める。
    func testArchiveWithoutHostsDecodes() throws {
        let data = try SettingsBackup.encode(makeArchive(hosts: nil))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"hosts\""))
        XCTAssertNil(try SettingsBackup.decode(data).hosts)
    }

    // MARK: - 取り込み

    /// 取り込んだ項目はすべて OFF。ファイルを読んだだけで /etc/hosts が変わらないように。
    func testImportedItemsAreDisabled() {
        let app = DevApp(name: "Web", workingDirectory: "/tmp/web", shellCommand: "npm run dev")
        let group = HostsGroup(name: "Projects")
        let hosts = HostsConfiguration(
            appDomains: [AppDomainBinding(appID: app.id, hostnames: ["web.test"], isEnabled: true)],
            groups: [group],
            profiles: [HostsProfile(groupID: group.id, name: "A", entries: [entry("a.test")], isEnabled: true)]
        )

        let outcome = SettingsBackup.apply(makeArchive(apps: [app], hosts: hosts), to: .init(), mode: .merge)

        XCTAssertEqual(outcome.hosts.appDomains.map(\.isEnabled), [false])
        XCTAssertEqual(outcome.hosts.profiles.map(\.isEnabled), [false])
        XCTAssertEqual(outcome.hosts.groups, [group])
        XCTAssertEqual(outcome.summary.addedHostsItems, 3)
    }

    /// 結合では既存の状態（ON のものを含む）を保ち、同名グループ・同名プロファイルは畳む。
    func testMergeKeepsExistingAndFoldsDuplicates() {
        let existingGroup = HostsGroup(name: "Projects")
        let existingProfile = HostsProfile(groupID: existingGroup.id, name: "A", entries: [entry("a.test")], isEnabled: true)
        let current = HostsConfiguration(groups: [existingGroup], profiles: [existingProfile])

        let incomingGroup = HostsGroup(name: " projects ")
        let incoming = HostsConfiguration(groups: [incomingGroup], profiles: [
            HostsProfile(groupID: incomingGroup.id, name: "a", entries: [entry("other.test")]),
            HostsProfile(groupID: incomingGroup.id, name: "B", entries: [entry("b.test")], isEnabled: true),
        ])

        let outcome = SettingsBackup.apply(makeArchive(hosts: incoming), to: .init(hosts: current), mode: .merge)

        XCTAssertEqual(outcome.hosts.groups, [existingGroup])
        XCTAssertEqual(outcome.hosts.profiles.map(\.name), ["A", "B"])
        XCTAssertEqual(outcome.hosts.profiles.map(\.groupID), [existingGroup.id, existingGroup.id])
        XCTAssertEqual(outcome.hosts.profiles.map(\.isEnabled), [true, false])
        XCTAssertEqual(outcome.summary.addedHostsItems, 1)
        XCTAssertEqual(outcome.summary.skippedHostsItems, 2)
    }

    /// 既存アプリに畳まれたアプリのドメインは、生き残った側の id に付け替える。
    func testAppDomainFollowsFoldedApp() {
        let existingApp = DevApp(name: "Web", workingDirectory: "/tmp/web", shellCommand: "npm run dev")
        let incomingApp = DevApp(name: "web", workingDirectory: "/tmp/web/", shellCommand: "npm run dev")
        let incoming = HostsConfiguration(appDomains: [AppDomainBinding(appID: incomingApp.id, hostnames: ["web.test"], isEnabled: true)])

        let outcome = SettingsBackup.apply(
            makeArchive(apps: [incomingApp], hosts: incoming),
            to: .init(apps: [existingApp]),
            mode: .merge
        )

        XCTAssertEqual(outcome.apps.map(\.id), [existingApp.id])
        XCTAssertEqual(outcome.hosts.appDomains, [AppDomainBinding(appID: existingApp.id, hostnames: ["web.test"], isEnabled: false)])
    }

    /// すでにドメインを持つアプリには上書きしない。
    func testExistingAppDomainWins() {
        let app = DevApp(name: "Web", workingDirectory: "/tmp/web", shellCommand: "npm run dev")
        let current = HostsConfiguration(appDomains: [AppDomainBinding(appID: app.id, hostnames: ["mine.test"], isEnabled: true)])
        let incoming = HostsConfiguration(appDomains: [AppDomainBinding(appID: app.id, hostnames: ["theirs.test"])])

        let outcome = SettingsBackup.apply(makeArchive(apps: [app], hosts: incoming), to: .init(apps: [app], hosts: current), mode: .merge)

        XCTAssertEqual(outcome.hosts.appDomains, current.appDomains)
        XCTAssertEqual(outcome.summary.skippedHostsItems, 1)
    }

    /// 取り込み後に存在しないアプリのドメインは落とす。
    func testDropsDomainsOfMissingApps() {
        let incoming = HostsConfiguration(appDomains: [AppDomainBinding(appID: UUID(), hostnames: ["ghost.test"])])
        let outcome = SettingsBackup.apply(makeArchive(hosts: incoming), to: .init(), mode: .merge)
        XCTAssertEqual(outcome.hosts.appDomains, [])
    }

    /// 置換では、ファイルの hosts 設定（すべて OFF）にそろえる。
    func testReplaceUsesArchiveHosts() {
        let currentGroup = HostsGroup(name: "Old")
        let current = HostsConfiguration(groups: [currentGroup])
        let incomingGroup = HostsGroup(name: "New")

        let outcome = SettingsBackup.apply(
            makeArchive(hosts: HostsConfiguration(groups: [incomingGroup])),
            to: .init(hosts: current),
            mode: .replace
        )

        XCTAssertEqual(outcome.hosts.groups, [incomingGroup])
    }

    /// hosts を持たない古いファイルで置換しても、現在の hosts 設定は残す（存在しなくなったアプリの分は落とす）。
    func testReplaceWithOldFileKeepsCurrentHosts() {
        let keptApp = DevApp(name: "Web", workingDirectory: "/tmp/web", shellCommand: "npm run dev")
        let group = HostsGroup(name: "Projects")
        let current = HostsConfiguration(
            appDomains: [
                AppDomainBinding(appID: keptApp.id, hostnames: ["web.test"], isEnabled: true),
                AppDomainBinding(appID: UUID(), hostnames: ["gone.test"], isEnabled: true),
            ],
            groups: [group]
        )

        let outcome = SettingsBackup.apply(
            makeArchive(apps: [keptApp], hosts: nil),
            to: .init(apps: [keptApp], hosts: current),
            mode: .replace
        )

        XCTAssertEqual(outcome.hosts.groups, [group])
        XCTAssertEqual(outcome.hosts.appDomains.map(\.hostnames), [["web.test"]])
        XCTAssertEqual(outcome.hosts.appDomains.first?.isEnabled, true)
    }

    // MARK: - ON だった項目

    /// ファイルで ON だった項目は、OFF で取り込んだうえで「前回の状態」に残す。
    /// 「前回の状態に戻す」1 回で、書き出したときの状態に戻せる。
    func testEnabledItemsBecomeRestorable() {
        let app = DevApp(name: "Web", workingDirectory: "/tmp/web", shellCommand: "npm run dev")
        let group = HostsGroup(name: "Projects")
        let on = HostsProfile(groupID: group.id, name: "A", entries: [entry("a.test")], isEnabled: true)
        let off = HostsProfile(groupID: group.id, name: "B", entries: [entry("b.test")])
        let hosts = HostsConfiguration(
            appDomains: [AppDomainBinding(appID: app.id, hostnames: ["web.test"], isEnabled: true)],
            groups: [group],
            profiles: [on, off]
        )

        let outcome = SettingsBackup.apply(makeArchive(apps: [app], hosts: hosts), to: .init(), mode: .replace)

        XCTAssertTrue(outcome.hosts.isAllOff)
        XCTAssertEqual(outcome.hosts.lastEnabled, HostsEnabledSnapshot(appIDs: [app.id], profileIDs: [on.id]))
        XCTAssertTrue(outcome.hosts.canRestoreLastEnabled)
        XCTAssertEqual(outcome.summary.restorableHostsItems, 2)

        let restored = HostsConfigurationEditing.restoringLastEnabled(outcome.hosts)
        XCTAssertEqual(restored.appDomains.map(\.isEnabled), [true])
        XCTAssertEqual(restored.profiles.map(\.isEnabled), [true, false])
    }

    /// 「すべて解除」の後に書き出したファイルは、そのファイルが覚えていた状態を引き継ぐ。
    func testAllOffFileKeepsItsLastEnabled() {
        let app = DevApp(name: "Web", workingDirectory: "/tmp/web", shellCommand: "npm run dev")
        let hosts = HostsConfigurationEditing.turningAllOff(HostsConfiguration(
            appDomains: [AppDomainBinding(appID: app.id, hostnames: ["web.test"], isEnabled: true)]
        ))

        let outcome = SettingsBackup.apply(makeArchive(apps: [app], hosts: hosts), to: .init(), mode: .replace)

        XCTAssertEqual(outcome.hosts.lastEnabled, HostsEnabledSnapshot(appIDs: [app.id]))
        XCTAssertEqual(outcome.summary.restorableHostsItems, 1)
    }

    /// 既存に畳まれたアプリとプロファイルは、生き残った側の id で覚える。
    func testRestorableItemsFollowFoldedIDs() {
        let existingApp = DevApp(name: "Web", workingDirectory: "/tmp/web", shellCommand: "npm run dev")
        let existingGroup = HostsGroup(name: "Projects")
        let existingProfile = HostsProfile(groupID: existingGroup.id, name: "A", entries: [entry("a.test")])
        let current = HostsConfiguration(groups: [existingGroup], profiles: [existingProfile])

        let incomingApp = DevApp(name: "web", workingDirectory: "/tmp/web/", shellCommand: "npm run dev")
        let incomingGroup = HostsGroup(name: "projects")
        let incoming = HostsConfiguration(
            appDomains: [AppDomainBinding(appID: incomingApp.id, hostnames: ["web.test"], isEnabled: true)],
            groups: [incomingGroup],
            profiles: [HostsProfile(groupID: incomingGroup.id, name: "a", entries: [entry("a.test")], isEnabled: true)]
        )

        let outcome = SettingsBackup.apply(
            makeArchive(apps: [incomingApp], hosts: incoming),
            to: .init(apps: [existingApp], hosts: current),
            mode: .merge
        )

        XCTAssertEqual(outcome.hosts.lastEnabled, HostsEnabledSnapshot(appIDs: [existingApp.id], profileIDs: [existingProfile.id]))
    }

    /// 結合しても、取り込み先が覚えていた状態は消さない。存在しなくなったアプリは覚えない。
    func testMergeKeepsExistingLastEnabledAndDropsMissingApps() {
        let kept = UUID()
        let current = HostsConfiguration(
            appDomains: [AppDomainBinding(appID: kept, hostnames: ["kept.test"])],
            lastEnabled: HostsEnabledSnapshot(appIDs: [kept])
        )
        let group = HostsGroup(name: "Projects")
        let profile = HostsProfile(groupID: group.id, name: "A", entries: [entry("a.test")], isEnabled: true)
        let incoming = HostsConfiguration(
            appDomains: [AppDomainBinding(appID: UUID(), hostnames: ["ghost.test"], isEnabled: true)],
            groups: [group],
            profiles: [profile]
        )

        let outcome = SettingsBackup.apply(makeArchive(hosts: incoming), to: .init(hosts: current), mode: .merge)

        XCTAssertEqual(outcome.hosts.lastEnabled, HostsEnabledSnapshot(appIDs: [kept], profileIDs: [profile.id]))
        XCTAssertEqual(outcome.summary.restorableHostsItems, 1)
    }

    /// ON の項目が無いファイルは、取り込み先の「前回の状態」に手を付けない。
    func testFileWithNothingOnLeavesLastEnabledAlone() {
        let current = HostsConfiguration(lastEnabled: HostsEnabledSnapshot(appIDs: [UUID()]))
        let outcome = SettingsBackup.apply(makeArchive(hosts: HostsConfiguration(groups: [HostsGroup(name: "G")])), to: .init(hosts: current), mode: .merge)
        XCTAssertEqual(outcome.hosts.lastEnabled, current.lastEnabled)
        XCTAssertEqual(outcome.summary.restorableHostsItems, 0)
    }
}
