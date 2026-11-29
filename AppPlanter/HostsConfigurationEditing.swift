import Foundation

/// Hosts 設定の変更操作。どれも新しい設定を返すだけで、保存も書き込みもしない。
///
/// ストアはここで「変更後の設定」を作り、hosts への反映に成功したときだけ確定する。
/// 排他グループの「一つだけ有効」はここでしか保証していないので、
/// プロファイルの有効・無効は必ずこの経路で切り替えること。
nonisolated enum HostsConfigurationEditing {

    // MARK: - ON/OFF

    /// プロファイルの有効・無効。排他グループで有効にすると、同じグループの他は無効になる。
    static func settingProfile(_ profileID: UUID, enabled: Bool, in configuration: HostsConfiguration) -> HostsConfiguration {
        var result = configuration
        guard let index = result.profiles.firstIndex(where: { $0.id == profileID }) else { return result }
        let groupID = result.profiles[index].groupID
        let isExclusive = result.groups.first { $0.id == groupID }?.effectiveMode == .exclusive

        if enabled && isExclusive {
            for other in result.profiles.indices where result.profiles[other].groupID == groupID {
                result.profiles[other].isEnabled = false
            }
        }
        result.profiles[index].isEnabled = enabled
        return result
    }

    static func settingAppDomain(_ appID: UUID, enabled: Bool, in configuration: HostsConfiguration) -> HostsConfiguration {
        var result = configuration
        guard let index = result.appDomains.firstIndex(where: { $0.appID == appID }) else { return result }
        result.appDomains[index].isEnabled = enabled
        return result
    }

    static func settingHTTPS(_ usesHTTPS: Bool, forApp appID: UUID, in configuration: HostsConfiguration) -> HostsConfiguration {
        var result = configuration
        guard let index = result.appDomains.firstIndex(where: { $0.appID == appID }) else { return result }
        result.appDomains[index].usesHTTPS = usesHTTPS
        return result
    }

    /// すべて無効にする。バックアップから取り込んだ設定に使う — ファイルを読み込んだだけで
    /// /etc/hosts が書き換わらないように。取り込んだ側の「前回の状態」も持ち込まない。
    static func disablingAll(_ configuration: HostsConfiguration) -> HostsConfiguration {
        var result = configuration
        result.lastEnabled = nil
        for index in result.appDomains.indices { result.appDomains[index].isEnabled = false }
        for index in result.profiles.indices { result.profiles[index].isEnabled = false }
        return result
    }

    /// 「すべて解除」。ON だった項目を `lastEnabled` に覚えてから、すべて無効にする。
    ///
    /// 何も ON でないときは覚えている状態を上書きしない — 解除を 2 回押しても戻せるように。
    static func turningAllOff(_ configuration: HostsConfiguration) -> HostsConfiguration {
        let snapshot = HostsEnabledSnapshot(
            appIDs: configuration.appDomains.filter(\.isEnabled).map(\.appID),
            profileIDs: configuration.profiles.filter(\.isEnabled).map(\.id)
        )
        var result = disablingAll(configuration)
        result.lastEnabled = snapshot.isEmpty ? configuration.lastEnabled : snapshot
        return result
    }

    /// 「前回の状態に戻す」。`lastEnabled` の項目を ON にし、覚えていた状態は消す。
    ///
    /// 削除済みの項目は飛ばす。プロファイルは `settingProfile` を通すので、
    /// その後に排他へ変えたグループでも「一つだけ有効」は守られる。
    static func restoringLastEnabled(_ configuration: HostsConfiguration) -> HostsConfiguration {
        guard let snapshot = configuration.lastEnabled else { return configuration }
        var result = configuration
        for appID in snapshot.appIDs {
            result = settingAppDomain(appID, enabled: true, in: result)
        }
        for profileID in snapshot.profileIDs {
            result = settingProfile(profileID, enabled: true, in: result)
        }
        result.lastEnabled = nil
        return result
    }

    // MARK: - アプリのドメイン

    /// アプリのドメインを設定する。空にするとそのアプリのドメイン設定ごと取り除く。
    ///
    /// ホスト名は正規化し、重複を除く。ON/OFF の状態は引き継ぐ。
    static func settingHostnames(_ hostnames: [String], forApp appID: UUID, in configuration: HostsConfiguration) -> HostsConfiguration {
        var result = configuration
        var seen = Set<String>()
        let normalized = hostnames
            .map(HostnameValidator.normalizedHostname)
            .filter { !$0.isEmpty && seen.insert($0).inserted }

        if let index = result.appDomains.firstIndex(where: { $0.appID == appID }) {
            if normalized.isEmpty {
                result.appDomains.remove(at: index)
            } else {
                result.appDomains[index].hostnames = normalized
                // HTTPS にできる名前（ドットを含む名前）が 1 つも残らなければ、HTTPS を外す。
                // 残すと、チェックは付いているのに http で開く、という食い違った表示になる。
                if !normalized.contains(where: CertificateScope.isEligible) {
                    result.appDomains[index].usesHTTPS = false
                }
            }
        } else if !normalized.isEmpty {
            result.appDomains.append(AppDomainBinding(appID: appID, hostnames: normalized))
        }
        return result
    }

    static func removingApp(_ appID: UUID, from configuration: HostsConfiguration) -> HostsConfiguration {
        var result = configuration
        result.appDomains.removeAll { $0.appID == appID }
        return result
    }

    /// 登録アプリに存在しない appID のドメイン設定を取り除く。
    static func removingOrphanAppDomains(keeping appIDs: Set<UUID>, from configuration: HostsConfiguration) -> HostsConfiguration {
        var result = configuration
        result.appDomains.removeAll { !appIDs.contains($0.appID) }
        return result
    }

    // MARK: - グループとプロファイル

    /// モードの変更。排他に変えたとき有効なプロファイルが複数あれば、並び順で先頭のものだけ残す。
    static func settingMode(_ mode: HostsGroupMode, forGroup groupID: UUID, in configuration: HostsConfiguration) -> HostsConfiguration {
        var result = configuration
        guard let groupIndex = result.groups.firstIndex(where: { $0.id == groupID }) else { return result }
        result.groups[groupIndex].mode = mode

        if result.groups[groupIndex].effectiveMode == .exclusive {
            var keptOne = false
            for index in result.profiles.indices
            where result.profiles[index].groupID == groupID && result.profiles[index].isEnabled {
                if keptOne { result.profiles[index].isEnabled = false }
                keptOne = true
            }
        }
        return result
    }

    /// グループの保存（追加または名前・モードの更新）。モードの変更は排他の制約を伴うので `settingMode` を通す。
    static func savingGroup(_ group: HostsGroup, in configuration: HostsConfiguration) -> HostsConfiguration {
        var result = configuration
        if let index = result.groups.firstIndex(where: { $0.id == group.id }) {
            result.groups[index].name = group.name
        } else {
            result.groups.append(group)
        }
        return settingMode(group.mode, forGroup: group.id, in: result)
    }

    static func removingGroup(_ groupID: UUID, from configuration: HostsConfiguration) -> HostsConfiguration {
        var result = configuration
        result.groups.removeAll { $0.id == groupID }
        result.profiles.removeAll { $0.groupID == groupID }
        return result
    }

    static func removingProfile(_ profileID: UUID, from configuration: HostsConfiguration) -> HostsConfiguration {
        var result = configuration
        result.profiles.removeAll { $0.id == profileID }
        return result
    }

    /// プロファイルの保存（追加または更新）。有効状態は既存の値を保ち、排他の制約も守る。
    static func savingProfile(_ profile: HostsProfile, in configuration: HostsConfiguration) -> HostsConfiguration {
        var result = configuration
        if let index = result.profiles.firstIndex(where: { $0.id == profile.id }) {
            let wasEnabled = result.profiles[index].isEnabled
            result.profiles[index] = profile
            result.profiles[index].isEnabled = false
            // 別の排他グループへ移した場合も「一つだけ有効」を守るため、切り替え経路を通す。
            return wasEnabled ? settingProfile(profile.id, enabled: true, in: result) : result
        }
        var added = profile
        added.isEnabled = false
        result.profiles.append(added)
        return result
    }
}
