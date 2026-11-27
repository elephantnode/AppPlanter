import SwiftUI

/// グループの新規作成と、名前・色の変更。
///
/// 所属の変更はここでは扱わない。左カラムへのドラッグ、アプリ編集シートの
/// Group ピッカー、アプリ行の右クリックの 3 つが担当する。
struct EditGroupSheet: View {
    var originalGroup: AppGroup?
    var onSave: (AppGroup) -> Void

    @State private var name: String
    @State private var color: ItemColor?
    @Environment(\.dismiss) private var dismiss

    init(originalGroup: AppGroup?, onSave: @escaping (AppGroup) -> Void) {
        self.originalGroup = originalGroup
        self.onSave = onSave
        _name = State(initialValue: originalGroup?.name ?? "")
        _color = State(initialValue: originalGroup?.color)
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(originalGroup == nil ? "New Group" : "Edit Group")
                .font(.title2).fontWeight(.bold)

            HStack {
                Text("Name").frame(width: 60, alignment: .leading)
                TextField("e.g., Frontend Stack", text: $name)
                    .textFieldStyle(.roundedBorder)
            }

            HStack {
                Text("Color").frame(width: 60, alignment: .leading)
                ItemColorPicker(selection: $color)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Save") {
                    // 名前と色以外（メニューバーの表示設定など）は元のグループから引き継ぐ。
                    var group = originalGroup ?? AppGroup(name: trimmedName)
                    group.name = trimmedName
                    group.color = color
                    onSave(group)
                    dismiss()
                }
                .disabled(trimmedName.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 420)
    }
}
