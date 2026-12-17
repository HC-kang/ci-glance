// dmg 창의 바탕 그림을 그려 scripts/dmg/background.tiff(1x, 2x)로 쓴다.
// 레포 루트에서 실행한다: swift scripts/make-dmg-background.swift
// 아이콘 자리는 scripts/dmg/settings.py의 icon_locations와 맞춘다.
//
// Finder는 아이콘 이름을 라이트 모드에서 검정, 다크 모드에서 흰색으로 그린다. 바탕 그림을 보고 색을 바꾸지 않는다.
// 그래서 이름이 놓이는 줄을 두 색의 대비가 거의 같아지는 중간 밝기(상대 휘도 약 0.18)로 칠하고,
// 그 줄의 모든 화소에서 검정과 흰색의 대비가 minContrast 이상인지 잰다. 못 미치면 실패한다.
import AppKit

let W: CGFloat = 640, H: CGFloat = 400
let left = CGPoint(x: 170, y: H - 190), right = CGPoint(x: 470, y: H - 190)
/// 아이콘 크기 112, 글자 크기 13일 때 Finder가 이름을 그리는 줄(위에서 잰 y).
let labelRows: ClosedRange<CGFloat> = 248...272
let minContrast = 4.0

func rgb(_ hex: Int, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}

func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, at p: CGPoint, center: Bool = false) {
    let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .kern: size > 16 ? -0.3 : 0]
    let str = NSAttributedString(string: s, attributes: a)
    str.draw(at: CGPoint(x: center ? p.x - str.size().width / 2 : p.x, y: p.y))
}

