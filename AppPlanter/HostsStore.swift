import Foundation
import Combine

/// Hosts 管理の設定と、/etc/hosts の反映状態。
///
/// 設定の変更は `commit` を通す。hosts の中身が変わる変更は、書き込みに成功したときだけ
/// 確定する — 「スイッチは ON なのに hosts には無い」状態を作らないため。
/// hosts に影響しない変更（無効なプロファイルの編集、名前の変更など）は書き込まずに確定するので、
/// 権限ヘルパーが無くても編集はできる。
@MainActor
final class HostsStore: ObservableObject {

    enum Failure: Error, Equatable {
        case conflicts([HostsPlanBuilder.Conflict])
        case invalidEntries([HostsPlanBuilder.InvalidEntry])
        /// 管理区画が、保存済みの設定と食い違っている（外部で編集された、前回の適用が中断した等）。
        /// 黙って上書きせず、再適用か解除を利用者に選んでもらう。
        case outOfSync
        case brokenMarkers(HostsFileDocument.BrokenReason)
        case unreadable(String)
        case update(HostsUpdateError)
        /// 新しく書く行を見せたが、利用者が書かないことを選んだ（`HostsWriteReview`）。
        case notConfirmed
    }

    static let userDefaultsKey = "hostsConfiguration"

    @Published private(set) var configuration: HostsConfiguration = .empty {
        didSet {
            // 読み込み中の代入で、読めなかった元データを上書きしないようにする。
            guard !isLoading else { return }
            save()
        }
    }

    /// 最後に読んだ hosts の内容と照合結果。読めなかった場合は nil。
    @Published private(set) var fileText: String?
    @Published private(set) var fileStatus: HostsReconciler.Status?
    @Published private(set) var isApplying = false
    @Published var lastFailure: Failure?
    @Published var persistenceError: AppLaunchAlertInfo?

    /// 開発用ではない行を新しく書く前に、その行を見せて確かめる。書いてよければ true。
    ///
    /// アプリは起動時に確認の画面をつなぐ（`AppPlanterApp.handleLaunch`）。テストでは差し替える。
    /// 設定は同じ利用者のプロセスなら書き換えられるので、どの操作から書くときもここを通す。
    /// つながっていないときは、確かめられないので書かない（`.notConfirmed`）。
    var confirmNewEntries: (@MainActor ([HostsEntry]) async -> Bool)?

    private let defaults: UserDefaults
    private let backend: HostsFileBackend
    private var isLoading = false
    /// 書き込みを直列化する。前の適用が終わる前に次の切り替えが来ても、順番に処理する。
    private var queue: Task<Failure?, Never>?

    init(defaults: UserDefaults = .standard, backend: HostsFileBackend = PrivilegedHostsBackend()) {
        self.defaults = defaults
        self.backend = backend
        load()
        refresh()
    }

    // MARK: - 照合

    /// hosts を読み直し、保存済みの設定と照合する。書き込みはしない。
    func refresh() {
        guard let snapshot = try? readSnapshot() else {
            fileText = nil
            fileStatus = nil
            return
        }
        fileText = snapshot.text
        let desired = HostsPlanBuilder.plan(for: configuration, unmanagedEntries: snapshot.unmanaged).entries
        fileStatus = HostsReconciler.status(desired: desired, fileText: snapshot.text)
    }

    // MARK: - 変更

    /// 設定を変更し、必要なら hosts に反映する。確定できたら true。失敗は `lastFailure` に残す。
    ///
    /// - Parameter force: 管理区画が設定と食い違っていても書き込む（「再適用」「解除」用）。
    @discardableResult
    func commit(force: Bool = false, _ transform: @escaping (HostsConfiguration) -> HostsConfiguration) async -> Bool {
        let failure = await attempt(force: force, transform)
        // 確認で取りやめたのは利用者自身なので、失敗として重ねて知らせない。
        lastFailure = failure == .notConfirmed ? nil : failure
        return failure == nil
    }

