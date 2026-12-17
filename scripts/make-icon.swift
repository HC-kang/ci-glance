// 앱 아이콘을 그려 Sources/Resources/AppIcon.icns로 쓴다.
// 레포 루트에서 실행한다: swift scripts/make-icon.swift
// 그림: 세 줄의 실행이 길이가 다르게 나아가고, 끝에 성공, 실패, 도는 중 표시가 있다.
import AppKit

func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func draw(_ size: Int) -> Data {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    let body = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.addPath(body); ctx.setFillColor(color(0xF4EFE4)); ctx.fillPath()
    ctx.setLineCap(.round); ctx.setLineJoin(.round)
    for (y, end, hex) in [(700, 610, 0x2E7D6B), (512, 470, 0xC2452D), (324, 350, 0x3B5B92)] as [(CGFloat, CGFloat, Int)] {
        ctx.setLineWidth(64); ctx.setStrokeColor(color(hex, 0.18))
        ctx.move(to: CGPoint(x: 240, y: y)); ctx.addLine(to: CGPoint(x: 784, y: y)); ctx.strokePath()
        ctx.setStrokeColor(color(hex))
        ctx.move(to: CGPoint(x: 240, y: y)); ctx.addLine(to: CGPoint(x: end, y: y)); ctx.strokePath()
        ctx.setFillColor(color(hex)); ctx.fillEllipse(in: CGRect(x: end + 34, y: y - 72, width: 144, height: 144))
        ctx.setLineWidth(22); ctx.setStrokeColor(color(0xF4EFE4))
        let x = end + 106
        switch hex {
        case 0x2E7D6B: ctx.addLines(between: [CGPoint(x: x - 34, y: y), CGPoint(x: x - 8, y: y - 28), CGPoint(x: x + 36, y: y + 30)])
        case 0xC2452D:
            ctx.addLines(between: [CGPoint(x: x - 28, y: y - 28), CGPoint(x: x + 28, y: y + 28)])
            ctx.move(to: CGPoint(x: x - 28, y: y + 28)); ctx.addLine(to: CGPoint(x: x + 28, y: y - 28))
        default: ctx.addArc(center: CGPoint(x: x, y: y), radius: 34, startAngle: 0.6, endAngle: 5.4, clockwise: false)
        }
        ctx.strokePath()
    }
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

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
