import SwiftUI

/// ネイティブのgrouped Formを保ち、余白・補助文字・独自のコード面だけを共通化する。
struct SettingsFormStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .formStyle(.grouped)
            // メイン画面の背景をそのまま見せる。
            .scrollContentBackground(.hidden)
    }
}

struct SettingsToggleLabel: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(title)
            Text(detail)
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.mute)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsCodeBlock: View {
    let text: String
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Text(verbatim: text)
            .font(Theme.Typography.code)
            .foregroundStyle(Theme.ink)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(Theme.Space.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: Theme.Radius.input))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.input)
                    .stroke(Theme.Style.application(for: colorScheme).border(increasedContrast: contrast == .increased), lineWidth: 0.5)
            }
    }
}
