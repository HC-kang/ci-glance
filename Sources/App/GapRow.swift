import SwiftUI

/// 병합했지만 운영에 배포하지 않은 레포 한 줄.
struct GapRow: View {
    let gap: Gap
    let overdue: Bool
    /// 운영에 안 나간 까닭이 되는 실행.
    let reason: Status.Item?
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
                .accessibilityLabel(isOpen ? L("\(gap.repo), 병합한 변경 접기", "\(gap.repo), hide merged changes")
                                    : L("\(gap.repo), 병합한 변경 펼치기", "\(gap.repo), show merged changes"))
                Button(action: toggle) { summary }
                    .accessibilityLabel(spoken)
                    .accessibilityHint(isOpen ? L("병합한 변경을 접습니다", "Hides the merged changes") : L("병합한 변경을 펼칩니다", "Shows the merged changes"))
                    .accessibilityActions { Button(reviewLabel, action: review) }
                Button(action: review) {
                    Image(systemName: gap.reviewed ? "arrow.uturn.backward" : "eye").font(Style.label).frame(width: 26, height: 26)
                }
                .opacity(hovering || selected || isOpen ? 1 : 0.48)
                .help(reviewLabel + " (⌘K)\n" + L("새로 병합하면 다시 보입니다", "Comes back after the next merge"))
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
                Text(L("배포 \(Format.time(gap.deployedAt))", "Deployed \(Format.time(gap.deployedAt))")).font(Style.caption).foregroundColor(Style.secondary).monospacedDigit()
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
                .buttonStyle(.plain).disabled(landing.url == nil).help(landing.title + "\n" + L("GitHub에서 열기", "Open on GitHub"))
            }
            if gap.landings.count > Self.limit {
                let more = gap.landings.count - Self.limit
                Text(L("그 밖에 \(more)건이 더 있습니다. 비교 화면에서 모두 볼 수 있습니다.", "\(more) more. The comparison on GitHub shows them all.")).foregroundColor(Style.secondary)
            }
            if !gap.landings.isEmpty { Divider() }
            if let why {
                Button { why.url.map(openLink) } label: {
                    (Text(why.link).foregroundColor(.accentColor) + Text(why.rest))
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(why.url == nil).help(L("이 실행을 GitHub에서 열기", "Open this run on GitHub"))
            }
            VStack(alignment: .leading, spacing: 2) {
                if gap.diverged {
                    Text(L("운영에 나간 커밋이 \(gap.branch)에 없어 기다린 시간을 셀 수 없습니다.",
                           "The deployed commit is not on \(gap.branch), so the waiting time is unknown."))
                }
                Text(L("\(gap.environment)의 마지막 성공 배포는 \(gap.base.prefix(7)), \(Format.time(gap.deployedAt))입니다.",
                       "Last successful deployment to \(gap.environment): \(gap.base.prefix(7)), \(Format.time(gap.deployedAt))."))
                if gap.ahead > 0 {
                    Text(L("그 뒤로 커밋 \(gap.ahead)개" + (gap.files.map { ", 파일 \($0)개가 바뀌었습니다." } ?? "가 들어왔습니다."),
                           "Since then: " + plural(gap.ahead, "commit") + (gap.files.map { ", " + plural($0, "file") + " changed." } ?? ".")))
                }
            }
            .font(Style.caption).foregroundColor(Style.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Style.gap) {
                if gap.ahead > 0, let url = gap.url { Button(L("GitHub에서 비교 보기", "Compare on GitHub")) { openLink(url) } }
                Button(gap.reviewed ? reviewLabel : L("이 상태 확인함", "Mark as reviewed"), action: review)
                    .help(L("새로 병합하면 다시 보입니다 (⌘K)", "Comes back after the next merge (⌘K)"))
            }
            .controlSize(.small)
        }
        .font(Style.detail)
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(Style.hover, in: RoundedRectangle(cornerRadius: Style.radius))
        .padding(.leading, 24).padding(.top, 8)
    }

    private var reviewLabel: String { Wording.review(gap.reviewed) }

    /// 까닭 한 문장. 앞부분이 실행으로 가는 링크다. 일부만 나간 것이 있으면 그것을 먼저 알린다.
    private var why: (link: String, rest: String, url: URL?)? {
        if let partial = gap.partial {
            let jobs = partial.jobs.map { "\($0.name) (\($0.label))" }.joined(separator: ", ")
            return (L("\(Format.time(gap.deployedAt)) 배포", "The \(Format.time(gap.deployedAt)) deployment"),
                    L("에서 일부만 운영에 나갔습니다. 안 나간 잡: \(jobs)", " reached only part of production. Missing: \(jobs)"), partial.url)
        }
        guard let reason else { return nil }
        let rest: String
        switch reason.state {
        case .waiting: rest = L("이 승인을 기다립니다.", " is waiting for approval.")
        case .running, .queued: rest = L("이 아직 끝나지 않았습니다.", " has not finished yet.")
        case .failed: rest = L("이 실패했습니다.", " failed.")
        default: rest = L("에서 빌드는 성공했고, 운영 배포는 건너뛰었습니다.", " built successfully but skipped the deployment.")
        }
        let time = Format.time(reason.run.startedAt)
        return (L("\(time) 실행", "The \(time) run"), rest, reason.run.url)
    }

    private var stateText: String {
        if gap.reviewed { return L("운영 대기, 확인함", "Reviewed") }
        if gap.diverged { return L("비교할 수 없음", "Can't compare") }
        if gap.ignorable { return L("배포와 상관없음", "No deploy needed") }
        guard let since = gap.since else { return L("운영 대기", "Not deployed") }
        let age = Date().timeIntervalSince(since)
        let days = max(1, Int(age / 86_400))
        if overdue { return L("\(days)일째 대기", "Waiting " + plural(days, "day")) }
        return gap.partial == nil ? L("\(Format.ago(age)) 병합", "Merged \(Format.ago(age))") : L("일부만 배포됨", "Partly deployed")
    }

    private var spoken: String {
        [gap.repo, L("\(gap.branch)에서 \(gap.environment)로 안 나간 변경", "changes on \(gap.branch) not in \(gap.environment)"), stateText, gap.brief,
         L("마지막 배포 \(Format.time(gap.deployedAt))", "last deployed \(Format.time(gap.deployedAt))")]
            .joined(separator: ", ")
    }
}

extension Gap {
    /// 하나뿐이면 제목을, 여럿이면 수를 쓴다.
    var brief: String {
        let commits = L("커밋 \(ahead)개", plural(ahead, "commit"))
        guard let latest = landings.first else {
            return partial.map { L("안 나간 잡: ", "Missing: ") + $0.jobs.map(\.name).joined(separator: ", ") } ?? commits
        }
        if landings.count == 1, !truncated { return "\(latest.label) \(latest.title)" }
        let pulls = landings.filter { $0.number != nil }.count
        guard pulls > 0 else { return commits }
        return L("PR \(pulls)건\(truncated ? " 이상" : "")", "\(pulls)\(truncated ? "+" : "") PR\(pulls == 1 ? "" : "s")") + ", " + commits
    }
}
