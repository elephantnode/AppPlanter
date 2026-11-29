import Foundation

enum DMGError: Error { case message(String) }

extension Data {
    mutating func bigEndian(_ value: UInt32) {
        var value = value.bigEndian
        Swift.withUnsafeBytes(of: &value) { append(contentsOf: $0) }
    }
    mutating func ascii(_ string: String) { append(contentsOf: string.utf8) }
}

// .DS_Store のうち、この DMG が使う一枚の B-tree leaf だけを書く。
// 形式の出典と割り付けは docs/DMG_DESIGN.md。汎用データベースにはしない。
enum FinderStore {
    struct Record {
        let name: String
        let code: String
        let type: String
        let value: Data
        var encoded: Data {
            var data = Data()
            data.bigEndian(UInt32(name.utf16.count))
            data.append(name.data(using: .utf16BigEndian)!)
            data.ascii(code); data.ascii(type)
            if type == "blob" { data.bigEndian(UInt32(value.count)) }
            data.append(value)
            return data
        }
    }

    static func plist(_ value: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
    }

    // Finder の backgroundImageAlias は bookmark ではなく Carbon Alias を要求する。
    // 実際にマウント済みの画像への参照を作り、ボリューム ID とファイル ID を保つ。
    static func imageAlias(_ url: URL) throws -> Data {
        guard let alias = url.withUnsafeFileSystemRepresentation({ AppPlanterCreateImageAlias($0) }) else {
            throw DMGError.message("Cannot create Finder background alias: \(url.path)")
        }
        return alias as Data
    }

    static func write(to volume: URL) throws {
        let alias = try imageAlias(volume.appendingPathComponent(".background/background.tiff"))
        let window: [String: Any] = [
            "WindowBounds": "{{120, 120}, {640, \(DMGLayout.windowHeight)}}", "ShowStatusBar": false,
            "ShowTabView": false, "ShowToolbar": false, "ShowPathbar": false,
            "ShowSidebar": false, "ContainerShowSidebar": false,
            "PreviewPaneVisibility": false, "SidebarWidth": 0
        ]
        let view: [String: Any] = [
            "viewOptionsVersion": 1, "backgroundType": 2, "backgroundImageAlias": alias,
            "backgroundColorRed": 0.063, "backgroundColorGreen": 0.09, "backgroundColorBlue": 0.133,
            "iconSize": Double(DMGLayout.iconSize), "textSize": 12.0, "labelOnBottom": true,
            "showIconPreview": false, "showItemInfo": false, "arrangeBy": "none",
            "gridOffsetX": 0.0, "gridOffsetY": 0.0, "gridSpacing": 100.0,
            "scrollPositionX": 0.0, "scrollPositionY": 0.0
        ]
        var version = Data(); version.bigEndian(1)
        var records = [
            Record(name: ".", code: "bwsp", type: "blob", value: try plist(window)),
            Record(name: ".", code: "icvp", type: "blob", value: try plist(view)),
            Record(name: ".", code: "icvl", type: "type", value: Data("icnv".utf8)),
            Record(name: ".", code: "vSrn", type: "long", value: version)
        ]
        for (name, point) in [("AppPlanter.app", DMGLayout.appPosition), ("Applications", DMGLayout.applicationsPosition)] {
            var position = Data()
            for value in [UInt32(point.0), UInt32(point.1), 0xFFFFFFFF, 0xFFFF0000] { position.bigEndian(value) }
            records.append(Record(name: name, code: "Iloc", type: "blob", value: position))
        }
        records.sort { ($0.name.lowercased(), $0.code) < ($1.name.lowercased(), $1.code) }
        var leaf = Data(); leaf.bigEndian(0); leaf.bigEndian(UInt32(records.count))
        for record in records { leaf.append(record.encoded) }
        guard leaf.count <= 4096 else { throw DMGError.message("Finder metadata exceeds single 4096-byte leaf") }

        // オフセットはファイル先頭の 4 バイトを除いた位置。header [0,64)、
        // master [64,96)、allocator [2048,4096)、leaf [4096,8192)。
        var file = Data(repeating: 0, count: 8196)
        func put(_ data: Data, at offset: Int) { file.replaceSubrange(offset..<(offset + data.count), with: data) }
        var header = Data(); header.bigEndian(1); header.ascii("Bud1")
        for value: UInt32 in [2048, 2048, 2048] { header.bigEndian(value) }
        put(header, at: 0)
        var master = Data()
        for value: UInt32 in [2, 0, UInt32(records.count), 1, 4096] { master.bigEndian(value) }
        put(master, at: 68); put(leaf, at: 4100)

        var allocator = Data(); allocator.bigEndian(3); allocator.bigEndian(0)
        for index in 0..<256 {
            allocator.bigEndian(index == 0 ? 2048 | 11 : index == 1 ? 64 | 5 : index == 2 ? 4096 | 12 : 0)
        }
        allocator.bigEndian(1); allocator.append(4); allocator.ascii("DSDB"); allocator.bigEndian(1)
        // 未使用領域を 2^31 までの buddy free list に記録する。
        for power in 0..<32 {
            let offset: UInt32? = power == 5 ? 96 : (7...10).contains(power) ? UInt32(1 << power)
                : (13...30).contains(power) ? UInt32(1 << power) : nil
            allocator.bigEndian(offset == nil ? 0 : 1)
            if let offset = offset { allocator.bigEndian(offset) }
        }
        guard allocator.count <= 2048 else { throw DMGError.message("Finder allocator overflow") }
        put(allocator, at: 2052)
        try file.write(to: volume.appendingPathComponent(".DS_Store"), options: .atomic)
    }
}
