import Foundation

/// 1 つのグループと、そこに属するアプリ。未分類は `group == nil`。
nonisolated struct AppListSection: Identifiable, Equatable {
    let group: AppGroup?
    let apps: [DevApp]

    var id: UUID? { group?.id }
    var name: String? { group?.name }
}

/// Apps 画面左カラムの選択項目。
nonisolated enum AppListSelection: Hashable {
    case all
    case group(UUID)
    case ungrouped
}

/// 登録アプリをグループごとに区切る。
///
/// Apps タブとメニューバーのスナップショット構築が同じ区切り方を要るので、
/// ここに 1 つだけ置く。
nonisolated enum AppListGrouping {

    /// - Parameter includingEmptyGroups: 空のグループも 1 セクションとして返すか。
    ///   Apps タブでは発見可能性のために true、メニューバーでは項目数を抑えるため false。
    /// - Returns: `groups` の順。未分類は最後、かつ空でないときだけ。
    ///   実在しないグループを指す `groupID` は未分類に落とす。2 つのストアの保存の
    ///   間でクラッシュした場合に備えた保険で、通常はグループ削除時に明示クリアされる。
    static func sections(
        apps: [DevApp],
        groups: [AppGroup],
        includingEmptyGroups: Bool = true
    ) -> [AppListSection] {
        let existingGroupIDs = Set(groups.map(\.id))

        var membersByGroup: [UUID: [DevApp]] = [:]
        var ungrouped: [DevApp] = []

        for app in apps {
            if let groupID = app.groupID, existingGroupIDs.contains(groupID) {
                membersByGroup[groupID, default: []].append(app)
            } else {
                ungrouped.append(app)
            }
        }

        var sections = groups.compactMap { group -> AppListSection? in
            let members = membersByGroup[group.id] ?? []
            guard includingEmptyGroups || !members.isEmpty else { return nil }
            return AppListSection(group: group, apps: members)
        }

        if !ungrouped.isEmpty {
            sections.append(AppListSection(group: nil, apps: ungrouped))
        }

        return sections
    }

    /// 左カラムの選択に対応するアプリ。`apps` 配列の順序を保つ。
    ///
    /// 未分類は `groupID == nil` だけでなく、実在しないグループを指すアプリも含む
    /// （`sections(apps:groups:)` の未分類判定と同じ規則）。
    static func apps(
        in selection: AppListSelection,
        apps: [DevApp],
        groups: [AppGroup]
    ) -> [DevApp] {
        switch selection {
        case .all:
            return apps
        case .group(let groupID):
            return apps.filter { $0.groupID == groupID }
        case .ungrouped:
            let existingGroupIDs = Set(groups.map(\.id))
            return apps.filter { app in
                guard let groupID = app.groupID else { return true }
                return !existingGroupIDs.contains(groupID)
            }
        }
    }

    /// メニューバーに出すアプリ。アプリ自身の設定と、所属グループの設定の両方が ON のものだけ。
    ///
    /// 実在しないグループを指すアプリは未分類として扱う（`sections` と同じ規則）ので、
    /// グループ側の設定には左右されない。
    static func menuBarApps(apps: [DevApp], groups: [AppGroup]) -> [DevApp] {
        let hiddenGroupIDs = Set(groups.filter { !$0.showsInMenuBar }.map(\.id))
        return apps.filter { app in
            guard app.showsInMenuBar else { return false }
            guard let groupID = app.groupID else { return true }
            return !hiddenGroupIDs.contains(groupID)
        }
    }

    /// 選択中のグループが消えていたら「すべて」に戻す。
    static func resolvedSelection(
        _ selection: AppListSelection,
        groups: [AppGroup]
    ) -> AppListSelection {
        guard case .group(let groupID) = selection else { return selection }
        return groups.contains { $0.id == groupID } ? selection : .all
    }
}
