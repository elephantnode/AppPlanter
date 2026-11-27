import SwiftUI

/// シートの中で、保存できなかった理由を赤字で出す。メッセージが nil なら何も出さない。
struct InlineErrorText: View {
    let message: String?

    var body: some View {
        if let message {
            Text(message)
                .font(.callout)
                .foregroundStyle(Theme.danger)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
