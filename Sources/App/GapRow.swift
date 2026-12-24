import SwiftUI

/// 병합했지만 운영에 배포하지 않은 레포 한 줄.
struct GapRow: View {
    let gap: Gap
    let overdue: Bool
    /// 성공했지만 배포 잡을 건너뛴 실행.
    let skipped: Run?
    let isOpen: Bool
    let selected: Bool
    var openLink: (URL) -> Void
    var toggle: () -> Void
    var review: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Button(action: toggle) {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .foregroundColor(Style.secondary).imageScale(.small).frame(width: 18, height: 32).contentShape(Rectangle())
                }
                .accessibilityLabel("\(gap.repo), 병합한 변경 \(isOpen ? "접기" : "펼치기")")
                Button(action: toggle) { summary }
                    .accessibilityLabel(spoken)
                    .accessibilityHint(isOpen ? "병합한 변경을 접습니다" : "병합한 변경을 펼칩니다")
                    .accessibilityActions { Button(reviewLabel, action: review) }
                Button(action: review) {
                    Image(systemName: gap.reviewed ? "arrow.uturn.backward" : "eye").font(Style.label).frame(width: 26, height: 26)
                }
                .opacity(hovering || selected || isOpen ? 1 : 0.48)
                .help("\(reviewLabel) (⌘K)\n새로 병합하면 다시 보입니다")
                .accessibilityLabel("\(gap.repo), \(reviewLabel)")
            }
            .buttonStyle(.plain)
            if isOpen { detail }
        }
        .padding(.leading, 8).padding(.trailing, 14).padding(.vertical, Style.gap)
        .background { if hovering { RoundedRectangle(cornerRadius: Style.radius).fill(Style.hover) } }
        .onHover { hovering = $0 }
        .contextMenu { Button(reviewLabel, action: review) }
    }

    private var summary: some View {
        HStack(spacing: 10) {
            Image(systemName: overdue ? "exclamationmark.circle" : gap.ignorable ? "checkmark.circle" : "arrow.up.circle")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(overdue ? Style.ink(.undeployed, scheme) : gap.ignorable ? Style.ink(.success, scheme) : Style.secondary)
                .frame(width: 20, height: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Style.tight) {
                HStack(spacing: 6) {
                    Text(gap.repo).fontWeight(.semibold).lineLimit(1).layoutPriority(1)
                    Text("\(gap.branch) → \(gap.environment)")
                        .font(Style.code).foregroundColor(Style.secondary).lineLimit(1).truncationMode(.middle)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Style.hover, in: RoundedRectangle(cornerRadius: 4))
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let latest = gap.landings.first { person(latest) }
                    Text(gap.brief).lineLimit(1).truncationMode(.tail)
                }
                .font(Style.detail).foregroundColor(Style.secondary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: Style.tight) {
                Text(stateText).font(overdue ? Style.label : Style.detail)
                    .foregroundColor(overdue ? Style.ink(.undeployed, scheme) : Style.secondary)
                Text("배포 \(Format.time(gap.deployedAt))").font(Style.caption).foregroundColor(Style.secondary).monospacedDigit()
            }
            .fixedSize()
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private func person(_ landing: Gap.Landing) -> some View {
        if let login = landing.login {
            HStack(spacing: 4) {
                Avatar(url: landing.avatar).alignmentGuide(.firstTextBaseline) { $0.height * 0.78 }
                Text(login).fontWeight(.medium).foregroundColor(.primary.opacity(0.75)).lineLimit(1).truncationMode(.tail)
            }
            .frame(maxWidth: 120, alignment: .leading).fixedSize()
        }
    }

    private static let limit = 8

    private var detail: some View {
        VStack(alignment: .leading, spacing: Style.gap) {
            ForEach(gap.landings.prefix(Self.limit)) { landing in
                Button { landing.url.map(openLink) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Style.gap) {
                        Text(landing.label).fontWeight(.medium).foregroundColor(.accentColor).monospacedDigit()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(landing.title).lineLimit(2).multilineTextAlignment(.leading)
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                person(landing)
                                Text(Format.time(landing.date)).monospacedDigit()
                            }
                            .font(Style.caption).foregroundColor(Style.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(landing.url == nil).help("\(landing.title)\nGitHub에서 열기")
            }
            if gap.landings.count > Self.limit {
                Text("그 밖에 \(gap.landings.count - Self.limit)건이 더 있습니다. 비교 화면에서 모두 볼 수 있습니다.").foregroundColor(Style.secondary)
            }
            Divider()
            if let skipped {
                Button { skipped.url.map(openLink) } label: {
                    (Text("\(Format.time(skipped.startedAt)) 실행").foregroundColor(.accentColor)
                        + Text("에서 빌드는 성공했고, 운영 배포는 건너뛰었습니다."))
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(skipped.url == nil).help("배포를 건너뛴 실행을 GitHub에서 열기")
            }
            VStack(alignment: .leading, spacing: 2) {
                if gap.diverged {
                    Text("운영에 나간 커밋이 \(gap.branch)에 없어 기다린 시간을 셀 수 없습니다.")
                }
                Text("\(gap.environment)의 마지막 성공 배포는 \(gap.base.prefix(7)), \(Format.time(gap.deployedAt))입니다.")
                Text("그 뒤로 커밋 \(gap.ahead)개" + (gap.files.map { ", 파일 \($0)개가 바뀌었습니다." } ?? "가 들어왔습니다."))
            }
            .font(Style.caption).foregroundColor(Style.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Style.gap) {
                if let url = gap.url { Button("GitHub에서 비교 보기") { openLink(url) } }
                Button(gap.reviewed ? "확인함 되돌리기" : "이 상태 확인함", action: review)
                    .help("새로 병합하면 다시 보입니다 (⌘K)")
            }
            .controlSize(.small)
        }
        .font(Style.detail)
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(Style.hover, in: RoundedRectangle(cornerRadius: Style.radius))
        .padding(.leading, 24).padding(.top, 8)
    }

    private var reviewLabel: String { gap.reviewed ? "확인함 되돌리기" : "확인함으로 표시" }

    private var stateText: String {
        if gap.reviewed { return "운영 대기, 확인함" }
        if gap.diverged { return "비교할 수 없음" }
        if gap.ignorable { return "배포와 상관없음" }
        guard let since = gap.since else { return "운영 대기" }
        let age = Date().timeIntervalSince(since)
        return overdue ? "\(max(1, Int(age / 86_400)))일째 대기" : "\(Format.ago(age)) 병합"
    }

    private var spoken: String {
        [gap.repo, "\(gap.branch)에서 \(gap.environment)로 안 나간 변경", stateText, gap.brief, "마지막 배포 \(Format.time(gap.deployedAt))"]
            .joined(separator: ", ")
    }
}

extension Gap {
    /// 하나뿐이면 제목을, 여럿이면 수를 쓴다.
    var brief: String {
        guard let latest = landings.first else { return "커밋 \(ahead)개" }
        if landings.count == 1, !truncated { return "\(latest.label) \(latest.title)" }
        let pulls = landings.filter { $0.number != nil }.count
        return (pulls > 0 ? "PR \(pulls)건\(truncated ? " 이상" : ""), " : "") + "커밋 \(ahead)개"
    }
}
