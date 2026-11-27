import Foundation

/// 設定から「管理区画に書くべき行」を組み立て、衝突と不正な入力を洗い出す。
///
/// 書き込みの前に必ずここを通す。衝突や不正があれば `canApply` が false になり、
/// ストアは書き込みを行わない。
nonisolated enum HostsPlanBuilder {

    /// そのエントリを求めているもの。衝突を表示するときに「どこが原因か」を示すのに使う。
    enum Source: Hashable {
        case appDomain(UUID)
        case profile(UUID)
        /// 管理区画の外にすでにある行。
        case existingLine
    }

    struct Claim: Hashable {
        let address: String
        let source: Source
    }

    /// 同じホスト名・同じアドレス族に、異なるアドレスが求められている。
    ///
    /// hosts は先に書かれた行が勝つため、黙って両方書くとどちらに繋がるかが
    /// ファイル内の位置で決まってしまう。適用を止めて利用者に選んでもらう。
    struct Conflict: Equatable {
        let hostname: String
        let family: HostnameValidator.AddressFamily
        let claims: [Claim]
    }

    struct InvalidEntry: Equatable {
        let entry: HostsEntry
        let source: Source
    }

    struct Plan: Equatable {
        /// 管理区画に書く行。区画外に同じ組があるものは含めない。
        let entries: [HostsEntry]
        let conflicts: [Conflict]
        let invalidEntries: [InvalidEntry]

        var canApply: Bool { conflicts.isEmpty && invalidEntries.isEmpty }
    }

    /// - Parameter unmanagedEntries: 現在の hosts の区画外の行（`HostsFileDocument.unmanagedEntries`）。
    static func plan(for configuration: HostsConfiguration, unmanagedEntries: [HostsEntry]) -> Plan {
        var desired: [(entry: HostsEntry, source: Source)] = []
        var invalid: [InvalidEntry] = []

        for (entry, source) in requestedEntries(in: configuration) {
            if let normalized = HostnameValidator.normalizedEntry(entry) {
                desired.append((normalized, source))
            } else {
                invalid.append(InvalidEntry(entry: entry, source: source))
            }
        }

        // 同じ組は最初に求めたものだけ残す（アプリのドメインとプロファイルの重複など）。
        var seen = Set<HostsEntry>()
        desired = desired.filter { seen.insert($0.entry).inserted }

        let existing = unmanagedEntries.compactMap { entry -> HostsEntry? in
            guard let address = HostnameValidator.canonicalAddress(entry.address) else { return nil }
            return HostsEntry(address: address.address, hostname: HostnameValidator.normalizedHostname(entry.hostname))
        }
        let conflicts = findConflicts(desired: desired, existing: existing)

        let existingSet = Set(existing)
        let entries = desired.map(\.entry).filter { !existingSet.contains($0) }

        return Plan(entries: entries, conflicts: conflicts, invalidEntries: invalid)
    }

    /// 有効なアプリのドメインと、有効なプロファイルの行を、書く順に並べる。
    ///
    /// 存在しないグループに属するプロファイルは対象外（グループ削除の取りこぼし対策）。
    static func requestedEntries(in configuration: HostsConfiguration) -> [(HostsEntry, Source)] {
        let appEntries = configuration.appDomains
            .filter(\.isEnabled)
            .flatMap { binding in binding.entries.map { ($0, Source.appDomain(binding.appID)) } }

        let profileEntries = configuration.groups.flatMap { group in
            configuration.profiles(in: group.id)
                .filter(\.isEnabled)
                .flatMap { profile in profile.entries.map { ($0, Source.profile(profile.id)) } }
        }
        return appEntries + profileEntries
    }

    private struct ConflictKey: Hashable {
        let hostname: String
        let family: HostnameValidator.AddressFamily
    }

    private static func findConflicts(
        desired: [(entry: HostsEntry, source: Source)],
        existing: [HostsEntry]
    ) -> [Conflict] {
        var order: [ConflictKey] = []
        var claims: [ConflictKey: [Claim]] = [:]

        func record(_ entry: HostsEntry, _ source: Source) {
            guard let family = HostnameValidator.canonicalAddress(entry.address)?.family else { return }
            let key = ConflictKey(hostname: entry.hostname, family: family)
            if claims[key] == nil { order.append(key) }
            // 同じアドレスの要求は最初の 1 件で代表させる。
            if claims[key, default: []].contains(where: { $0.address == entry.address }) { return }
            claims[key, default: []].append(Claim(address: entry.address, source: source))
        }

        desired.forEach { record($0.entry, $0.source) }
        // 区画外の行は、こちらが求めているホスト名に関係するものだけを見る。
        // 無関係な既存の重複まで止めると、手書きの hosts を持つ人が何も適用できなくなる。
        let requestedHostnames = Set(desired.map(\.entry.hostname))
        existing
            .filter { requestedHostnames.contains($0.hostname) }
            .forEach { record($0, .existingLine) }

        return order.compactMap { key in
            guard let keyClaims = claims[key], keyClaims.count > 1 else { return nil }
            return Conflict(hostname: key.hostname, family: key.family, claims: keyClaims)
        }
    }
}
