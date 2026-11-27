import AppKit
import Foundation
import UserNotifications

enum AppNotificationService {

    /// 未決定のときだけ OS の許可ダイアログを出す。
    ///
    /// 拒否済みの場合はここでは何もしない。ログイン時起動するメニューバーアプリで
    /// 毎回モーダルを出すと、通知を意図的に切っているユーザーが恒久的に消せなくなる。
    /// 拒否状態は設定画面（Notifications タブ）に受動的に表示する。
    static func requestPermissionIfNeeded() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()

        guard settings.authorizationStatus == .notDetermined else { return }

        do {
            _ = try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            // OS 側のダイアログで完結する処理なので、失敗してもログに留める。
            print("[AppPlanter] Notification authorization request failed: \(error.localizedDescription)")
        }
    }

    static func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    @MainActor
    static func openSystemNotificationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") else { return }
        NSWorkspace.shared.open(url)
    }

    static func sendIfAuthorized(title: String, body: String) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized else { return }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )

        do {
            try await center.add(request)
        } catch {
            print("[AppPlanter] Failed to send notification: \(error.localizedDescription)")
        }
    }
}
