import Combine
import Foundation

enum UpdateStatus: Equatable {
    case idle
    case checking
    case upToDate(current: String)
    case available(version: String, url: URL)
    case failed(String)
}

/// GitHub の最新リリースを見て、新しい版があるかを知らせる。ダウンロードや入れ替えはしない。
///
/// About を開いたときと、`startAutomaticChecks` で 1 日 1 回まで確認する。
/// これがアプリの行う唯一の通信。判断は `UpdateCheckPolicy`。
@MainActor
final class UpdateChecker: ObservableObject {
    struct Release: Equatable {
        let tag: String
        let url: URL
    }

    @Published private(set) var status: UpdateStatus = .idle

    /// 知らせる新しい版。メニューバーはこれだけを見る。
    var availableUpdate: (version: String, url: URL)? {
        if case .available(let version, let url) = status { return (version, url) }
        return nil
    }

    private let defaults: UserDefaults
    private let currentVersion: String
    private let fetchLatest: () async throws -> Release
    private var timer: Timer?

    static let lastCheckKey = "lastUpdateCheck"

    init(
        defaults: UserDefaults = .standard,
        currentVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0",
        fetchLatest: @escaping () async throws -> Release = UpdateChecker.fetchFromGitHub
    ) {
        self.defaults = defaults
        self.currentVersion = currentVersion
        self.fetchLatest = fetchLatest
    }

    isolated deinit { timer?.invalidate() }

    /// About から。間隔にかかわらず確認する。
    func checkForUpdates() {
        if case .checking = status { return }
        status = .checking
        Task { await performCheck() }
    }

    /// 起動時と 1 時間ごとに、確認してよいかを見る。通信するのは前回の成功から 1 日過ぎたときだけ。
    /// `isAllowed` は毎回読む（利用規約の同意、設定の「自動で確認」）。
    func startAutomaticChecks(isAllowed: @escaping @MainActor () -> Bool) {
        timer?.invalidate()
        // タイマーは main の RunLoop で動くので、main actor のクロージャとして渡す（Swift 6 で競合と扱われないように）。
        let tick: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self, isAllowed() else { return }
            Task { await self.checkIfDue(now: Date()) }
        }
        tick()
        let timer = Timer(timeInterval: 60 * 60, repeats: true) { _ in MainActor.assumeIsolated { tick() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// 間隔を過ぎていれば確認する。確認したら true。
    @discardableResult
    func checkIfDue(now: Date) async -> Bool {
        if case .checking = status { return false }
        guard UpdateCheckPolicy.isDue(lastCheck: defaults.object(forKey: Self.lastCheckKey) as? Date, now: now) else { return false }
        status = .checking
        await performCheck(now: now)
        return true
    }

    private func performCheck(now: Date = Date()) async {
        do {
            let release = try await fetchLatest()
            let latest = UpdateCheckPolicy.version(fromTag: release.tag)
            if UpdateCheckPolicy.isNewer(latest, than: currentVersion), let page = UpdateCheckPolicy.releasePage(release.url) {
                status = .available(version: latest, url: page)
            } else {
                status = .upToDate(current: currentVersion)
            }
            // 失敗したときは記録しない。次の確認（1 時間後）でまた試す。
            defaults.set(now, forKey: Self.lastCheckKey)
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    // MARK: - GitHub

    private struct GitHubRelease: Decodable {
        let tagName: String
        let htmlUrl: URL

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlUrl = "html_url"
        }
    }

    nonisolated static func fetchFromGitHub() async throws -> Release {
        var request = URLRequest(url: AppLinks.latestReleaseAPI)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        // リリースが 1 つも無い（404）などは、解析の失敗ではなく通信の失敗として扱う。
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
        return Release(tag: release.tagName, url: release.htmlUrl)
    }
}
