import XCTest
@testable import AppPlanter

final class UninstallPlanTests: XCTestCase {

    private let plant = URL(fileURLWithPath: "/Users/someone/.local/bin/plant")

    private func state(
        hostsFile: UninstallPlan.HostsFile = .clean,
        hasEnabledHostsItems: Bool = false,
        helper: HostsHelperRegistration.Status = .notRegistered,
        helperNeedsUpdate: Bool = false,
        hasCertificate: Bool = false,
        launchAtLogin: Bool = false,
        plant: URL? = nil,
        foreignPlant: URL? = nil
    ) -> UninstallPlan.State {
        UninstallPlan.State(
            hostsFile: hostsFile, hasEnabledHostsItems: hasEnabledHostsItems, helper: helper,
            helperNeedsUpdate: helperNeedsUpdate, hasCertificate: hasCertificate, launchAtLogin: launchAtLogin, plant: plant, foreignPlant: foreignPlant
        )
    }

    /// 全部ある状態では、バックアップを先頭に、区画をヘルパーより前に消す。
    func testEverythingInOrder() {
        let steps = UninstallPlan.steps(for: state(
            hostsFile: .hasBlock, hasEnabledHostsItems: true, helper: .enabled,
            hasCertificate: true, launchAtLogin: true, plant: plant
        ))
        XCTAssertEqual(steps, [.backUpSettings, .turnOffHosts, .removeCertificate, .unregisterHelper, .turnOffLaunchAtLogin, .removePlant(plant)])
        XCTAssertNil(UninstallPlan.blocker(for: state(hostsFile: .hasBlock, helper: .enabled)))
    }

    /// 何も残っていなければ、バックアップも含めて何もしない。
    func testNothingToUndo() {
        XCTAssertEqual(UninstallPlan.steps(for: state()), [])
        XCTAssertNil(UninstallPlan.blocker(for: state()))
    }

    /// 区画が残っているのにヘルパーが使えないときは始めない。ヘルパーだけ消えると区画を消せなくなる。
    func testBlockWithoutUsableHelperBlocks() {
        for helper: HostsHelperRegistration.Status in [.notRegistered, .requiresApproval, .notFound] {
            XCTAssertEqual(UninstallPlan.blocker(for: state(hostsFile: .hasBlock, helper: helper)), .helperNeeded(helper))
        }
    }

    /// 区画が残っていて、登録されたヘルパーが違う版か応答しないときも始めない。
    /// 区画が無ければ、ヘルパーの更新が要っても登録の解除はできる。
    func testBlockWithHelperNeedingUpdateBlocks() {
        XCTAssertEqual(UninstallPlan.blocker(for: state(hostsFile: .hasBlock, helper: .enabled, helperNeedsUpdate: true)), .helperNeedsUpdate)
        let clean = state(helper: .enabled, helperNeedsUpdate: true)
        XCTAssertNil(UninstallPlan.blocker(for: clean))
        XCTAssertEqual(UninstallPlan.steps(for: clean), [.backUpSettings, .unregisterHelper])
    }

    /// 区画が無ければ、ヘルパーが無くても ON の項目を OFF にそろえられる。
    func testEnabledItemsWithoutBlockNeedNoHelper() {
        let current = state(hasEnabledHostsItems: true)
        XCTAssertEqual(UninstallPlan.steps(for: current), [.backUpSettings, .turnOffHosts])
        XCTAssertNil(UninstallPlan.blocker(for: current))
    }

    /// 承認待ちのヘルパーも登録は残っているので解除する。
    func testHelperAwaitingApprovalIsUnregistered() {
        XCTAssertEqual(UninstallPlan.steps(for: state(helper: .requiresApproval)), [.backUpSettings, .unregisterHelper])
        XCTAssertEqual(UninstallPlan.steps(for: state(helper: .notFound)), [])
    }

    /// AppPlanter のものと確かめられない plant は消さない。
    func testForeignPlantIsLeftAlone() {
        XCTAssertEqual(UninstallPlan.steps(for: state(foreignPlant: plant)), [])
    }

    func testBrokenOrUnreadableHostsFileBlocks() {
        XCTAssertEqual(UninstallPlan.blocker(for: state(hostsFile: .broken(.missingEnd), helper: .enabled)), .brokenHostsFile(.missingEnd))
        XCTAssertEqual(UninstallPlan.blocker(for: state(hostsFile: .unreadable, helper: .enabled)), .unreadableHostsFile)
    }

    func testHostsFileState() {
        let block = HostsFileDocument.beginMarker + "\n127.0.0.1 web.test\n" + HostsFileDocument.endMarker + "\n"
        XCTAssertEqual(UninstallPlan.hostsFile(fileText: nil), .unreadable)
        XCTAssertEqual(UninstallPlan.hostsFile(fileText: "127.0.0.1 localhost\n"), .clean)
        XCTAssertEqual(UninstallPlan.hostsFile(fileText: "127.0.0.1 localhost\n" + block), .hasBlock)
        XCTAssertEqual(UninstallPlan.hostsFile(fileText: HostsFileDocument.beginMarker + "\n"), .broken(.missingEnd))
    }
}
