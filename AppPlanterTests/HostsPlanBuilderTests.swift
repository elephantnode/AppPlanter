import XCTest
@testable import AppPlanter

final class HostsPlanBuilderTests: XCTestCase {

    private let appID = UUID()
    private let group = HostsGroup(name: "Projects", mode: .exclusive)
    private let common = HostsGroup(name: "Common", mode: .multiple)

    private func entry(_ address: String, _ hostname: String) -> HostsEntry {
        HostsEntry(address: address, hostname: hostname)
    }

    private func profile(_ name: String, in group: HostsGroup, enabled: Bool, _ entries: [HostsEntry]) -> HostsProfile {
        HostsProfile(groupID: group.id, name: name, entries: entries, isEnabled: enabled)
    }

    // MARK: - 対象の選び方

    func testEmptyConfigurationProducesEmptyPlan() {
        let plan = HostsPlanBuilder.plan(for: .empty, unmanagedEntries: [])
        XCTAssertEqual(plan.entries, [])
        XCTAssertTrue(plan.canApply)
    }

    /// アプリのドメインは IPv4 と IPv6 の両方に書く。無効なものは書かない。
    func testEnabledAppDomainUsesBothLoopbacks() {
        let config = HostsConfiguration(appDomains: [
            AppDomainBinding(appID: appID, hostnames: ["myapp.test"], isEnabled: true),
            AppDomainBinding(appID: UUID(), hostnames: ["off.test"], isEnabled: false),
        ])
        let plan = HostsPlanBuilder.plan(for: config, unmanagedEntries: [])
        XCTAssertEqual(plan.entries, [entry("127.0.0.1", "myapp.test"), entry("::1", "myapp.test")])
    }

    /// 有効なプロファイルだけを、アプリのドメインの後ろにグループ順で並べる。
    func testCombinesAppDomainsAndEnabledProfilesAcrossGroups() {
        let config = HostsConfiguration(
            appDomains: [AppDomainBinding(appID: appID, hostnames: ["myapp.test"], isEnabled: true)],
            groups: [group, common],
            profiles: [
                profile("A", in: group, enabled: true, [entry("127.0.0.1", "a.test")]),
                profile("B", in: group, enabled: false, [entry("127.0.0.1", "b.test")]),
                profile("Shared", in: common, enabled: true, [entry("127.0.0.1", "shared.test")]),
            ]
        )
        let plan = HostsPlanBuilder.plan(for: config, unmanagedEntries: [])
        XCTAssertEqual(plan.entries.map(\.hostname), ["myapp.test", "myapp.test", "a.test", "shared.test"])
    }

    func testIgnoresProfilesOfMissingGroups() {
        let orphan = HostsProfile(groupID: UUID(), name: "Orphan", entries: [entry("127.0.0.1", "orphan.test")], isEnabled: true)
        let plan = HostsPlanBuilder.plan(for: HostsConfiguration(profiles: [orphan]), unmanagedEntries: [])
        XCTAssertEqual(plan.entries, [])
    }

    // MARK: - 正規化と重複

    func testNormalizesAndDeduplicates() {
        let config = HostsConfiguration(
            appDomains: [AppDomainBinding(appID: appID, hostnames: ["MyApp.test"], isEnabled: true)],
            groups: [common],
            profiles: [profile("Dup", in: common, enabled: true, [entry("127.0.0.1", "myapp.TEST"), entry("::0001", "myapp.test")])]
        )
        let plan = HostsPlanBuilder.plan(for: config, unmanagedEntries: [])
        XCTAssertEqual(plan.entries, [entry("127.0.0.1", "myapp.test"), entry("::1", "myapp.test")])
        XCTAssertTrue(plan.canApply)
    }

    /// 区画外にすでに同じ組があれば、その行は書かない（既存行を利用する）。
    func testSkipsPairsAlreadyInUnmanagedLines() {
        let config = HostsConfiguration(groups: [common], profiles: [
            profile("Corp", in: common, enabled: true, [entry("127.0.0.1", "corp.test"), entry("127.0.0.1", "new.test")]),
        ])
        let plan = HostsPlanBuilder.plan(for: config, unmanagedEntries: [entry("127.0.0.1", "Corp.Test")])
        XCTAssertEqual(plan.entries, [entry("127.0.0.1", "new.test")])
        XCTAssertTrue(plan.canApply)
    }

    // MARK: - 衝突

    func testConflictBetweenProfiles() {
        let first = profile("Local", in: common, enabled: true, [entry("127.0.0.1", "wp.test")])
        let second = profile("Docker", in: common, enabled: true, [entry("172.17.0.2", "wp.test")])
        let plan = HostsPlanBuilder.plan(
            for: HostsConfiguration(groups: [common], profiles: [first, second]),
            unmanagedEntries: []
        )
        XCTAssertFalse(plan.canApply)
        XCTAssertEqual(plan.conflicts, [
            .init(hostname: "wp.test", family: .ipv4, claims: [
                .init(address: "127.0.0.1", source: .profile(first.id)),
                .init(address: "172.17.0.2", source: .profile(second.id)),
            ]),
        ])
    }

    /// 区画外の手書き行と食い違う場合も止める。
    func testConflictWithExistingLine() {
        let config = HostsConfiguration(appDomains: [AppDomainBinding(appID: appID, hostnames: ["corp.test"], isEnabled: true)])
        let plan = HostsPlanBuilder.plan(for: config, unmanagedEntries: [entry("10.0.0.5", "corp.test")])
        XCTAssertEqual(plan.conflicts.count, 1)
        XCTAssertEqual(plan.conflicts.first?.claims.last?.source, .existingLine)
    }

    /// IPv4 と IPv6 の併記は衝突ではない。
    func testDifferentFamiliesDoNotConflict() {
        let config = HostsConfiguration(groups: [common], profiles: [
            profile("Mixed", in: common, enabled: true, [entry("127.0.0.1", "a.test"), entry("::1", "a.test")]),
        ])
        XCTAssertTrue(HostsPlanBuilder.plan(for: config, unmanagedEntries: [entry("fe80::1", "other.test")]).canApply)
    }

    /// こちらが求めていないホスト名の、既存行どうしの食い違いには関与しない。
    func testIgnoresUnrelatedExistingDuplicates() {
        let config = HostsConfiguration(appDomains: [AppDomainBinding(appID: appID, hostnames: ["myapp.test"], isEnabled: true)])
        let existing = [entry("127.0.0.1", "legacy.test"), entry("10.0.0.1", "legacy.test")]
        XCTAssertTrue(HostsPlanBuilder.plan(for: config, unmanagedEntries: existing).canApply)
    }

    // MARK: - 不正な入力

    func testReportsInvalidEntries() {
        let bad = profile("Bad", in: common, enabled: true, [entry("127.0.0.1", "localhost"), entry("nope", "x.test")])
        let plan = HostsPlanBuilder.plan(for: HostsConfiguration(groups: [common], profiles: [bad]), unmanagedEntries: [])
        XCTAssertEqual(plan.invalidEntries.count, 2)
        XCTAssertEqual(plan.entries, [])
        XCTAssertFalse(plan.canApply)
    }

    /// 無効なプロファイルの不正な行は、適用を止めない。
    func testInvalidEntriesInDisabledProfileAreIgnored() {
        let bad = profile("Bad", in: common, enabled: false, [entry("127.0.0.1", "localhost")])
        XCTAssertTrue(HostsPlanBuilder.plan(for: HostsConfiguration(groups: [common], profiles: [bad]), unmanagedEntries: []).canApply)
    }
}
