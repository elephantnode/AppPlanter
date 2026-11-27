import XCTest
@testable import AppPlanter

final class TLSClientHelloParserTests: XCTestCase {

    static func u16(_ value: Int) -> [UInt8] { [UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)] }

    static func handshake(serverName: String?) -> [UInt8] {
        var extensions: [UInt8] = u16(0x000A) + u16(4) + [0, 2, 0, 0x1D]
        if let serverName {
            let name = Array(serverName.utf8)
            let entry: [UInt8] = [0] + u16(name.count) + name
            extensions += u16(0) + u16(entry.count + 2) + u16(entry.count) + entry
        }
        var body: [UInt8] = [3, 3] + [UInt8](repeating: 7, count: 32)
        body += [32] + [UInt8](repeating: 1, count: 32)
        body += u16(2) + [0x13, 0x01]
        body += [1, 0]
        body += u16(extensions.count) + extensions
        return [1, 0] + u16(body.count) + body
    }

    static func records(_ handshake: [UInt8], split: Int? = nil) -> Data {
        let chunks = split.map { [Array(handshake[..<$0]), Array(handshake[$0...])] } ?? [handshake]
        return Data(chunks.flatMap { [0x16, 3, 1] + u16($0.count) + $0 })
    }

    func testReadsServerName() {
        XCTAssertEqual(TLSClientHelloParser.parse(Self.records(Self.handshake(serverName: "MyApp.test"))), .serverName("myapp.test"))
        XCTAssertEqual(TLSClientHelloParser.parse(Self.records(Self.handshake(serverName: nil))), .noServerName)
    }

    /// どこで途切れても、誤った答えを出さずに続きを待つ。
    func testEveryTruncationNeedsMoreData() {
        let data = Self.records(Self.handshake(serverName: "myapp.test"))
        for count in 0..<data.count {
            XCTAssertEqual(TLSClientHelloParser.parse(data.prefix(count)), .needsMoreData, "\(count)")
        }
    }

    func testReadsHandshakeSplitAcrossRecords() {
        let handshake = Self.handshake(serverName: "myapp.test")
        for split in 1..<handshake.count {
            XCTAssertEqual(TLSClientHelloParser.parse(Self.records(handshake, split: split)), .serverName("myapp.test"))
        }
    }

    func testTrailingDataIsIgnored() {
        XCTAssertEqual(TLSClientHelloParser.parse(Self.records(Self.handshake(serverName: "a.test")) + Data([0x14, 3, 3])), .serverName("a.test"))
    }

    func testRejectsNonTLS() {
        XCTAssertEqual(TLSClientHelloParser.parse(Data("GET / HTTP/1.1\r\n".utf8)), .notTLS)
        XCTAssertEqual(TLSClientHelloParser.parse(Data([0x16, 3, 1, 0, 4, 2, 0, 0, 0])), .notTLS)
        XCTAssertEqual(TLSClientHelloParser.parse(Data([0x16, 3, 1, 0, 0])), .notTLS)
        XCTAssertEqual(TLSClientHelloParser.parse(Data([0x16, 3, 1, 0xFF, 0xFF])), .notTLS)
    }

    /// 壊れた入力で落ちない。
    func testMutatedInputDoesNotCrash() {
        let base = [UInt8](Self.records(Self.handshake(serverName: "myapp.test")))
        for index in base.indices {
            for value: UInt8 in [0, 1, 0x7F, 0xFF] {
                var mutated = base
                mutated[index] = value
                _ = TLSClientHelloParser.parse(Data(mutated))
            }
        }
    }
}
