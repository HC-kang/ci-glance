// dmg 창의 바탕 그림을 그려 scripts/dmg/background.tiff(1x, 2x)로 쓴다.
// 레포 루트에서 실행한다: swift scripts/make-dmg-background.swift
// 아이콘 자리는 scripts/dmg/settings.py의 icon_locations와 맞춘다.
import AppKit

let W: CGFloat = 640, H: CGFloat = 400
let left = CGPoint(x: 170, y: H - 190), right = CGPoint(x: 470, y: H - 190)

func rgb(_ hex: Int, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}

func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, at p: CGPoint, center: Bool = false) {
    let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .kern: size > 16 ? -0.3 : 0]
    let str = NSAttributedString(string: s, attributes: a)
    let w = str.size().width
    str.draw(at: CGPoint(x: center ? p.x - w / 2 : p.x, y: p.y))
}

func render(scale: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: W, height: H)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // 바탕: 흰색에서 Primer의 옅은 회색으로
    NSGradient(starting: rgb(0xFFFFFF), ending: rgb(0xEEF2F6))!.draw(in: CGRect(x: 0, y: 0, width: W, height: H), angle: -90)

    // 옅은 점 무늬
    rgb(0x8C959F, 0.13).setFill()
    for x in stride(from: CGFloat(20), to: W, by: 20) {
        for y in stride(from: CGFloat(20), to: H, by: 20) {
            NSBezierPath(ovalIn: CGRect(x: x - 0.7, y: y - 0.7, width: 1.4, height: 1.4)).fill()
        }
    }
    // 아이콘 뒤의 은은한 빛
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    for (p, c, a) in [(left, 0x54AEFF, 0.22), (right, 0x8C959F, 0.16)] {
        let g = CGGradient(colorsSpace: space, colors: [rgb(c, a).cgColor, rgb(c, 0).cgColor] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: 120, options: [])
    }

    // 머리: 작은 아이콘과 이름
    if let icon = NSImage(contentsOfFile: "Sources/Resources/AppIcon.icns") {
        // 아이콘의 둘레 여백(1024 중 100)을 빼고 둥근 몸통만 그린다.
        let box = CGRect(x: 30, y: H - 60, width: 32, height: 32)
        let full = box.insetBy(dx: -box.width * 100 / 824, dy: -box.height * 100 / 824)
        ctx.saveGState()
        NSBezierPath(roundedRect: box, xRadius: 7.2, yRadius: 7.2).addClip()
        icon.draw(in: full)
        ctx.restoreGState()
    }
    text("CI Glance", 19, .bold, rgb(0x1F2328), at: CGPoint(x: 70, y: H - 47))
    text("GitHub Actions를 메뉴 막대에서", 11.5, .regular, rgb(0x59636E), at: CGPoint(x: 71, y: H - 62))

    // 가운데 화살표: 왼쪽은 옅고 오른쪽으로 갈수록 짙은 파랑
    let from = CGPoint(x: left.x + 78, y: left.y - 6), to = CGPoint(x: right.x - 80, y: right.y - 6)
    let arrow = CGMutablePath()
    arrow.move(to: from)
    arrow.addQuadCurve(to: to, control: CGPoint(x: (from.x + to.x) / 2, y: from.y + 26))
    let control = CGPoint(x: (from.x + to.x) / 2, y: from.y + 26)
    let angle = atan2(to.y - control.y, to.x - control.x)
    let headLen: CGFloat = 12, spread: CGFloat = 0.5
    let head = CGMutablePath()
    head.move(to: CGPoint(x: to.x - headLen * cos(angle - spread), y: to.y - headLen * sin(angle - spread)))
    head.addLine(to: to)
    head.addLine(to: CGPoint(x: to.x - headLen * cos(angle + spread), y: to.y - headLen * sin(angle + spread)))
    let stroke = arrow.copy(strokingWithWidth: 4, lineCap: .round, lineJoin: .round, miterLimit: 1)
    let headStroke = head.copy(strokingWithWidth: 4, lineCap: .round, lineJoin: .round, miterLimit: 1)
    ctx.saveGState()
    ctx.addPath(stroke); ctx.addPath(headStroke); ctx.clip()
    let grad = CGGradient(colorsSpace: space, colors: [rgb(0x9CD7FF).cgColor, rgb(0x0969DA).cgColor] as CFArray, locations: nil)!
    ctx.drawLinearGradient(grad, start: CGPoint(x: from.x, y: 0), end: CGPoint(x: to.x, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()

    // 아래 안내
    let pill = CGRect(x: W / 2 - 170, y: 58, width: 340, height: 34)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 6, color: rgb(0x1F2328, 0.10).cgColor)
    rgb(0xFFFFFF).setFill()
    NSBezierPath(roundedRect: pill, xRadius: 17, yRadius: 17).fill()
    ctx.restoreGState()
    rgb(0xD1D9E0).setStroke()
    let border = NSBezierPath(roundedRect: pill.insetBy(dx: 0.5, dy: 0.5), xRadius: 16.5, yRadius: 16.5)
    border.lineWidth = 1; border.stroke()
    text("CI Glance를 Applications 폴더로 끌어 넣으세요", 13, .semibold, rgb(0x1F2328), at: CGPoint(x: W / 2, y: pill.minY + 9), center: true)
    text("처음 열 때 막히면 시스템 설정 › 개인정보 보호 및 보안에서 「그래도 열기」를 누르세요", 10.5, .regular, rgb(0x59636E), at: CGPoint(x: W / 2, y: 30), center: true)

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let tmp = FileManager.default.temporaryDirectory
var files: [String] = []
for (scale, name) in [(CGFloat(1), "bg.png"), (2, "bg@2x.png")] {
    let url = tmp.appendingPathComponent(name)
    try! render(scale: scale).representation(using: .png, properties: [:])!.write(to: url)
    files.append(url.path)
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/tiffutil")
p.arguments = ["-cathidpicheck"] + files + ["-out", "scripts/dmg/background.tiff"]
try! p.run(); p.waitUntilExit()
print("미리 보기: \(files[1])")
print("✓ scripts/dmg/background.tiff")
