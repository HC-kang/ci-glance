import SwiftUI

extension RunState {
    var symbol: String {
        switch self {
        case .failed: return "xmark.octagon.fill"
        case .running: return "arrow.triangle.2.circlepath"
        case .queued: return "clock"
        case .waiting: return "hand.raised.fill"
        case .undeployed: return "exclamationmark.triangle.fill"
        case .deployPending: return "shippingbox"
        case .success: return "checkmark.circle"
        case .cancelled: return "slash.circle"
        case .skipped: return "minus.circle"
        }
    }

    var tint: Color {
        switch self {
        case .failed: return .red
        case .running: return .blue
        case .waiting, .undeployed: return .orange
        case .deployPending: return .purple
        case .success: return .green
        case .queued, .cancelled, .skipped: return .secondary
        }
    }
}

extension Job {
    var state: RunState {
        guard status == "completed" else {
            return status == "in_progress" ? .running : status == "waiting" ? .waiting : .queued
        }
        if RunState.failures.contains(conclusion ?? "") { return .failed }
        return conclusion == "success" ? .success : conclusion == "cancelled" ? .cancelled : .skipped
    }
    var label: String { conclusion == "skipped" ? "건너뜀" : state.label }
}

enum Format {
    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total >= 3600 { return "\(total / 3600)시간 \(total % 3600 / 60)분" }
        if total >= 60 { return "\(total / 60)분 \(total % 60)초" }
        return "\(total)초"
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = format
        return f
    }
    private static let clock = formatter("HH:mm"), day = formatter("M월 d일 HH:mm")

    static func time(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? clock.string(from: date) : day.string(from: date)
    }
}

/// 메뉴 막대에 그릴 그림. 메뉴 막대 색에 맞게 바뀌도록 한 색으로 그린다.
enum GlanceImage {
    static func draw(_ parts: [(symbol: String, count: Int?)]) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let text: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let pieces: [(NSImage, NSString)] = parts.compactMap { part in
            NSImage(systemSymbolName: part.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
                .map { ($0, (part.count.map(String.init) ?? "") as NSString) }
        }
        let widths = pieces.map { $0.0.size.width + ($0.1.length > 0 ? 2 + $0.1.size(withAttributes: text).width : 0) }
        let width = widths.reduce(0, +) + CGFloat(max(0, pieces.count - 1)) * 6
        let image = NSImage(size: NSSize(width: ceil(width), height: 18), flipped: false) { _ in
            var x: CGFloat = 0
            for ((symbol, count), width) in zip(pieces, widths) {
                symbol.draw(at: NSPoint(x: x, y: (18 - symbol.size.height) / 2), from: .zero, operation: .sourceOver, fraction: 1)
                let size = count.size(withAttributes: text)
                count.draw(at: NSPoint(x: x + symbol.size.width + 2, y: (18 - size.height) / 2), withAttributes: text)
                x += width + 6
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
