import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

// DMG のベクター原本。座標は Finder のコンテンツ領域と同じ左上原点、単位は pt。
// 同じ曲線・文字から PNG と SVG を書き出すため、別々の素材を手で合わせる必要はない。
enum DMGLayout {
    static let width = 640
    static let height = 420
    // macOS 27 のタイトルバー 32 pt を含む。背景の領域は 640 × 420 pt。
    static let windowHeight = height + 32
    static let iconSize = 96
    static let appPosition = (184, 204)
    static let applicationsPosition = (456, 204)
}

final class Artwork {
    let context: CGContext
    var svg = [String]()

    init(_ context: CGContext) { self.context = context }

    static func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [
            CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255,
            CGFloat(hex & 255) / 255, alpha
        ])!
    }

    func hex(_ value: UInt32) -> String { String(format: "#%06X", value) }

    func stroke(_ path: CGPath, color: UInt32, alpha: CGFloat, width: CGFloat = 0.7) {
        context.addPath(path)
        context.setStrokeColor(Self.color(color, alpha))
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.strokePath()
        svg.append("<path d=\"\(Self.svgPath(path))\" fill=\"none\" stroke=\"\(hex(color))\" stroke-opacity=\"\(alpha)\" stroke-width=\"\(width)\" stroke-linecap=\"round\" stroke-linejoin=\"round\"/>")
    }

    static func svgPath(_ path: CGPath) -> String {
        var result = [String]()
        func point(_ p: CGPoint) -> String { String(format: "%.3f %.3f", p.x, p.y) }
        path.applyWithBlock { pointer in
            let e = pointer.pointee
            switch e.type {
            case .moveToPoint: result.append("M" + point(e.points[0]))
            case .addLineToPoint: result.append("L" + point(e.points[0]))
            case .addQuadCurveToPoint: result.append("Q" + point(e.points[0]) + " " + point(e.points[1]))
            case .addCurveToPoint: result.append("C" + point(e.points[0]) + " " + point(e.points[1]) + " " + point(e.points[2]))
            case .closeSubpath: result.append("Z")
            @unknown default: break
            }
        }
        return result.joined(separator: " ")
    }

    func curve(_ start: CGPoint, _ c1: CGPoint, _ c2: CGPoint, _ end: CGPoint,
               color: UInt32, alpha: CGFloat, width: CGFloat = 0.7) {
        let p = CGMutablePath()
        p.move(to: start)
        p.addCurve(to: end, control1: c1, control2: c2)
        stroke(p, color: color, alpha: alpha, width: width)
    }

    // 楕円の放射光。中心を白くせず、暗い地の色を残す。
    func glow(id: String, center: CGPoint, radius: CGSize, color: UInt32, alpha: CGFloat) {
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                  colors: [Self.color(color, alpha), Self.color(color, 0)] as CFArray,
                                  locations: [0, 1])!
        context.saveGState()
        context.translateBy(x: center.x, y: center.y)
        context.scaleBy(x: radius.width, y: radius.height)
        context.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0,
                                   endCenter: .zero, endRadius: 1, options: [])
        context.restoreGState()
        svg.append("<defs><radialGradient id=\"\(id)\"><stop stop-color=\"\(hex(color))\" stop-opacity=\"\(alpha)\"/><stop offset=\"1\" stop-color=\"\(hex(color))\" stop-opacity=\"0\"/></radialGradient></defs><ellipse cx=\"\(center.x)\" cy=\"\(center.y)\" rx=\"\(radius.width)\" ry=\"\(radius.height)\" fill=\"url(#\(id))\"/>")
    }

    func text(_ value: String, baseline: CGFloat, size: CGFloat, weight: NSFont.Weight,
              color: UInt32, tracking: CGFloat = 0) {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: [
            .font: font, .foregroundColor: NSColor(cgColor: Self.color(color))!, .kern: tracking
        ]))
        let x = (CGFloat(DMGLayout.width) - CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))) / 2
        context.saveGState()
        context.translateBy(x: x, y: baseline)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()

        // SVG ではシステムフォントをアウトライン化。配布先のフォントに依存しない。
        let outlines = CGMutablePath()
        for item in CTLineGetGlyphRuns(line) as NSArray {
            let run = item as! CTRun
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
            let runFont = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            for i in 0..<count {
                if let glyph = CTFontCreatePathForGlyph(runFont, glyphs[i], nil) {
                    let transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1,
                                                      tx: x + positions[i].x, ty: baseline - positions[i].y)
                    outlines.addPath(glyph, transform: transform)
                }
            }
        }
        svg.append("<!-- \(value) --><path fill=\"\(hex(color))\" d=\"\(Self.svgPath(outlines))\"/>")
    }

    func draw() {
        let colors = [Self.color(0x293B50), Self.color(0x1B2737), Self.color(0x101722)]
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                  colors: colors as CFArray, locations: [0, 0.42, 1])!
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 560, y: 420),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        svg.append("<defs><linearGradient id=\"slate\" gradientUnits=\"userSpaceOnUse\" x1=\"0\" y1=\"0\" x2=\"560\" y2=\"420\"><stop stop-color=\"#293B50\"/><stop offset=\"0.42\" stop-color=\"#1B2737\"/><stop offset=\"1\" stop-color=\"#101722\"/></linearGradient></defs><rect width=\"640\" height=\"420\" fill=\"url(#slate)\"/>")

        // 温室のフレームを思わせる弧。上部の文字・中央の操作領域には重ねない。
        curve(CGPoint(x: -70, y: 234), CGPoint(x: 3, y: 42), CGPoint(x: 120, y: -50), CGPoint(x: 230, y: -70), color: 0x8CAED4, alpha: 0.17)
        curve(CGPoint(x: -45, y: 158), CGPoint(x: 20, y: 75), CGPoint(x: 154, y: 16), CGPoint(x: 284, y: -24), color: 0x8CAED4, alpha: 0.10)
        glow(id: "horizon", center: CGPoint(x: 320, y: 324), radius: CGSize(width: 272, height: 108), color: 0x55C6AD, alpha: 0.18)
        glow(id: "seedlight", center: CGPoint(x: 320, y: 321), radius: CGSize(width: 104, height: 28), color: 0x55C6AD, alpha: 0.16)

        // 地平線と根の曲線。アイコンラベルの下に十分な空白を取る。
        curve(CGPoint(x: -20, y: 354), CGPoint(x: 170, y: 306), CGPoint(x: 452, y: 307), CGPoint(x: 660, y: 351), color: 0xA6D9B9, alpha: 0.48, width: 0.85)
        curve(CGPoint(x: -30, y: 315), CGPoint(x: 113, y: 264), CGPoint(x: 214, y: 341), CGPoint(x: 320, y: 324), color: 0x55C6AD, alpha: 0.18)
        curve(CGPoint(x: 320, y: 324), CGPoint(x: 424, y: 321), CGPoint(x: 492, y: 257), CGPoint(x: 662, y: 284), color: 0x55C6AD, alpha: 0.24)
        curve(CGPoint(x: 320, y: 324), CGPoint(x: 400, y: 345), CGPoint(x: 507, y: 351), CGPoint(x: 640, y: 315), color: 0x8CAED4, alpha: 0.16)

        // 二枚の葉を幾何学的な輪郭に抽象化。光の中心から小さく立ち上がる。
        let sprout = CGMutablePath()
        sprout.move(to: CGPoint(x: 320, y: 322))
        sprout.addCurve(to: CGPoint(x: 327, y: 293), control1: CGPoint(x: 320, y: 308), control2: CGPoint(x: 319, y: 300))
        sprout.addCurve(to: CGPoint(x: 345, y: 278), control1: CGPoint(x: 327, y: 285), control2: CGPoint(x: 336, y: 278))
        sprout.addCurve(to: CGPoint(x: 327, y: 293), control1: CGPoint(x: 342, y: 288), control2: CGPoint(x: 335, y: 294))
        sprout.move(to: CGPoint(x: 320, y: 308))
        sprout.addCurve(to: CGPoint(x: 303, y: 289), control1: CGPoint(x: 318, y: 296), control2: CGPoint(x: 311, y: 289))
        sprout.addCurve(to: CGPoint(x: 320, y: 308), control1: CGPoint(x: 304, y: 300), control2: CGPoint(x: 310, y: 305))
        stroke(sprout, color: 0xA6D9B9, alpha: 0.82, width: 1)

        // 本物の Finder アイコンの間にだけ、操作方向を示す。
        let arrow = CGMutablePath()
        arrow.move(to: CGPoint(x: 301, y: 204)); arrow.addLine(to: CGPoint(x: 339, y: 204))
        arrow.move(to: CGPoint(x: 332, y: 197)); arrow.addLine(to: CGPoint(x: 339, y: 204))
        arrow.addLine(to: CGPoint(x: 332, y: 211))
        stroke(arrow, color: 0x8CAED4, alpha: 0.85, width: 1.5)

        // Finder 側のラベルの色に備え、黒・白の両色に 4.5:1 以上の
        // コントラストがある青灰色の小さな銘板を敷く。
        for center in [DMGLayout.appPosition.0, DMGLayout.applicationsPosition.0] {
            let rect = CGRect(x: center - 69, y: 258, width: 138, height: 26)
            let plate = CGPath(roundedRect: rect, cornerWidth: 5, cornerHeight: 5, transform: nil)
            context.addPath(plate)
            context.setFillColor(Self.color(0x6F777F))
            context.fillPath()
            svg.append("<rect x=\"\(center - 69)\" y=\"258\" width=\"138\" height=\"26\" rx=\"5\" fill=\"#6F777F\"/>")
        }

        text("AppPlanter", baseline: 71, size: 35, weight: .semibold, color: 0xE7EEF4, tracking: -0.9)
        text("A space for your apps to grow.", baseline: 100, size: 13, weight: .regular, color: 0xAEBFD0, tracking: 0.15)
        text("Drag AppPlanter to Applications to install.", baseline: 364, size: 13, weight: .regular, color: 0xD5E2EB)
        text("elephantnode solutions", baseline: 398, size: 10, weight: .medium, color: 0x9AAFC0, tracking: 1.2)
    }

    static func render(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for scale in [1, 2] {
            let width = DMGLayout.width * scale, height = DMGLayout.height * scale
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw DMGError.message("Cannot create artwork bitmap")
            }
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
            let artwork = Artwork(context)
            artwork.draw()
            let name = scale == 1 ? "background.png" : "background@2x.png"
            guard let image = context.makeImage(),
                  let output = CGImageDestinationCreateWithURL(directory.appendingPathComponent(name) as CFURL,
                                                               UTType.png.identifier as CFString, 1, nil) else {
                throw DMGError.message("Cannot encode \(name)")
            }
            CGImageDestinationAddImage(output, image, [kCGImagePropertyDPIWidth: 72 * scale,
                                                       kCGImagePropertyDPIHeight: 72 * scale] as CFDictionary)
            guard CGImageDestinationFinalize(output) else { throw DMGError.message("Cannot write \(name)") }
            if scale == 1 {
                let source = """
                <svg xmlns="http://www.w3.org/2000/svg" width="640" height="420" viewBox="0 0 640 420" role="img" aria-label="AppPlanter Digital Greenhouse installation background">
                <!-- Generated by tools/dmg/Artwork.swift. Text is outlined from the macOS system font. No app or folder icons are baked in. -->
                \(artwork.svg.joined(separator: "\n"))
                </svg>
                """
                try source.write(to: directory.appendingPathComponent("background.svg"), atomically: true, encoding: .utf8)
            }
        }
    }
}
