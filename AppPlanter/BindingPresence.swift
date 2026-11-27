import SwiftUI

extension Binding {
    /// 値があるあいだ true になる Binding。閉じられたら nil に戻す。
    ///
    /// 「削除するもの」「出したい警告」のような Optional の状態から、
    /// シートや確認ダイアログの `isPresented` を作るのに使う。
    func isPresent<Wrapped>() -> Binding<Bool> where Value == Wrapped? {
        Binding<Bool>(
            get: { wrappedValue != nil },
            set: { if !$0 { wrappedValue = nil } }
        )
    }
}
