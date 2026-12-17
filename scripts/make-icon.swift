// 앱 아이콘을 그려 Sources/Resources/AppIcon.icns로 쓴다.
// 레포 루트에서 실행한다: swift scripts/make-icon.swift
// 열린 C와 체크 표시를 겹친다.
import AppKit

func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func draw(_ size: Int) -> Data {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    let body = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)
    let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
    func shade(_ path: CGPath, _ palette: [Int], _ from: CGPoint, _ to: CGPoint) {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        let gradient = CGGradient(colorsSpace: rgb, colors: palette.map { color($0) } as CFArray, locations: nil)!
        ctx.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }
    func stroke(_ path: CGPath, _ width: CGFloat) -> CGPath {
        path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1)
    }
    let top = CGPoint(x: 460, y: 924), bottom = CGPoint(x: 564, y: 100)
    ctx.saveGState()
    ctx.setShadow(offset: .init(width: 0, height: -15), blur: 28, color: color(0x061120, 0.32))
    ctx.addPath(body)
    ctx.fillPath()
    ctx.restoreGState()
    shade(body, [0x303C56, 0x111D32, 0x081123], top, bottom)
    shade(stroke(body, 6), [0x627694, 0x0B1527], top, bottom)

    // 두 리본이 왼쪽에서 겹쳐 열린 C를 만든다. 작은 크기에서는 체크를 굵게 그린다.
    let small = size <= 32
    let blue = CGMutablePath()
    blue.move(to: .init(x: 181, y: 502))
    blue.addCurve(to: .init(x: 649, y: 256), control1: .init(x: 181, y: 257), control2: .init(x: 432, y: 102))
    blue.addCurve(to: .init(x: 586, y: 370), control1: .init(x: 729, y: 310), control2: .init(x: 664, y: 417))
    blue.addCurve(to: .init(x: 318, y: 515), control1: .init(x: 456, y: 290), control2: .init(x: 318, y: 383))
    blue.addLine(to: .init(x: 318, y: 635))
    blue.addLine(to: .init(x: 181, y: 535))
    blue.closeSubpath()
    shade(blue, [0x05114A, 0x3156FF, 0x885BFF, 0xCB8AFF], .init(x: 238, y: 515), .init(x: 626, y: 224))
    let sky = CGMutablePath()
    sky.move(to: .init(x: 181, y: 502))
    sky.addCurve(to: .init(x: 649, y: 768), control1: .init(x: 181, y: 754), control2: .init(x: 440, y: 928))
    sky.addCurve(to: .init(x: 586, y: 654), control1: .init(x: 729, y: 714), control2: .init(x: 664, y: 607))
    sky.addCurve(to: .init(x: 318, y: 502), control1: .init(x: 464, y: 728), control2: .init(x: 318, y: 648))
    sky.addCurve(to: .init(x: 181, y: 502), control1: .init(x: 318, y: 401), control2: .init(x: 181, y: 401))
    shade(sky, [0xC2FCFF, 0x38E3FF, 0x158BFF], .init(x: 566, y: 833), .init(x: 234, y: 438))
    let tick = CGMutablePath()
    tick.addLines(between: [.init(x: 433, y: 548), .init(x: 548, y: 439), .init(x: 791, y: 682)])
    let check = stroke(tick, small ? 115 : 107)
    ctx.saveGState()
    ctx.setShadow(offset: .init(width: 0, height: -12), blur: 28, color: color(0x00FFBA, 0.24))
    ctx.addPath(check)
    ctx.fillPath()
    ctx.restoreGState()
    shade(check, [0xD6FFF8, 0x63FFD2, 0x05DDA7], .init(x: 700, y: 720), .init(x: 500, y: 385))
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

try draw(256).write(to: URL(fileURLWithPath: "docs/images/icon.png"))
let set = FileManager.default.temporaryDirectory.appendingPathComponent("CIGlance-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", "Sources/Resources/AppIcon.icns"]
try tool.run(); tool.waitUntilExit()
try FileManager.default.removeItem(at: set)
exit(tool.terminationStatus)
