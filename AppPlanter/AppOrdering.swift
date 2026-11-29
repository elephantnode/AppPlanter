import Foundation
// move(fromOffsets:toOffset:) は SwiftUI が RangeReplaceableCollection に生やしている。
import SwiftUI

/// 並び替えの配列演算。`AppRegistryStore` と `EditorRegistryStore` から切り出した純粋関数。
nonisolated enum AppOrdering {

    /// 行のどちら側へ入れるか。
    enum Edge: Equatable {
        case before, after
    }

    /// 画面上の行の範囲（上から下へ大きくなる座標）。
    struct RowFrame {
        let id: UUID
        let minY: CGFloat
        let maxY: CGFloat
    }

    /// この高さに落としたときの挿入位置。行の外なら、いちばん近い行を使う。
    static func dropPosition(atY y: CGFloat, rows: [RowFrame]) -> (id: UUID, edge: Edge)? {
        guard let row = rows.min(by: { distance(y, $0) < distance(y, $1) }) else { return nil }
        return (row.id, y < (row.minY + row.maxY) / 2 ? .before : .after)
    }

    private static func distance(_ y: CGFloat, _ row: RowFrame) -> CGFloat {
        max(row.minY - y, y - row.maxY, 0)
    }

    /// 行を別の行の前か後ろへ動かすときの、`moving` に渡す位置。順番が変わらないなら nil。
    static func move(_ id: UUID, to edge: Edge, of targetID: UUID, within sectionIDs: [UUID]) -> (source: IndexSet, destination: Int)? {
        guard let source = sectionIDs.firstIndex(of: id), let target = sectionIDs.firstIndex(of: targetID) else { return nil }
        let destination = edge == .before ? target : target + 1
        guard destination != source, destination != source + 1 else { return nil }
        return (IndexSet(integer: source), destination)
    }

    /// `sectionIDs` に含まれる項目だけを並び替え、それ以外は `apps` 内の
    /// 絶対位置を保つ。アプリにもエディタにも使う。
    ///
    /// `sectionIDs` は **呼び出し側がセクションを描画したそのままの順**で渡す。
    /// ここで導出しないことが、検索フィルタが効いている状態でも正しく動く理由。
    ///
    /// 与えられた `sectionIDs` が実際の配列と食い違う（重複・古い ID を含む）
    /// 場合は何もせずそのまま返す。
    static func moving<Item: Identifiable & Equatable>(
        _ apps: [Item],
        from source: IndexSet,
        to destination: Int,
        within sectionIDs: [UUID]
    ) -> [Item] where Item.ID == UUID {
        let members = Set(sectionIDs)
        let slots = apps.indices.filter { members.contains(apps[$0].id) }
        var ordered = sectionIDs.compactMap { id in apps.first { $0.id == id } }

        // 呼び出し側のリストが古いときに落ちないようにする。
        guard slots.count == ordered.count else { return apps }
        guard source.allSatisfy({ ordered.indices.contains($0) }),
              (0...ordered.count).contains(destination)
        else { return apps }

        ordered.move(fromOffsets: source, toOffset: destination)

        var result = apps
        for (slot, app) in zip(slots, ordered) {
            result[slot] = app
        }
        return result
    }
}
