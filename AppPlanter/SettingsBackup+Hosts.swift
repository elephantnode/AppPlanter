import Foundation

/// 設定アーカイブの取り込みのうち、Hosts 管理の部分。
nonisolated extension SettingsBackup {

    /// 取り込む側のアプリ id が、取り込み後にどのアプリの id になるか。
    ///
    /// `appending` と同じ規則で重複を判定する。名前と作業ディレクトリが一致して既存のアプリに
    /// 畳まれた場合は、そのアプリの id を返す。対応を取らないと、アプリのドメインが
    /// 存在しない id を指したまま残る。
    static func appIDRemap(incoming: [DevApp], existing: [DevApp]) -> [UUID: UUID] {
        var knownIDs = Set(existing.map(\.id))
        var idByIdentity: [String: UUID] = [:]
        for app in existing where idByIdentity[appIdentity(app)] == nil {
            idByIdentity[appIdentity(app)] = app.id
        }

        var remap: [UUID: UUID] = [:]
        for app in incoming {
            if knownIDs.contains(app.id) {
                remap[app.id] = app.id
            } else if let survivor = idByIdentity[appIdentity(app)] {
                remap[app.id] = survivor
            } else {
                knownIDs.insert(app.id)
                idByIdentity[appIdentity(app)] = app.id
                remap[app.id] = app.id
            }
        }
        return remap
    }

    /// Hosts 設定の結合。未登録のものだけを足し、取り込んだ項目は無効にする。
    ///
    /// ファイルを読み込んだだけで /etc/hosts が書き換わってはいけないので、有効・無効は
    /// 取り込み先の状態を保つ（取り込み側の ON はすべて OFF として届く）。
    /// ただしファイルで ON だった項目は捨てずに「前回の状態」（`lastEnabled`）へ移す。
    /// 利用者が「前回の状態に戻す」を押せば、書き出したときの状態に一度で戻せる。
    /// - Parameter keepingAppIDs: 取り込み後に存在するアプリ。それ以外を指すドメイン設定は落とす。
    /// - Returns: `restorable` は「前回の状態に戻す」で ON にできる、ファイル由来の項目の数。
    static func mergingHosts(
        _ incoming: HostsConfiguration?,
        into existing: HostsConfiguration,
        appIDRemap: [UUID: UUID],
        keepingAppIDs: Set<UUID>
    ) -> (configuration: HostsConfiguration, added: Int, skipped: Int, restorable: Int) {
        var result = existing
        var added = 0
        var skipped = 0
        var restorable = 0

        if let original = incoming {
            // 無効にする前に、ファイルで ON だった項目を覚えておく。すべて OFF のファイル
            // （「すべて解除」の後に書き出したもの）なら、そのファイルが覚えていた状態を使う。
            let enabled = HostsEnabledSnapshot(
                appIDs: original.appDomains.filter(\.isEnabled).map(\.appID),
                profileIDs: original.profiles.filter(\.isEnabled).map(\.id)
            )
            let incomingSnapshot = enabled.isEmpty ? (original.lastEnabled ?? enabled) : enabled
            let incoming = HostsConfigurationEditing.disablingAll(original)
            var profileRemap: [UUID: UUID] = [:]

            // グループ: id か名前が一致したら既存側に畳む。
            var groupRemap: [UUID: UUID] = [:]
            for group in incoming.groups {
                if let survivor = result.groups.first(where: { $0.id == group.id || hostsGroupIdentity($0) == hostsGroupIdentity(group) }) {
                    groupRemap[group.id] = survivor.id
                    skipped += 1
                } else {
                    groupRemap[group.id] = group.id
                    result.groups.append(group)
                    added += 1
                }
            }

            // プロファイル: 畳まれたグループへ付け替えたうえで、id か「グループ内の名前」が一致したら飛ばす。
            for profile in incoming.profiles {
                guard let groupID = groupRemap[profile.groupID] else { continue }
                var profile = profile
                profile.groupID = groupID
                let duplicate = result.profiles.first {
                    $0.id == profile.id || ($0.groupID == groupID && hostsProfileName($0) == hostsProfileName(profile))
                }
                if let duplicate {
                    profileRemap[profile.id] = duplicate.id
                    skipped += 1
                } else {
                    profileRemap[profile.id] = profile.id
                    result.profiles.append(profile)
                    added += 1
                }
            }

            // アプリのドメイン: すでにドメインを持つアプリは既存を優先する。
            for binding in incoming.appDomains {
                let appID = appIDRemap[binding.appID] ?? binding.appID
                guard keepingAppIDs.contains(appID) else { continue }
                if result.appDomains.contains(where: { $0.appID == appID }) {
                    skipped += 1
                    continue
                }
                result.appDomains.append(AppDomainBinding(
                    appID: appID, hostnames: binding.hostnames, isEnabled: false, usesHTTPS: binding.usesHTTPS
                ))
                added += 1
            }

            result = HostsConfigurationEditing.removingOrphanAppDomains(keeping: keepingAppIDs, from: result)
            // 取り込み後に実在する項目だけを、付け替え後の id で残す。
            let appIDs = incomingSnapshot.appIDs
                .map { appIDRemap[$0] ?? $0 }
                .filter { id in result.appDomains.contains { $0.appID == id } }
            let profileIDs = incomingSnapshot.profileIDs
                .compactMap { profileRemap[$0] }
            restorable = Set(appIDs).count + Set(profileIDs).count
            if restorable > 0 {
                // 取り込み先が覚えていた状態も残す。結合で消してしまうと、取り込む前の解除を戻せなくなる。
                let kept = result.lastEnabled ?? HostsEnabledSnapshot()
                result.lastEnabled = HostsEnabledSnapshot(
                    appIDs: uniqued(kept.appIDs + appIDs),
                    profileIDs: uniqued(kept.profileIDs + profileIDs)
                )
            }
        } else {
            result = HostsConfigurationEditing.removingOrphanAppDomains(keeping: keepingAppIDs, from: result)
        }
        return (result, added, skipped, restorable)
    }

    private static func uniqued(_ ids: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }
    }

    private static func hostsGroupIdentity(_ group: HostsGroup) -> String {
        group.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func hostsProfileName(_ profile: HostsProfile) -> String {
        profile.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
