import Foundation

/// UserDefaults に JSON を保存するストア群の共通処理。
///
/// この型の存在理由は「デコードに失敗したデータを破壊しないこと」にある。
/// 読み込みに失敗したデータはディスクへ退避し、UserDefaults 上の元データには触れない。
nonisolated enum RegistryPersistence {

    /// 壊れたデータの退避先 — ~/.appplanter/backups/
    ///
    /// テストはアプリをホストにして動くので、ここで分けないと、壊れたデータを読む
    /// テストのたびに開発者本人の ~/.appplanter/backups に退避ファイルが溜まっていく。
    static var backupDirectory: URL {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return FileManager.default.temporaryDirectory.appendingPathComponent("AppPlanterTests-backups")
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".appplanter/backups")
    }

    /// ファイル名に使う日時表記。
    static func timestamp(at date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }

    /// 退避ファイル名。キーと日時だけで決まる純粋関数。
    static func backupFileName(for key: String, at date: Date) -> String {
        "\(key)-\(timestamp(at: date)).json"
    }

    /// インポートで上書きされる前の設定を退避するファイル名。
    static func preImportBackupFileName(at date: Date) -> String {
        "settings-before-import-\(timestamp(at: date)).json"
    }

    static func preUndoBackupFileName(at date: Date) -> String {
        "settings-before-undo-\(timestamp(at: date)).json"
    }

    /// 壊れたデータをディスクへ退避し、退避先を返す。退避できなかった場合は nil。
    @discardableResult
    static func backUpCorruptData(_ data: Data, for key: String, at date: Date = Date()) -> URL? {
        write(data, fileName: backupFileName(for: key, at: date), describedAs: "corrupt data for \(key)")
    }

    /// 退避ディレクトリへデータを書き、書けた場所を返す。書けなかった場合は nil。
    @discardableResult
    static func write(_ data: Data, fileName: String, describedAs description: String) -> URL? {
        let directory = backupDirectory
        do {
            // 中身は登録したコマンドなど。UserDefaults の plist と同じく、本人だけが読めるようにする。
            try PrivateFiles.prepareDirectory(directory)
            let fileURL = directory.appendingPathComponent(fileName)
            guard PrivateFiles.createFile(at: fileURL, contents: data) else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: fileURL.path])
            }
            return fileURL
        } catch {
            print("[AppPlanter] Failed to back up \(description): \(error.localizedDescription)")
            return nil
        }
    }

    /// 読み込み失敗時にユーザーへ提示するメッセージを組み立てる。
    /// 退避できた場合は、元データが残っていることと退避先を伝える。
    static func loadFailureMessage(_ summary: String, error: Error, backupURL: URL?) -> String {
        var message = "\(summary)\n\n\(error.localizedDescription)"
        if let backupURL {
            let notice = String(
                format: String(localized: "Your existing data was left untouched. A backup copy was saved to:\n%@"),
                backupURL.path
            )
            message += "\n\n\(notice)"
        }
        return message
    }
}

// MARK: - ストアの読み書き

extension RegistryPersistence {
    /// UserDefaults から読んだ結果。`alert` があれば、`value` は読めなかったことを表す。
    struct Loaded<Value> {
        var value: Value?
        var alert: AppLaunchAlertInfo?
    }

    /// JSON をデコードして返す。読めなかったデータはディスクへ退避し、UserDefaults の元データには触れない。
    ///
    /// 呼び出し側は `isLoading` を立てたまま結果を代入すること。
    /// そうしないと didSet の save() が、読めなかった元データを空の値で上書きしてしまう。
    @MainActor
    static func load<Value: Decodable>(
        _ type: Value.Type,
        forKey key: String,
        from defaults: UserDefaults,
        failureSummary: @autoclosure () -> String
    ) -> Loaded<Value> {
        guard let data = defaults.data(forKey: key) else { return Loaded() }
        do {
            return Loaded(value: try JSONDecoder().decode(Value.self, from: data))
        } catch {
            let backupURL = backUpCorruptData(data, for: key)
            return Loaded(alert: AppLaunchAlertInfo(
                title: String(localized: "Failed to Load Settings"),
                message: loadFailureMessage(failureSummary(), error: error, backupURL: backupURL)
            ))
        }
    }

    /// JSON にエンコードして保存する。失敗したときは利用者に見せる警告を返す。
    ///
    /// `failureMessage` はエラーの説明を受け取って本文を作る。翻訳カタログに載るよう、
    /// `String(localized:)` は呼び出し側に書く。
    @MainActor
    static func save<Value: Encodable>(
        _ value: Value,
        forKey key: String,
        to defaults: UserDefaults,
        failureMessage: (String) -> String
    ) -> AppLaunchAlertInfo? {
        do {
            defaults.set(try JSONEncoder().encode(value), forKey: key)
            return nil
        } catch {
            return AppLaunchAlertInfo(
                title: String(localized: "Failed to Save Settings"),
                message: failureMessage(error.localizedDescription)
            )
        }
    }
}
