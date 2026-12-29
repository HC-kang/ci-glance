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
    static let count = Font.system(size: 15, weight: .semibold)
    static let heading = Font.headline
    static let label = Font.callout.weight(.semibold)
    static let detail = Font.callout
    static let caption = Font.caption
    static let code = Font.system(size: 11, design: .monospaced)
    static let secondary = Color(nsColor: NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return Ink.muted.nsColor(dark: dark)
    })
    static let selection = Color.accentColor.opacity(0.14)
    static let hover = Color.primary.opacity(0.055)
    static let surface = Color(nsColor: .textBackgroundColor)

    // primer/primitives의 fgColor 값. 선택과 키보드 초점은 macOS 강조색을 유지한다.
    enum Ink {
        case danger, attention, success, muted, accent, done, teal

        func color(_ scheme: ColorScheme) -> Color {
            Color(nsColor: nsColor(dark: scheme == .dark))
        }

        func nsColor(dark: Bool) -> NSColor {
            let rgb: Int
            switch self {
            case .danger: rgb = dark ? 0xf85149 : 0xd1242f
            case .attention: rgb = dark ? 0xd29922 : 0x9a6700
            case .success: rgb = dark ? 0x3fb950 : 0x1a7f37
            case .muted: rgb = dark ? 0x9198a1 : 0x59636e
            case .accent: rgb = dark ? 0x4493f8 : 0x0969da
            case .done: rgb = dark ? 0xab7df8 : 0x8250df
            case .teal: rgb = dark ? 0x39c5cf : 0x1b7c83
            }
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255,
                         green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
    }

    static func ink(_ kind: DeployEnvironment.Kind) -> Color {
        let ink: Ink
        switch kind {
        case .development: ink = .teal
        case .other: ink = .muted
        case .staging: ink = .accent
        case .production: ink = .done
        }
        return Color(nsColor: NSColor(name: nil) { ink.nsColor(dark: $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua) })
    }

    static func ink(_ state: RunState, _ scheme: ColorScheme) -> Color {
        switch state {
        case .success: return Ink.success.color(scheme)
        case .failed: return Ink.danger.color(scheme)
        case .waiting, .undeployed, .running: return Ink.attention.color(scheme)
        default: return Ink.muted.color(scheme)
        }
    }
}

enum Wording {
    static var hide: String { L("계속 안 보기", "Always hide") }
    static var openRun: String { L("GitHub에서 실행 열기", "Open run on GitHub") }
    static var compare: String { L("GitHub에서 비교 보기", "Compare on GitHub") }
    static func environment(_ name: String) -> String {
        L("\(name)에 배포한 적이 있는 브랜치입니다. 이 실행이 배포를 끝냈다는 뜻은 아닙니다.", "This branch has deployed to \(name) before. It doesn't mean this run finished a deployment.")
    }
    static func review(_ reviewed: Bool) -> String {
        reviewed ? L("확인함 되돌리기", "Undo reviewed") : L("확인함으로 표시", "Mark as reviewed")
    }
    static func available(_ release: ReleaseFeed.Release) -> String {
        L("새 판이 있습니다: \(release.version)", "Version \(release.version) is available")
    }
    static func installing(_ release: ReleaseFeed.Release) -> String {
        L("\(release.version) 판을 받아 검증하는 중입니다", "Downloading and verifying \(release.version)")
    }
}

enum Format {
    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total >= 3600 { return L("\(total / 3600)시간 \(total % 3600 / 60)분", "\(total / 3600)h \(total % 3600 / 60)m") }
        if total >= 60 { return L("\(total / 60)분 \(total % 60)초", "\(total / 60)m \(total % 60)s") }
        return L("\(total)초", "\(total)s")
    }

    static func ago(_ seconds: TimeInterval) -> String {
        switch Int(seconds) {
        case ..<60: return L("방금", "just now")
        case ..<3600: return L("\(Int(seconds) / 60)분 전", "\(Int(seconds) / 60)m ago")
        case ..<86_400: return L("\(Int(seconds) / 3600)시간 전", "\(Int(seconds) / 3600)h ago")
        default: return L("\(Int(seconds) / 86_400)일 전", "\(Int(seconds) / 86_400)d ago")
        }
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: L("ko_KR", "en_US"))
        f.dateFormat = format
        return f
    }
    private static let clock = formatter("HH:mm"), day = formatter(L("M월 d일 HH:mm", "MMM d, HH:mm"))

    static func time(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? clock.string(from: date) : day.string(from: date)
    }

    static func asOf(_ date: Date) -> String { L("\(time(date)) 기준", "As of \(time(date))") }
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
    @Environment(\.colorScheme) private var scheme

    private var symbol: String {
        switch state {
        case .failed: return "xmark.circle"
        case .undeployed: return "exclamationmark.circle"
        case .waiting: return "pause.circle"
        case .running: return "circle.lefthalf.filled"
        case .queued: return "clock"
        case .deployPending: return "ellipsis.circle"
        case .success: return "checkmark.circle"
        case .cancelled: return "slash.circle"
        case .skipped: return "minus.circle"
        }
    }

    var body: some View {
        Glyph(symbol: symbol, color: current || state == .success ? Style.ink(state, scheme) : Style.secondary)
    }
}

struct Glyph: View {
    let symbol: String
    let color: Color
    var body: some View {
        Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundColor(color)
            .frame(width: 20, height: 20).accessibilityHidden(true)
    }
}
