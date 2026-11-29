import XCTest
@testable import AppPlanter

final class HostsConfigurationEditingTests: XCTestCase {

    private let exclusive = HostsGroup(name: "Projects", mode: .exclusive)
    private let multiple = HostsGroup(name: "Common", mode: .multiple)

    private func makeConfig() -> (HostsConfiguration, a: HostsProfile, b: HostsProfile, shared: HostsProfile) {
        let a = HostsProfile(groupID: exclusive.id, name: "A", isEnabled: true)
        let b = HostsProfile(groupID: exclusive.id, name: "B")
        let shared = HostsProfile(groupID: multiple.id, name: "Shared", isEnabled: true)
        return (HostsConfiguration(groups: [exclusive, multiple], profiles: [a, b, shared]), a, b, shared)
    }

    private func enabledNames(_ config: HostsConfiguration) -> [String] {
        config.profiles.filter(\.isEnabled).map(\.name)
    }

    // MARK: - 排他・複数

    /// 排他グループでは 1 回の操作で旧プロファイルから新プロファイルへ切り替わる。他グループは影響なし。
    func testExclusiveSwitchesInOneStep() throws {
        try XCTSkipUnless(HostsFeatures.exclusiveGroups, "「一つだけ有効」のグループは止めている（HostsFeatures）")
        let (config, _, b, _) = makeConfig()
        let result = HostsConfigurationEditing.settingProfile(b.id, enabled: true, in: config)
        XCTAssertEqual(enabledNames(result), ["B", "Shared"])
    }

    /// 排他でも全てオフにできる。
    func testExclusiveAllowsAllOff() {
        let (config, a, _, _) = makeConfig()
        let result = HostsConfigurationEditing.settingProfile(a.id, enabled: false, in: config)
        XCTAssertEqual(enabledNames(result), ["Shared"])
    }

    /// 排他を止めている間は、保存されたモードが排他でも「複数」として動き、モード自体は書き換えない。
    func testExclusiveGroupsActAsMultipleWhileSwitchedOff() throws {
        try XCTSkipIf(HostsFeatures.exclusiveGroups, "「一つだけ有効」のグループが有効になっている")
        let (config, _, b, _) = makeConfig()
        let result = HostsConfigurationEditing.settingProfile(b.id, enabled: true, in: config)
        XCTAssertEqual(enabledNames(result), ["A", "B", "Shared"])
        XCTAssertEqual(result.groups.first { $0.id == exclusive.id }?.mode, .exclusive)
        XCTAssertEqual(result.groups.first { $0.id == exclusive.id }?.effectiveMode, .multiple)

        // グループを保存し直しても、保存されたモードはそのまま。
        var renamed = exclusive
        renamed.name = "Renamed"
        let saved = HostsConfigurationEditing.savingGroup(renamed, in: result)
        XCTAssertEqual(saved.groups.first { $0.id == exclusive.id }?.mode, .exclusive)
        XCTAssertEqual(enabledNames(saved), ["A", "B", "Shared"])
    }

    func testMultipleAllowsSeveral() {
        var (config, _, _, _) = makeConfig()
        let second = HostsProfile(groupID: multiple.id, name: "Second")
        config.profiles.append(second)
        let result = HostsConfigurationEditing.settingProfile(second.id, enabled: true, in: config)
        XCTAssertEqual(enabledNames(result), ["A", "Shared", "Second"])
    }

    func testSwitchingToExclusiveKeepsFirstEnabled() throws {
        try XCTSkipUnless(HostsFeatures.exclusiveGroups, "「一つだけ有効」のグループは止めている（HostsFeatures）")
        var (config, _, _, _) = makeConfig()
        config.profiles.append(HostsProfile(groupID: multiple.id, name: "Second", isEnabled: true))
        let result = HostsConfigurationEditing.settingMode(.exclusive, forGroup: multiple.id, in: config)
        XCTAssertEqual(result.groups.first { $0.id == multiple.id }?.mode, .exclusive)
        XCTAssertEqual(enabledNames(result), ["A", "Shared"])
    }

    func testUnknownProfileIsNoOp() {
        let (config, _, _, _) = makeConfig()
        XCTAssertEqual(HostsConfigurationEditing.settingProfile(UUID(), enabled: true, in: config), config)
    }

    // MARK: - プロファイルの保存

    func testSavingNewProfileStartsDisabled() {
        let (config, _, _, _) = makeConfig()
        let added = HostsProfile(groupID: multiple.id, name: "New", isEnabled: true)
        let result = HostsConfigurationEditing.savingProfile(added, in: config)
        XCTAssertEqual(result.profiles.last?.name, "New")
        XCTAssertEqual(result.profiles.last?.isEnabled, false)
    }

