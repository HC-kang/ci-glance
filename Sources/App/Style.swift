import SwiftUI

/// 창 안쪽은 16pt, 항목 사이에는 8pt, 한 항목 안에서는 4pt를 둔다.
/// 상태색은 기호와 수에 쓴다. 선택과 조작은 시스템 강조색으로 구분한다.
enum Style {
    static let inset: CGFloat = 16
    static let gap: CGFloat = 8
    static let tight: CGFloat = 4
    static let radius: CGFloat = 7
    static let emptySymbol = Font.largeTitle
    static let title = Font.title3.weight(.semibold)
    static let count = Font.system(size: 20, weight: .semibold, design: .rounded)
    static let heading = Font.headline
    static let label = Font.callout.weight(.semibold)
    static let detail = Font.callout
    static let caption = Font.caption
    static let code = Font.system(size: 11, design: .monospaced)
    static let secondary = Color.secondary
    static let selection = Color.accentColor.opacity(0.14)
    static let hover = Color.primary.opacity(0.055)
    static let surface = Color(nsColor: .textBackgroundColor)

    static func ink(_ state: RunState, _ scheme: ColorScheme) -> Color {
        switch state {
        case .failed: return scheme == .light ? Color(red: 0.75, green: 0.11, blue: 0.16) : Color(red: 1, green: 0.41, blue: 0.39)
        case .waiting, .undeployed: return scheme == .light ? Color(red: 0.64, green: 0.32, blue: 0.02) : .orange
        case .running: return scheme == .light ? Color(red: 0.10, green: 0.33, blue: 0.77) : .cyan
        case .deployPending: return scheme == .light ? Color(red: 0.48, green: 0.22, blue: 0.70) : .purple
        case .queued: return .primary
        default: return state.tint
        }
    }
}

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
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Style.detail)
            .foregroundColor(active ? .accentColor : .primary)
            .padding(.horizontal, Style.gap).frame(height: 26)
            .background {
                RoundedRectangle(cornerRadius: Style.radius, style: .continuous)
                    .fill((active ? Color.accentColor : Color.primary)
                        .opacity(configuration.isPressed ? 0.18 : active ? 0.13 : hovering ? 0.055 : 0))
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

struct StatusGlyph: View {
    let state: RunState
    var current = true
    var body: some View {
        let color = current ? state.tint : Color.secondary
        Image(systemName: state.symbol)
            .font(.system(size: 16, weight: .medium))
            .foregroundColor(color)
            .frame(width: 20, height: 20)
            .accessibilityHidden(true)
    }
}
