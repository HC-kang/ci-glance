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

struct ToolButton: ButtonStyle {
    var active = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .foregroundColor(active ? .accentColor : .primary)
            .padding(.horizontal, 9).frame(height: 26)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill((active ? Color.accentColor : Color.primary)
                        .opacity(configuration.isPressed ? 0.18 : active ? 0.13 : 0.055))
            }
            .contentShape(Rectangle())
    }
}

struct StatusGlyph: View {
    let state: RunState
    var current = true
    var body: some View {
        let color = current ? state.tint : Color.secondary
        Image(systemName: state.symbol)
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(color)
            .frame(width: 28, height: 28)
            .background(color.opacity(0.115), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .accessibilityHidden(true)
    }
}