    func testSavingExistingProfileKeepsEnabledState() {
        let (config, a, _, _) = makeConfig()
        var edited = a
        edited.name = "A2"
        edited.isEnabled = false
        let result = HostsConfigurationEditing.savingProfile(edited, in: config)
        XCTAssertEqual(enabledNames(result), ["A2", "Shared"])
    }

    /// 有効なプロファイルを別の排他グループへ移すと、移動先で「一つだけ有効」が守られる。
    func testMovingEnabledProfileIntoExclusiveGroup() throws {
        try XCTSkipUnless(HostsFeatures.exclusiveGroups, "「一つだけ有効」のグループは止めている（HostsFeatures）")
        let (config, _, _, shared) = makeConfig()
        var moved = shared
        moved.groupID = exclusive.id
        let result = HostsConfigurationEditing.savingProfile(moved, in: config)
        XCTAssertEqual(enabledNames(result), ["Shared"])
    }

    // MARK: - グループの保存

    func testSavingNewGroupAppends() {
        let (config, _, _, _) = makeConfig()
        let added = HostsGroup(name: "New", mode: .exclusive)
        XCTAssertEqual(HostsConfigurationEditing.savingGroup(added, in: config).groups.last, added)
    }

    /// 名前とモードを更新し、排他に変えたら有効なプロファイルを 1 つに絞る。
    func testSavingExistingGroupUpdatesNameAndMode() throws {
        try XCTSkipUnless(HostsFeatures.exclusiveGroups, "「一つだけ有効」のグループは止めている（HostsFeatures）")
        var (config, _, _, _) = makeConfig()
        config.profiles.append(HostsProfile(groupID: multiple.id, name: "Second", isEnabled: true))
        var renamed = multiple
        renamed.name = "Renamed"
        renamed.mode = .exclusive

        let result = HostsConfigurationEditing.savingGroup(renamed, in: config)

        XCTAssertEqual(result.groups.count, 2)
        XCTAssertEqual(result.groups.last, renamed)
        XCTAssertEqual(enabledNames(result), ["A", "Shared"])
    }

    // MARK: - 削除

    func testRemovingGroupRemovesItsProfiles() {
        let (config, _, _, _) = makeConfig()
        let result = HostsConfigurationEditing.removingGroup(exclusive.id, from: config)
        XCTAssertEqual(result.groups, [multiple])
        XCTAssertEqual(result.profiles.map(\.name), ["Shared"])
    }

    func testRemovingProfile() {
        let (config, a, _, _) = makeConfig()
        XCTAssertEqual(HostsConfigurationEditing.removingProfile(a.id, from: config).profiles.map(\.name), ["B", "Shared"])
    }

    // MARK: - アプリのドメイン

    func testSettingHostnamesNormalizesAndKeepsState() {
        let appID = UUID()
        var config = HostsConfigurationEditing.settingHostnames(["MyApp.test", " myapp.test ", ""], forApp: appID, in: .empty)
        XCTAssertEqual(config.appDomain(for: appID)?.hostnames, ["myapp.test"])
        XCTAssertEqual(config.appDomain(for: appID)?.isEnabled, false)

        config = HostsConfigurationEditing.settingAppDomain(appID, enabled: true, in: config)
        config = HostsConfigurationEditing.settingHostnames(["other.test"], forApp: appID, in: config)
        XCTAssertEqual(config.appDomain(for: appID), AppDomainBinding(appID: appID, hostnames: ["other.test"], isEnabled: true))
    }

    func testEmptyHostnamesRemoveBinding() {
        let appID = UUID()
        let config = HostsConfiguration(appDomains: [AppDomainBinding(appID: appID, hostnames: ["a.test"], isEnabled: true)])
        XCTAssertEqual(HostsConfigurationEditing.settingHostnames([" "], forApp: appID, in: config).appDomains, [])
    }

    func testRemovingAppAndOrphans() {
        let kept = UUID()
        let gone = UUID()
        let config = HostsConfiguration(appDomains: [
            AppDomainBinding(appID: kept, hostnames: ["k.test"]),
            AppDomainBinding(appID: gone, hostnames: ["g.test"]),
        ])
        XCTAssertEqual(HostsConfigurationEditing.removingApp(gone, from: config).appDomains.map(\.appID), [kept])
        XCTAssertEqual(HostsConfigurationEditing.removingOrphanAppDomains(keeping: [kept], from: config).appDomains.map(\.appID), [kept])
    }

