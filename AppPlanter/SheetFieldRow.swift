import SwiftUI

/// 編集シートの 1 行。項目名の列をそろえ、言語によって幅が変わっても入力欄の位置と余白を保つ。
struct SheetFieldRow<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.md) {
            Text(title)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: Theme.Metrics.sheetLabelWidth, alignment: .trailing)
                // 入力欄が同じ名前を持つので、二重に読み上げない。
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Space.xs) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 入力欄の下の説明やエラー。
struct SheetNote: View {
    let text: String
    var color: Color = Theme.mute

    var body: some View {
        Text(verbatim: text)
            .font(Theme.Typography.caption)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}
