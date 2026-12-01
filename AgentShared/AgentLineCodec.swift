import Foundation

/// 改行区切りの JSON（1 行に 1 つ）の読み書き。ソケットと MCP の stdio の両方で使う。
///
/// 読み取りは、届いたバイト列をためて、改行までを 1 行として取り出す。改行の無いまま
/// `maxLineBytes` を超えたら、相手がおかしいとみなして止める（メモリを際限なく使わないため）。
nonisolated struct AgentLineBuffer: Sendable {
    static let maxLineBytes = 1_048_576

    enum Failure: Error, Equatable {
        case lineTooLong
    }

    private var pending = Data()

    /// 届いたバイト列を足し、そろった行を返す。空行は飛ばす。
    mutating func append(_ data: Data) throws(Failure) -> [Data] {
        pending.append(data)
        var lines: [Data] = []
        while let newline = pending.firstIndex(of: 0x0A) {
            var line = pending[pending.startIndex..<newline]
            if line.last == 0x0D { line = line.dropLast() }
            pending = Data(pending[pending.index(after: newline)...])
            if !line.isEmpty { lines.append(Data(line)) }
        }
        if pending.count > Self.maxLineBytes {
            pending = Data()
            throw .lineTooLong
        }
        return lines
    }
}

nonisolated enum AgentLineCodec {
    /// 1 行の JSON（末尾に改行を付ける）。改行やスラッシュはエスケープされるので、行が割れることはない。
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(value)
        data.append(0x0A)
        return data
    }

    static func decode<T: Decodable>(_ type: T.Type, from line: Data) throws -> T {
        try JSONDecoder().decode(type, from: line)
    }
}
