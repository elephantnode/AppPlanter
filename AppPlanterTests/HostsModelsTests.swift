import XCTest
@testable import AppPlanter

final class HostsModelsTests: XCTestCase {

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    func testRoundTrip() throws {
        let group = HostsGroup(name: "Projects", mode: .exclusive)
        let config = HostsConfiguration(
            appDomains: [AppDomainBinding(appID: UUID(), hostnames: ["myapp.test"], isEnabled: true)],
            groups: [group],
            profiles: [HostsProfile(groupID: group.id, name: "A", entries: [HostsEntry(address: "127.0.0.1", hostname: "a.test")], isEnabled: true)],
            lastEnabled: HostsEnabledSnapshot(appIDs: [UUID()], profileIDs: [UUID()])
        )
        let data = try JSONEncoder().encode(config)
        XCTAssertEqual(try JSONDecoder().decode(HostsConfiguration.self, from: data), config)
    }

    /// 欠けたキーは既定値で埋める。将来キーを足しても古いデータが読める。
    func testMissingKeysUseDefaults() throws {
        XCTAssertEqual(try decode(HostsConfiguration.self, "{}"), .empty)

        let appID = UUID()
        let binding = try decode(AppDomainBinding.self, #"{"appID":"\#(appID.uuidString)"}"#)
        XCTAssertEqual(binding, AppDomainBinding(appID: appID, hostnames: [], isEnabled: false))

        let groupID = UUID()
        let profile = try decode(HostsProfile.self, #"{"id":"\#(UUID().uuidString)","groupID":"\#(groupID.uuidString)"}"#)
        XCTAssertEqual(profile.entries, [])
        XCTAssertFalse(profile.isEnabled)
    }

    /// 未知のモードは「複数」として読み、設定全体を壊さない。
    func testUnknownModeFallsBackToMultiple() throws {
        let group = try decode(HostsGroup.self, #"{"id":"\#(UUID().uuidString)","name":"G","mode":"roundRobin"}"#)
        XCTAssertEqual(group.mode, .multiple)
    }

    func testAppDomainEntriesUseBothLoopbacks() {
        let binding = AppDomainBinding(appID: UUID(), hostnames: ["a.test", "b.test"])
        XCTAssertEqual(binding.entries.map(\.address), ["127.0.0.1", "::1", "127.0.0.1", "::1"])
    }
}
