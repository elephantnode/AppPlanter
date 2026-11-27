import Foundation
import Combine
import SwiftUI

@MainActor
final class AppRegistryStore: ObservableObject {
    @Published var apps: [DevApp] = [] {
        didSet {
            // load() 中の代入で save() を呼ぶと、読み込めなかった元データを
            // 空配列で上書きしてしまう。読み込み中は保存しない。
            guard !isLoading else { return }
            save()
        }
    }

    @Published var persistenceError: AppLaunchAlertInfo?

    private let defaults: UserDefaults
    private let userDefaultsKey = "registeredDevApps"
    private var isLoading = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    func add(_ app: DevApp) {
        apps.append(app)
    }

    func update(_ app: DevApp) {
        guard let index = apps.firstIndex(where: { $0.id == app.id }) else { return }
        apps[index] = app
    }

    func remove(_ app: DevApp) {
        apps.removeAll { $0.id == app.id }
    }

    /// 指定したアプリ群の所属グループをまとめて変える。
    /// 1 回の代入で済ませて didSet → save() が 1 度だけ走るようにする。
    func setGroup(_ groupID: UUID?, for appIDs: Set<UUID>) {
        guard !appIDs.isEmpty else { return }
        apps = apps.map { app in
            guard appIDs.contains(app.id) else { return app }
            var app = app
            app.groupID = groupID
            return app
        }
    }

    /// メニューバーに出すかどうかを切り替える。
    /// setGroup と同じく 1 回の代入で済ませ、didSet → save() を 1 度だけ走らせる。
    func setShowsInMenuBar(_ showsInMenuBar: Bool, for id: UUID) {
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        guard apps[index].showsInMenuBar != showsInMenuBar else { return }
        apps[index].showsInMenuBar = showsInMenuBar
    }

    /// アイコンの色を変える。nil は自動。
    func setColor(_ color: ItemColor?, for id: UUID) {
        guard let index = apps.firstIndex(where: { $0.id == id }), apps[index].color != color else { return }
        apps[index].color = color
    }

    /// そのグループに属するアプリを未分類に戻す。グループ削除時に使う。
    func clearGroup(_ groupID: UUID) {
        let members = Set(apps.filter { $0.groupID == groupID }.map(\.id))
        setGroup(nil, for: members)
    }

    /// セクション内でのドラッグ並び替えを apps 配列全体に反映する。
    /// `sectionIDs` はセクションが描画したそのままの順で渡すこと。
    func move(from source: IndexSet, to destination: Int, within sectionIDs: [UUID]) {
        let reordered = AppOrdering.moving(apps, from: source, to: destination, within: sectionIDs)
        guard reordered != apps else { return }
        apps = reordered
    }

    private func load() {
        isLoading = true
        defer { isLoading = false }

        // 壊れたデータはディスクへ退避するだけで、UserDefaults の元データは残す。
        let loaded = RegistryPersistence.load(
            [DevApp].self, forKey: userDefaultsKey, from: defaults,
            failureSummary: String(localized: "Failed to load app settings.")
        )
        apps = loaded.value ?? []
        if let alert = loaded.alert { persistenceError = alert }
    }

    private func save() {
        if let alert = RegistryPersistence.save(apps, forKey: userDefaultsKey, to: defaults, failureMessage: {
            String(format: String(localized: "Failed to save app settings.\n\n%@"), $0)
        }) {
            persistenceError = alert
        }
    }
}