    func testDisablingAll() {
        var (config, _, _, _) = makeConfig()
        config.appDomains = [AppDomainBinding(appID: UUID(), hostnames: ["a.test"], isEnabled: true)]
        let result = HostsConfigurationEditing.disablingAll(config)
        XCTAssertEqual(enabledNames(result), [])
        XCTAssertEqual(result.appDomains.map(\.isEnabled), [false])
        XCTAssertEqual(result.profiles.count, config.profiles.count)
    }

    // MARK: - すべて解除と前回の状態

    func testTurningAllOffRemembersAndRestores() {
        var (config, a, _, shared) = makeConfig()
        let appID = UUID()
        config.appDomains = [
            AppDomainBinding(appID: appID, hostnames: ["a.test"], isEnabled: true),
            AppDomainBinding(appID: UUID(), hostnames: ["off.test"]),
        ]

        let off = HostsConfigurationEditing.turningAllOff(config)
        XCTAssertTrue(off.isAllOff)
        XCTAssertEqual(off.lastEnabled, HostsEnabledSnapshot(appIDs: [appID], profileIDs: [a.id, shared.id]))
        XCTAssertTrue(off.canRestoreLastEnabled)

        let restored = HostsConfigurationEditing.restoringLastEnabled(off)
        XCTAssertEqual(enabledNames(restored), ["A", "Shared"])
        XCTAssertEqual(restored.appDomains.map(\.isEnabled), [true, false])
        XCTAssertNil(restored.lastEnabled)
    }

    /// 何も ON でないときの解除は、覚えている状態を消さない。
    func testTurningAllOffTwiceKeepsSnapshot() {
        let (config, _, _, _) = makeConfig()
        let once = HostsConfigurationEditing.turningAllOff(config)
        let twice = HostsConfigurationEditing.turningAllOff(once)
        XCTAssertEqual(twice.lastEnabled, once.lastEnabled)
    }

    /// 何か ON にしたら「戻す」は出さない。削除済みの項目は飛ばす。
    func testRestoreAvailabilityAndDeletedItems() {
        let (config, a, b, shared) = makeConfig()
        let off = HostsConfigurationEditing.turningAllOff(config)
        XCTAssertFalse(HostsConfigurationEditing.settingProfile(b.id, enabled: true, in: off).canRestoreLastEnabled)

        let pruned = HostsConfigurationEditing.removingProfile(shared.id, from: HostsConfigurationEditing.removingProfile(a.id, from: off))
        XCTAssertFalse(pruned.canRestoreLastEnabled)
        XCTAssertEqual(enabledNames(HostsConfigurationEditing.restoringLastEnabled(pruned)), [])
    }

    /// 解除後に排他へ変えたグループでも、戻したとき「一つだけ有効」が守られる。
    func testRestoreRespectsExclusiveMode() throws {
        try XCTSkipUnless(HostsFeatures.exclusiveGroups, "「一つだけ有効」のグループは止めている（HostsFeatures）")
        var (config, _, _, _) = makeConfig()
        config.profiles.append(HostsProfile(groupID: multiple.id, name: "Second", isEnabled: true))
        var off = HostsConfigurationEditing.turningAllOff(config)
        off = HostsConfigurationEditing.settingMode(.exclusive, forGroup: multiple.id, in: off)
        XCTAssertEqual(enabledNames(HostsConfigurationEditing.restoringLastEnabled(off)), ["A", "Second"])
    }

    /// バックアップ取り込み用の disablingAll は、取り込み側の状態を持ち込まない。
    func testDisablingAllDropsSnapshot() {
        let off = HostsConfigurationEditing.turningAllOff(makeConfig().0)
        XCTAssertNil(HostsConfigurationEditing.disablingAll(off).lastEnabled)
    }

    /// HTTPS にできる名前が残らなければ HTTPS を外す。1 つでも残れば外さない。
    func testHTTPSIsTurnedOffWhenNoDomainCanUseIt() {
        let id = UUID()
        let configuration = HostsConfiguration(appDomains: [
            AppDomainBinding(appID: id, hostnames: ["myapp.test"], isEnabled: true, usesHTTPS: true),
        ])
        let singleLabel = HostsConfigurationEditing.settingHostnames(["myapp"], forApp: id, in: configuration)
        XCTAssertEqual(singleLabel.appDomains.first?.hostnames, ["myapp"])
        XCTAssertEqual(singleLabel.appDomains.first?.usesHTTPS, false)

        let mixed = HostsConfigurationEditing.settingHostnames(["myapp", "other.test"], forApp: id, in: configuration)
        XCTAssertEqual(mixed.appDomains.first?.usesHTTPS, true)
    }
}