    /// `commit` と同じだが、失敗を `lastFailure` に残さず呼び出し元に返す。
    ///
    /// 編集シートのように、失敗をその場で表示して入力を保ちたい呼び出し元が使う。
    /// `lastFailure` を経由すると、メイン画面のアラートも同じ失敗を重ねて出してしまう。
    func attempt(force: Bool = false, _ transform: @escaping (HostsConfiguration) -> HostsConfiguration) async -> Failure? {
        let previous = queue
        let task = Task { @MainActor [weak self] () -> Failure? in
            _ = await previous?.value
            guard let self else { return .update(.writeFailed) }
            let failure = await self.perform(force: force, transform)
            self.refresh()
            return failure
        }
        queue = task
        return await task.value
    }

    func setProfile(_ profileID: UUID, enabled: Bool) async -> Bool {
        await commit { HostsConfigurationEditing.settingProfile(profileID, enabled: enabled, in: $0) }
    }

    func setAppDomain(_ appID: UUID, enabled: Bool) async -> Bool {
        await commit { HostsConfigurationEditing.settingAppDomain(appID, enabled: enabled, in: $0) }
    }

    func setHTTPS(_ appID: UUID, enabled: Bool) async -> Bool {
        await commit { HostsConfigurationEditing.settingHTTPS(enabled, forApp: appID, in: $0) }
    }

    func setHostnames(_ hostnames: [String], forApp appID: UUID) async -> Bool {
        await commit { HostsConfigurationEditing.settingHostnames(hostnames, forApp: appID, in: $0) }
    }

    func saveGroup(_ group: HostsGroup) async -> Bool {
        await commit { HostsConfigurationEditing.savingGroup(group, in: $0) }
    }

    func removeGroup(_ groupID: UUID) async -> Bool {
        await commit { HostsConfigurationEditing.removingGroup(groupID, from: $0) }
    }

    func saveProfile(_ profile: HostsProfile) async -> Bool {
        await commit { HostsConfigurationEditing.savingProfile(profile, in: $0) }
    }

    func removeProfile(_ profileID: UUID) async -> Bool {
        await commit { HostsConfigurationEditing.removingProfile(profileID, from: $0) }
    }

    /// 有効なアプリのドメインのうち、URL の差し替えに使う最初のホスト名。
    func activeHostname(for appID: UUID) -> String? {
        guard let binding = configuration.appDomain(for: appID), binding.isEnabled else { return nil }
        return binding.hostnames.first
    }

    /// 存在しないアプリを指すドメイン設定を、書き込まずに取り除く（起動時の掃除）。
    func removeOrphanAppDomains(keeping appIDs: Set<UUID>) {
        let cleaned = HostsConfigurationEditing.removingOrphanAppDomains(keeping: appIDs, from: configuration)
        guard cleaned != configuration else { return }
        replaceConfigurationWithoutApplying(cleaned)
    }

    /// 保存済みの設定どおりに書き直す。外部変更で食い違った区画を戻すときに使う。
    func reapply() async -> Bool {
        await commit(force: true) { $0 }
    }

    /// すべて無効にして、AppPlanter の区画を取り除く。区画外の行には触れない。
    func disableAllAndRemoveBlock() async -> Bool {
        await commit(force: true, HostsConfigurationEditing.turningAllOff)
    }

    /// 「すべて解除」の直前に ON だった項目を ON に戻す。
    func restoreLastEnabled() async -> Bool {
        await commit(HostsConfigurationEditing.restoringLastEnabled)
    }

    /// 登録アプリの削除に合わせてドメイン設定を消す。
    ///
    /// hosts へ反映できなかった場合（ヘルパー未承認など）も設定からは消す。
    /// 残すと、存在しないアプリのドメインが画面から操作できないまま残ってしまう。
    /// 区画に残った行は照合で「食い違い」として表示され、解除できる。
    func removeApp(_ appID: UUID) async {
        let transform = { HostsConfigurationEditing.removingApp(appID, from: $0) }
        if await commit(transform) { return }
        replaceConfigurationWithoutApplying(transform(configuration))
    }

    /// 書き込みを伴わずに設定を置き換える。バックアップの取り込みと、孤立した設定の掃除用。
    ///
    /// 取り込んだ項目は無効の状態で届く（`SettingsBackup`）。hosts との食い違いが出れば
    /// 照合結果として表示し、反映は利用者の操作に委ねる。
    func replaceConfigurationWithoutApplying(_ newConfiguration: HostsConfiguration) {
        configuration = newConfiguration
        refresh()
    }

    // MARK: - 内部

