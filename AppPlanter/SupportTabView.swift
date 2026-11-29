import SwiftUI

/// メイン画面の「開発を応援」。アイコン列で選んでもブラウザは開かず、ボタンを押したときだけ支援ページを開く。
///
/// 応援は任意で、使える機能は変わらない。開く先は About のボタンと同じく `AppLinks.currentSupport`。アプリメニュー・ヘルプメニュー・メニューバーの「開発を応援…」は、ブラウザではなくこの画面を開く。
struct SupportTabView: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        SupportPresentation { openURL(AppLinks.currentSupport) }
    }
}

/// 表示だけを持つ。Preview ではブラウザに触れない。
struct SupportPresentation: View {
    let onSupport: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Space.lg) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 44, weight: .medium))
                    .foregroundStyle(Theme.accentGradient)
                    .accessibilityHidden(true)

                Text("Thank you for using AppPlanter.")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)

                VStack(spacing: Theme.Space.md) {
                    Text("AppPlanter is a free, open-source app built to make local development easier, so you can focus on creating.")

                    Text("If AppPlanter helps with your daily work, please consider supporting its development. Your support helps keep the app maintained and makes future improvements possible. It also means a lot to the developer.")
                }
                .foregroundStyle(Theme.ink)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)

                Button(action: onSupport) {
                    Label("Support AppPlanter", systemImage: "heart.fill")
                }
                .buttonStyle(PrimaryPillButtonStyle())

                Text("Support is optional. All features are available for free.")
                    .font(.caption)
                    .foregroundStyle(Theme.mute)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 480)
            .padding(Theme.Space.section)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }
}

#if DEBUG
#Preview {
    SupportPresentation(onSupport: {})
        .frame(width: 600, height: 400)
}
#endif
