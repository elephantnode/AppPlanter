import Foundation

/// 作業ディレクトリの中身からプロジェクト種別を推測し、起動コマンドを提案する。
///
/// もとは EditDevAppSheet の private メソッドだったが、CLI（URL スキーム）経由の登録でも
/// コマンド省略時に同じ提案を使いたいので切り出した。
enum ProjectCommandDetector {
    static func suggestedCommand(at directoryURL: URL) -> String? {
        let fm = FileManager.default

        func exists(_ filename: String) -> Bool {
            fm.fileExists(atPath: directoryURL.appendingPathComponent(filename).path)
        }

        if exists("package.json") {
            // pnpm / yarn / npm の優先順位で検出
            if exists("pnpm-lock.yaml") { return "pnpm dev" }
            if exists("yarn.lock") { return "yarn dev" }
            return "npm run dev"
        }

        if exists("docker-compose.yml") || exists("compose.yml") {
            return "docker compose up"
        }

        if exists("Cargo.toml") {
            return "cargo run"
        }

        if exists("pyproject.toml") {
            return "python3 -m uvicorn main:app --reload"
        }

        if exists("requirements.txt") {
            return "python3 app.py"
        }

        if exists("Makefile") {
            return "make"
        }

        return nil
    }
}
