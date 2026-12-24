import AppKit

/// 앱 아이콘의 열린 C 안에 상태를 그린다. 좌표는 메뉴 막대의 18pt 정사각형 기준이다.
enum GlanceImage {
    static func draw(_ glance: Glance) -> NSImage {
        let (mark, number) = glance.badge
        let text = (number.map(String.init) ?? "") as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.black
        ]
        let size = text.size(withAttributes: attributes)
        let width = number == nil ? 18 : 20 + ceil(size.width)
        let image = NSImage(size: NSSize(width: width, height: 18), flipped: false) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.saveGState()
            c.setStrokeColor(NSColor.black.cgColor)
            c.setFillColor(NSColor.black.cgColor)
            c.setLineCap(.round)
            c.setLineJoin(.round)
            c.setLineWidth(2)
            c.addArc(center: CGPoint(x: 8.5, y: 9), radius: 7, startAngle: 0.87, endAngle: 2 * .pi - 0.87, clockwise: false)
            c.strokePath()
            func line(_ points: CGPoint...) {
                c.addLines(between: points)
                c.strokePath()
            }
            func dot(_ x: CGFloat, _ y: CGFloat) {
                c.fillEllipse(in: CGRect(x: x - 1, y: y - 1, width: 2, height: 2))
            }
            switch mark {
            case .hidden:
                c.setLineWidth(1.6)
                line(.init(x: 7, y: 12), .init(x: 14, y: 5))
                line(.init(x: 10.5, y: 12), .init(x: 14, y: 8.5))
                line(.init(x: 7, y: 8.5), .init(x: 10.5, y: 5))
            case .reviewed:
                c.setLineWidth(1.7)
                c.strokeEllipse(in: CGRect(x: 7, y: 6, width: 6, height: 6))
                dot(10, 9)
            case .good:
                line(.init(x: 7, y: 9), .init(x: 10, y: 6), .init(x: 16.5, y: 12.5))
            case .failed:
                line(.init(x: 8, y: 6), .init(x: 14, y: 12))
                line(.init(x: 8, y: 12), .init(x: 14, y: 6))
            case .undeployed:
                line(.init(x: 10, y: 12), .init(x: 10, y: 9))
                dot(10, 6)
            case .waiting:
                for x in [8, 12] { line(.init(x: x, y: 11), .init(x: x, y: 7)) }
            case .overdue:
                line(.init(x: 11, y: 5), .init(x: 11, y: 12.5))
                line(.init(x: 8, y: 9.5), .init(x: 11, y: 12.5), .init(x: 14, y: 9.5))
            case .running:
                c.addLines(between: [.init(x: 8, y: 13), .init(x: 15, y: 9), .init(x: 8, y: 5)])
                c.fillPath()
            case .unsure:
                c.setLineWidth(1.7)
                c.move(to: .init(x: 8, y: 11))
                c.addCurve(to: .init(x: 10.5, y: 8), control1: .init(x: 9, y: 14), control2: .init(x: 16, y: 12))
                c.strokePath()
                dot(10.5, 5.9)
            case .lost:
                line(.init(x: 5, y: 2), .init(x: 16, y: 16))
            case .loading:
                for x in [7, 11, 15] { dot(CGFloat(x), 9) }
            case .quiet:
                line(.init(x: 8, y: 9), .init(x: 14, y: 9))
            case .setup:
                line(.init(x: 8, y: 9), .init(x: 14, y: 9))
                line(.init(x: 11, y: 6), .init(x: 11, y: 12))
            }
            c.restoreGState()
            text.draw(at: NSPoint(x: 20, y: (18 - size.height) / 2), withAttributes: attributes)
            return true
        }
        image.isTemplate = true
        return image
    }
}