    private struct Snapshot {
        let data: Data
        let text: String
        let unmanaged: [HostsEntry]
    }

    private func readSnapshot() throws(Failure) -> Snapshot {
        let data: Data
        do {
            data = try backend.read()
        } catch {
            throw .unreadable(error.localizedDescription)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw .update(.unreadable)
        }
        return Snapshot(data: data, text: text, unmanaged: HostsFileDocument.unmanagedEntries(in: text))
    }

    /// 失敗したときはその理由を返す。成功なら nil。
    private func perform(force: Bool, _ transform: (HostsConfiguration) -> HostsConfiguration) async -> Failure? {
        isApplying = true
        defer { isApplying = false }

        let current = configuration
        let proposed = transform(current)

        let snapshot: Snapshot
        do {
            snapshot = try readSnapshot()
        } catch {
            return error
        }

        let newPlan = HostsPlanBuilder.plan(for: proposed, unmanagedEntries: snapshot.unmanaged)
        let oldPlan = HostsPlanBuilder.plan(for: current, unmanagedEntries: snapshot.unmanaged)
        let fileState = HostsFileDocument.blockState(in: snapshot.text)
        let managed = HostsFileDocument.managedEntries(in: snapshot.text)

        // この変更で新たに生じた不正・衝突は、書き込みの有無にかかわらず止める。
        // 不正な行は区画に書かれないので、ここで止めないと「ON なのに何も書かれない」まま確定してしまう。
        // 変更前からあるもの（後から手書きされた行との食い違いなど）は、無関係な編集を妨げないよう見逃す。
        let newInvalid = newPlan.invalidEntries.filter { !oldPlan.invalidEntries.contains($0) }
        guard newInvalid.isEmpty else { return .invalidEntries(newInvalid) }
        let newConflicts = newPlan.conflicts.filter { !oldPlan.conflicts.contains($0) }
        guard newConflicts.isEmpty else { return .conflicts(newConflicts) }

        // 書き込みが要らない場合は、そのまま確定する。
        // ・区画がすでに望む状態になっている
        // ・この変更が区画の中身に影響しない（再適用・解除の指示は除く）
        let alreadyMatches = managed.map { Set($0) == Set(newPlan.entries) } ?? false
        let unaffected = !force && Set(newPlan.entries) == Set(oldPlan.entries)
        if alreadyMatches || unaffected {
            configuration = proposed
            return nil
        }

        if case .broken(let reason) = fileState {
            return .brokenMarkers(reason)
        }
        // 書く以上は、区画の中身に曖昧さを残さない。
        guard newPlan.conflicts.isEmpty else { return .conflicts(newPlan.conflicts) }
        guard newPlan.invalidEntries.isEmpty else { return .invalidEntries(newPlan.invalidEntries) }
        if !force && HostsReconciler.status(desired: oldPlan.entries, fileText: snapshot.text) != .inSync {
            return .outOfSync
        }

        // 実際に書く行で判定する。設定が外から書き換えられていても、ここは通る。
        let unreviewed = HostsWriteReview.entriesNeedingConfirmation(newPlan.entries, alreadyWritten: managed ?? [])
        if !unreviewed.isEmpty {
            // 確認の画面がつながっていなければ、見せずに書くことになるので書かない。
            guard let confirmNewEntries, await confirmNewEntries(unreviewed) else { return .notConfirmed }
        }

        do {
            try await backend.apply(
                entries: newPlan.entries,
                expectedDigest: HostsFileDocument.digest(of: snapshot.data)
            )
        } catch {
            return .update(error)
        }

        configuration = proposed
        return nil
    }

    // MARK: - 永続化

    private func load() {
        isLoading = true
        defer { isLoading = false }

        let loaded = RegistryPersistence.load(
            HostsConfiguration.self, forKey: Self.userDefaultsKey, from: defaults,
            failureSummary: String(localized: "Failed to load hosts settings.")
        )
        configuration = loaded.value ?? .empty
        if let alert = loaded.alert { persistenceError = alert }
    }

    private func save() {
        if let alert = RegistryPersistence.save(configuration, forKey: Self.userDefaultsKey, to: defaults, failureMessage: {
            String(format: String(localized: "Failed to save hosts settings.\n\n%@"), $0)
        }) {
            persistenceError = alert
        }
    }
}