func render(scale: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: W, height: H)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let space = CGColorSpace(name: CGColorSpace.sRGB)!

    // 바탕: 위는 밝은 강철색, 이름 줄은 중간 밝기, 아래는 짙게
    let base = CGGradient(colorsSpace: space, colors: [rgb(0x6F8CB8).cgColor, rgb(0x5674A0).cgColor, rgb(0x5674A0).cgColor, rgb(0x46628C).cgColor] as CFArray,
                          locations: [0, 0.58, 0.72, 1])!
    ctx.drawLinearGradient(base, start: CGPoint(x: 0, y: H), end: CGPoint(x: 0, y: 0), options: [])

    // 옅은 점 무늬
    rgb(0xFFFFFF, 0.07).setFill()
    for x in stride(from: CGFloat(20), to: W, by: 20) {
        for y in stride(from: CGFloat(20), to: H, by: 20) where !(labelRows.lowerBound - 4...labelRows.upperBound + 4).contains(H - y) {
            NSBezierPath(ovalIn: CGRect(x: x - 0.7, y: y - 0.7, width: 1.4, height: 1.4)).fill()
        }
    }
    // 아이콘 뒤의 은은한 빛. 이름 줄에는 닿지 않게 작게 둔다.
    for (p, a) in [(left, 0.16), (right, 0.10)] {
        let g = CGGradient(colorsSpace: space, colors: [rgb(0xFFFFFF, a).cgColor, rgb(0xFFFFFF, 0).cgColor] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(g, startCenter: CGPoint(x: p.x, y: p.y + 6), startRadius: 0, endCenter: CGPoint(x: p.x, y: p.y + 6), endRadius: 76, options: [])
    }

    // 머리: 작은 아이콘과 이름
    if let icon = NSImage(contentsOfFile: "Sources/Resources/AppIcon.icns") {
        // 아이콘의 둘레 여백(1024 중 100)을 빼고 둥근 몸통만 그린다.
        let box = CGRect(x: 30, y: H - 60, width: 32, height: 32)
        let full = box.insetBy(dx: -box.width * 100 / 824, dy: -box.height * 100 / 824)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 4, color: rgb(0x0B1A30, 0.35).cgColor)
        NSBezierPath(roundedRect: box, xRadius: 7.2, yRadius: 7.2).addClip()
        icon.draw(in: full)
        ctx.restoreGState()
    }
    text("CI Glance", 19, .bold, rgb(0xFFFFFF), at: CGPoint(x: 70, y: H - 47))
    text("GitHub Actions를 메뉴 막대에서", 11.5, .regular, rgb(0xFFFFFF, 0.8), at: CGPoint(x: 71, y: H - 62))

    // 가운데 화살표: 왼쪽은 흐리고 오른쪽으로 갈수록 또렷하게
    let from = CGPoint(x: left.x + 78, y: left.y - 6), to = CGPoint(x: right.x - 80, y: right.y - 6)
    let control = CGPoint(x: (from.x + to.x) / 2, y: from.y + 26)
    let arrow = CGMutablePath()
    arrow.move(to: from)
    arrow.addQuadCurve(to: to, control: control)
    let angle = atan2(to.y - control.y, to.x - control.x)
    let headLen: CGFloat = 12, spread: CGFloat = 0.5
    let head = CGMutablePath()
    head.move(to: CGPoint(x: to.x - headLen * cos(angle - spread), y: to.y - headLen * sin(angle - spread)))
    head.addLine(to: to)
    head.addLine(to: CGPoint(x: to.x - headLen * cos(angle + spread), y: to.y - headLen * sin(angle + spread)))
    ctx.saveGState()
    ctx.addPath(arrow.copy(strokingWithWidth: 4, lineCap: .round, lineJoin: .round, miterLimit: 1))
    ctx.addPath(head.copy(strokingWithWidth: 4, lineCap: .round, lineJoin: .round, miterLimit: 1))
    ctx.clip()
    let grad = CGGradient(colorsSpace: space, colors: [rgb(0xFFFFFF, 0.35).cgColor, rgb(0xFFFFFF).cgColor] as CFArray, locations: nil)!
    ctx.drawLinearGradient(grad, start: CGPoint(x: from.x, y: 0), end: CGPoint(x: to.x, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()

    // 아래 안내
    let pill = CGRect(x: W / 2 - 170, y: 58, width: 340, height: 34)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 10, color: rgb(0x0B1A30, 0.30).cgColor)
    rgb(0xFFFFFF).setFill()
    NSBezierPath(roundedRect: pill, xRadius: 17, yRadius: 17).fill()
    ctx.restoreGState()
    text("CI Glance를 Applications 폴더로 끌어 넣으세요", 13, .semibold, rgb(0x1F2328), at: CGPoint(x: W / 2, y: pill.minY + 9), center: true)
    text("처음 열 때 막히면 시스템 설정 › 개인정보 보호 및 보안에서 「그래도 열기」를 누르세요", 10.5, .medium, rgb(0xFFFFFF, 0.88), at: CGPoint(x: W / 2, y: 30), center: true)

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

/// 이름 줄의 화소마다 검정 글자와 흰 글자의 대비(WCAG)를 재서 가장 나쁜 값을 준다.
func labelContrast(_ rep: NSBitmapImageRep, scale: CGFloat) -> (black: Double, white: Double) {
    func linear(_ c: CGFloat) -> Double { let c = Double(c); return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    var worstBlack = Double.infinity, worstWhite = Double.infinity
    for center in [left.x, right.x] {
        for x in stride(from: (center - 55) * scale, through: (center + 55) * scale, by: 1) {
            for y in stride(from: labelRows.lowerBound * scale, through: labelRows.upperBound * scale, by: 1) {
                guard let c = rep.colorAt(x: Int(x), y: Int(y))?.usingColorSpace(.sRGB) else { continue }
                let l = 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
                worstBlack = min(worstBlack, (l + 0.05) / 0.05)
                worstWhite = min(worstWhite, 1.05 / (l + 0.05))
            }
        }
    }
    return (worstBlack, worstWhite)
}

let tmp = FileManager.default.temporaryDirectory
var files: [String] = []
for (scale, name) in [(CGFloat(1), "bg.png"), (2, "bg@2x.png")] {
    let rep = render(scale: scale)
    let (black, white) = labelContrast(rep, scale: scale)
    print(String(format: "%@: 이름 줄의 최저 대비 검정 %.2f, 흰색 %.2f", name, black, white))
    guard black >= minContrast, white >= minContrast else {
        print("✗ 이름 줄의 대비가 \(minContrast)보다 낮다. 라이트나 다크 모드에서 이름이 흐리게 보인다.")
        exit(1)
    }
    let url = tmp.appendingPathComponent(name)
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
    files.append(url.path)
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/tiffutil")
p.arguments = ["-cathidpicheck"] + files + ["-out", "scripts/dmg/background.tiff"]
try! p.run(); p.waitUntilExit()
print("미리 보기: \(files[1])")
print("✓ scripts/dmg/background.tiff")
