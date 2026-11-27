import Combine
import Foundation

enum UpdateStatus {
    case idle
    case checking
    case upToDate(current: String)
    case available(version: String, url: URL)
    case failed(String)
}

@MainActor
final class UpdateChecker: ObservableObject {
    @Published private(set) var status: UpdateStatus = .idle

    func checkForUpdates() {
        if case .checking = status { return }
        status = .checking
        Task { await performCheck() }
    }

    private func performCheck() async {
        do {
            var request = URLRequest(url: AppLinks.latestReleaseAPI)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, _) = try await URLSession.shared.data(for: request)
            let release = try JSONDecoder().decode(GitHubRelease.self, from: data)

            let latest = release.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

            if latest.compare(current, options: .numeric) == .orderedDescending {
                status = .available(version: latest, url: release.htmlUrl)
            } else {
                status = .upToDate(current: current)
            }
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    private struct GitHubRelease: Decodable {
        let tagName: String
        let htmlUrl: URL

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlUrl = "html_url"
        }
    }
}
