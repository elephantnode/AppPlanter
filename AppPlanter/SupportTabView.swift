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

                SponsorCard(onSponsor: onSupport)
                    .frame(maxWidth: 400)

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

/// GitHub Sponsors のカードに似せた、支援の入り口。支援画面と About で使う。
///
/// GitHub のカード（iframe）は埋め込まない。開くたびに github.com と通信し、
/// 「通信は更新の確認だけ」という約束が崩れるため。アイコンはアプリに同梱した画像（`SponsorAvatar`）。
struct SponsorCard: View {
    let onSponsor: () -> Void
    var compact = false

    var body: some View {
        // About は幅が狭いので、ボタンを名前の下に置いて文言を切らさない。
        Group {
            if compact {
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    identity
                    sponsorButton.frame(maxWidth: .infinity)
                }
            } else {
                HStack(spacing: Theme.Space.md) {
                    identity
                    Spacer(minLength: Theme.Space.sm)
                    sponsorButton
                }
            }
        }
        .padding(compact ? Theme.Space.sm : Theme.Space.md)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                .strokeBorder(Theme.cardStroke, lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
    }

    private var identity: some View {
        HStack(spacing: Theme.Space.md) {
            Image("SponsorAvatar")
                .resizable()
                .interpolation(.high)
                .frame(width: compact ? 36 : 48, height: compact ? 36 : 48)
                // 画像の背景は透明。ダークでは象の濃い灰色が沈むので、GitHub と同じく白い円に載せる。
                .background(Color.white, in: Circle())
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Theme.cardStroke, lineWidth: 0.5))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "elephantnode")
                    .font(compact ? .callout.weight(.semibold) : .headline)
                    .foregroundStyle(Theme.ink)
                Text(verbatim: "GitHub Sponsors")
                    .font(.caption)
                    .foregroundStyle(Theme.mute)
            }
        }
    }

    private var sponsorButton: some View {
        Button(action: onSponsor) {
            Label {
                Text("Support AppPlanter")
            } icon: {
                Image(systemName: "heart")
                    .foregroundStyle(SponsorCard.heart)
            }
            .frame(maxWidth: compact ? .infinity : nil)
        }
        .buttonStyle(SponsorButtonStyle())
        .help(Text(verbatim: AppLinks.currentSupport.absoluteString))
    }

    /// GitHub Sponsors のハートの色（ライト #BF3989、ダーク #DB61A2）。
    static let heart = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0xDB / 255, green: 0x61 / 255, blue: 0xA2 / 255, alpha: 1)
            : NSColor(srgbRed: 0xBF / 255, green: 0x39 / 255, blue: 0x89 / 255, alpha: 1)
    })
}

/// GitHub の Sponsor ボタンに似せた、薄い面に枠線のボタン。
private struct SponsorButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .foregroundStyle(Theme.ink)
            .lineLimit(1)
            .padding(.horizontal, Theme.Space.md)
            .padding(.vertical, 6)
            .background(Theme.subtleFill.opacity(configuration.isPressed ? 2.5 : 1),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Theme.cardStroke, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

#if DEBUG
#Preview {
    SupportPresentation(onSupport: {})
        .frame(width: 600, height: 400)
}
#endif
