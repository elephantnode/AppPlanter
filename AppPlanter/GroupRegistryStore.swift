import Foundation
import Combine
// move(fromOffsets:toOffset:) は SwiftUI が RangeReplaceableCollection に生やしている。
import SwiftUI

@MainActor
final class GroupRegistryStore: ObservableObject {
    @Published var groups: [AppGroup] = [] {
        didSet {
            // 読み込み中の代入で、読めなかった元データを空配列で上書きしないようにする。
            guard !isLoading else { return }
            save()
        }
    }

    @Published var persistenceError: AppLaunchAlertInfo?

    private let defaults: UserDefaults
    private let userDefaultsKey = "registeredAppGroups"
    private var isLoading = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    func add(_ group: AppGroup) {
        groups.append(group)
    }

    func update(_ group: AppGroup) {
        guard let index = groups.firstIndex(where: { $0.id == group.id }) else { return }
        groups[index] = group
    }

    func remove(_ group: AppGroup) {
        groups.removeAll { $0.id == group.id }
    }

    /// グループの並び順は Apps タブとメニューバーのセクション順に直結する。
    func move(from source: IndexSet, to destination: Int) {
        var reordered = groups
        reordered.move(fromOffsets: source, toOffset: destination)
        groups = reordered
    }

    private func load() {
        isLoading = true
        defer { isLoading = false }

        let loaded = RegistryPersistence.load(
            [AppGroup].self, forKey: userDefaultsKey, from: defaults,
            failureSummary: String(localized: "Failed to load group settings.")
        )
        groups = loaded.value ?? []
        if let alert = loaded.alert { persistenceError = alert }
    }

    private func save() {
        if let alert = RegistryPersistence.save(groups, forKey: userDefaultsKey, to: defaults, failureMessage: {
            String(format: String(localized: "Failed to save group settings.\n\n%@"), $0)
        }) {
            persistenceError = alert
        }
    }
}
