// 앱 아이콘을 그려 Sources/Resources/AppIcon.icns로 쓴다.
// 레포 루트에서 실행한다: swift scripts/make-icon.swift
// 열린 C와 체크 표시를 겹친다.
import AppKit

func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func draw(_ size: Int, light: Bool = false) -> Data {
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
    // 작은 크기에서도 C와 체크가 붙지 않게 두 획 사이를 비운다.
    let small = size <= 32
    shade(body, light ? [0xFFFFFF, 0xE2E8F0] : [0x34475F, 0x182637], top, bottom)
    shade(stroke(body, 5), light ? [0xE3E8EE, 0xA3B4CA] : [0x566B83, 0x172333], top, bottom)

    let arc = CGMutablePath()
    arc.addArc(center: .init(x: 469, y: 512), radius: 236, startAngle: 0.88, endAngle: 2 * .pi - 0.88, clockwise: false)
    ctx.addPath(stroke(arc, small ? 108 : 92))
    ctx.setFillColor(color(light ? 0x334861 : 0xF3F6FA))
    ctx.fillPath()
    let tick = CGMutablePath()
    tick.addLines(between: [.init(x: 446, y: 551), .init(x: 557, y: 442), .init(x: 781, y: 668)])
    ctx.addPath(stroke(tick, small ? 108 : 94))
    ctx.setFillColor(color(light ? 0x33699F : 0xA8CBEC))
    ctx.fillPath()
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

if CommandLine.arguments.contains("--compare") {
    for size in [16, 32, 128, 256] {
        for light in [false, true] {
            let file = "build/icon-\(light ? "light" : "dark")-\(size).png"
            try draw(size, light: light).write(to: URL(fileURLWithPath: file))
        }
    }
    exit(0)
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
