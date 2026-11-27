import Foundation
import UniformTypeIdentifiers

/// アプリ行をグループへドラッグするときの受け渡し。
///
/// 運ぶのは `DevApp.id` だけ。実体はストアが持っているので、ドロップ側は
/// 受け取った ID が登録済みかを確かめてから使う。
nonisolated enum DevAppDrag {

    /// Info.plist の UTExportedTypeDeclarations で宣言している識別子。
    /// 宣言が無いと UTType(exportedAs:) は実行時にトラップする。
    static let typeIdentifier = "com.elephantnode.AppPlanter.dev-app"

    static let contentType = UTType(exportedAs: typeIdentifier)

    static func itemProvider(for app: DevApp) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(
            forTypeIdentifier: typeIdentifier,
            visibility: .ownProcess
        ) { completion in
            completion(encode(app.id), nil)
            return nil
        }
        return provider
    }

    static func encode(_ id: UUID) -> Data {
        Data(id.uuidString.utf8)
    }

    /// 不正なドロップを弾くため、読めなければ nil を返す。
    static func decodeAppID(_ data: Data) -> UUID? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        return UUID(uuidString: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
