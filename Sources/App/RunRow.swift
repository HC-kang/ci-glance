import SwiftUI

struct RunRow: View, Equatable {
    let monitor: Monitor
    let item: Status.Item
    let isOpen: Bool
    let lost: Bool
    let time: String
    var openLink: (URL) -> Void
    let selected: Bool
    var hide: () -> Void
    var select: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    private var run: Run { item.run }
    // 목록이 행마다 필요한 값만 넘긴다. 펼친 잡의 변경은 JobList가 따로 관찰한다.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.monitor === rhs.monitor && lhs.item == rhs.item && lhs.selected == rhs.selected
            && lhs.isOpen == rhs.isOpen && lhs.lost == rhs.lost && lhs.time == rhs.time
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Button { select(); monitor.toggle(run) } label: {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .foregroundColor(Style.secondary).imageScale(.small).frame(width: 18, height: 32).contentShape(Rectangle())
                }
                .accessibilityLabel("\(run.repo), \(run.branch), \(run.shortTitle), " + (isOpen ? L("잡 접기", "hide jobs") : L("잡 펼치기", "show jobs")))
                Button { run.url.map(openLink) } label: { summary }
                    .help(["\(run.repo) / \(run.branch)", "\(run.workflow): \(run.merge?.title ?? run.title)", run.starterNote, L("GitHub에서 실행 열기", "Open run on GitHub")]
                        .compactMap { $0 }.joined(separator: "\n")).disabled(run.url == nil)
                    .accessibilityLabel(spoken)
                    .accessibilityHint(L("GitHub 실행 페이지를 엽니다", "Opens the run on GitHub"))
                    .accessibilityActions {
                        if item.canReview { Button(reviewLabel, action: review) }
                        Button(L("계속 안 보기", "Always hide"), action: hide)
                    }
                // 나타날 때 옆의 글이 밀리지 않게 자리를 늘 차지하고, 평소에는 흐리게 둔다.
                if item.canReview {
                    Button(action: review) {
                        Image(systemName: item.reviewed ? "arrow.uturn.backward" : "eye")
                            .font(Style.label).frame(width: 26, height: 26)
                    }
                    .opacity(hovering || selected || isOpen ? 1 : 0.48)
                    .help("\(reviewLabel) (⌘K)")
                    .accessibilityLabel("\(run.repo), \(run.branch), \(reviewLabel)")
                }
            }
            .buttonStyle(.plain)
            if isOpen {
                VStack(alignment: .leading, spacing: Style.gap) {
                    JobList(monitor: monitor, run: run)
                    Divider()
                    Button(action: hide) {
                        Label(L("계속 안 보기", "Always hide"), systemImage: "eye.slash")
                    }
                    .buttonStyle(.borderless).font(Style.detail)
                    .help(L("같은 레포, 워크플로, 브랜치, PR 여부의 실행과 알림을 숨깁니다 (⇧⌘K)", "Hides runs and notifications of this workflow on this repo and branch. PR runs are separate (⇧⌘K)"))
                }
                    .padding(10)
                    .background(Style.hover, in: RoundedRectangle(cornerRadius: Style.radius))
                    .padding(.leading, 24).padding(.top, 8)
            }
        }
        .padding(.leading, 8).padding(.trailing, 14).padding(.vertical, isBrief ? 0 : Style.gap)
        .background {
            if isBrief { RoundedRectangle(cornerRadius: Style.radius).fill(Style.ink(.running, scheme).opacity(0.08)) }
            if hovering { RoundedRectangle(cornerRadius: Style.radius).fill(Style.hover) }
        }
        .onHover { hovering = $0 }
        .contextMenu {
            if item.canReview { Button(reviewLabel, action: review) }
            Button(L("계속 안 보기", "Always hide"), action: hide)
        }
    }

    /// 도는 동안에는 어느 브랜치가 어디로 가는지만 한 줄로 보인다. 펼치면 다른 줄과 같다.
    private var isBrief: Bool { item.isActive && !isOpen }

    @ViewBuilder private var summary: some View {
        if isBrief { brief } else { full }
    }

    private var brief: some View {
        HStack(spacing: 10) {
            StatusGlyph(state: item.state)
            Text(run.repo).fontWeight(.semibold).lineLimit(1).truncationMode(.middle).frame(width: 128, alignment: .leading)
            route.frame(maxWidth: .infinity, alignment: .leading)
            starter.font(Style.detail).foregroundColor(Style.secondary).frame(width: 122, alignment: .leading)
            Group {
                if item.state == .running, !lost {
                    duration.fontWeight(.semibold).foregroundColor(Style.ink(.running, scheme))
                } else {
                    Text(stateText).foregroundColor(Style.secondary)
                }
            }
            .font(Style.detail).monospacedDigit().multilineTextAlignment(.trailing).lineLimit(1).fixedSize().frame(minWidth: 50, alignment: .trailing)
        }
        .contentShape(Rectangle())
    }

    private var full: some View {
        HStack(spacing: 10) {
            StatusGlyph(state: item.state, current: !item.reviewed && (item.isCurrent || item.isActive))
            VStack(alignment: .leading, spacing: Style.tight) {
                HStack(alignment: .firstTextBaseline, spacing: Style.gap) {
                    Text(run.headline).font(.body.weight(.semibold)).foregroundColor(.primary)
                        .lineLimit(isOpen ? nil : 1).truncationMode(.tail).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Text(stateText).font(item.needsAttention ? Style.label : Style.detail)
                        .foregroundColor(item.needsAttention && !item.isActive ? Style.ink(item.state, scheme) : Style.secondary).fixedSize()
                }
                HStack(spacing: 6) {
                    Text(run.repo).fontWeight(.medium).foregroundColor(.primary.opacity(0.75)).lineLimit(1).layoutPriority(1)
                    route
                    Spacer(minLength: 0)
                    Text(time).font(Style.caption).monospacedDigit().fixedSize()
                }
                HStack(spacing: 6) {
                    starter.layoutPriority(1)
                    Text(origin).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    duration.font(Style.caption).monospacedDigit().fixedSize()
                }
            }
            .font(Style.detail).foregroundColor(Style.secondary)
        }
        .contentShape(Rectangle())
    }

    private var origin: String {
        [run.cause, run.workflow == run.headline ? nil : run.workflow].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder private var starter: some View {
        if let name = run.starter {
            HStack(spacing: 4) {
                Avatar(url: run.avatar)
                Text(name).fontWeight(.medium).foregroundColor(.primary.opacity(0.75)).lineLimit(1).truncationMode(.tail)
            }
        }
    }

    /// 배포하는 실행은 병합한 브랜치와 환경을, 나머지는 실행이 돈 브랜치를 보인다.
    private var route: some View {
        HStack(spacing: 6) {
            branch.lineLimit(1).truncationMode(.middle)
            if !item.environments.isEmpty {
                Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold)).foregroundColor(Style.secondary)
                ForEach(item.environments, id: \.self) { EnvironmentBadge(environment: $0) }
            }
        }
    }

    private var branch: some View {
        Text(item.environments.isEmpty ? run.branch : run.source ?? run.branch)
            .font(Style.code).foregroundColor(Style.secondary)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Style.hover, in: RoundedRectangle(cornerRadius: 4))
    }

    private var reviewLabel: String { Wording.review(item.reviewed) }

    private func review() { monitor.toggleReview(item) }

    private var stateText: String {
        if item.reviewed { return L("\(item.state.label), 확인함", "\(item.state.label), reviewed") }
        return item.deployUnknown ? L("\(item.state.label), 배포 확인 전", "\(item.state.label), deploy unchecked") : item.state.label
    }

    @ViewBuilder private var duration: some View {
        if let seconds = run.duration {
            Text(Format.duration(seconds))
        } else if !lost {
            Text(run.startedAt, style: .timer)
        }
    }

    private var spoken: String {
        [stateText, run.headline, run.repo, run.branch, item.environments.isEmpty ? nil : L("배포 환경 ", "deploys to ") + item.environments.map(\.name).joined(separator: ", "), run.workflow, run.starterNote, time, run.duration.map(Format.duration)]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

private struct JobList: View {
    @ObservedObject var monitor: Monitor
    var run: Run

    var body: some View {
        VStack(alignment: .leading, spacing: Style.gap) {
            switch monitor.details[Monitor.RunKey(run)] {
            case let .loaded(jobs):
                if jobs.isEmpty { Text(L("잡이 없습니다", "No jobs")).foregroundColor(Style.secondary) }
                ForEach(jobs) { job($0) }
            case .failed:
                Text(L("잡을 불러오지 못했습니다. 접었다가 다시 펼쳐 주세요.", "Can't load the jobs. Collapse and expand the run to try again.")).foregroundColor(Style.secondary)
            case .loading, nil:
                ProgressView().controlSize(.small)
            }
        }
        .font(Style.detail)
        .padding(.trailing, 4)
    }

    @ViewBuilder private func job(_ job: Job) -> some View {
        HStack(spacing: 6) {
            StatusGlyph(state: job.state)
            Text(job.name).fontWeight(.medium).lineLimit(2).truncationMode(.middle).help(job.name)
            Spacer(minLength: 6)
            Text([job.label, job.duration.map(Format.duration)].compactMap { $0 }.joined(separator: " "))
                .font(Style.caption).foregroundColor(Style.secondary).monospacedDigit().fixedSize()
        }
        .accessibilityElement(children: .combine)
        if job.state == .failed {
            HStack {
                Text(job.failedSteps.isEmpty ? L("실패한 단계가 없습니다", "No failed step") : L("실패한 단계: ", "Failed step: ") + job.failedSteps.map(\.name).joined(separator: ", "))
                    .font(Style.caption).lineLimit(2)
                Spacer()
                Button(monitor.logs[job.id] == nil ? L("로그 끝부분", "End of log") : L("로그 접기", "Hide log")) { monitor.toggleLog(run, job: job) }
                    .controlSize(.small)
                    .accessibilityLabel(monitor.logs[job.id] == nil ? L("\(job.name) 로그 끝부분 보기", "Show the end of the \(job.name) log") : L("\(job.name) 로그 접기", "Hide the \(job.name) log"))
            }
            .padding(.leading, 22)
            switch monitor.logs[job.id] {
            case .loading: ProgressView().controlSize(.small).padding(.leading, 22)
            case let .failed(text): Text(text).font(Style.caption).foregroundColor(Style.secondary).padding(.leading, 22)
            case let .text(text): LogBox(text: text)
            case nil: EmptyView()
            }
        }
    }
}

private struct LogBox: View {
    var text: String

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(text).font(Style.code).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(Style.gap).id("log")
            }
            .onAppear { proxy.scrollTo("log", anchor: .bottom) }
        }
        .frame(height: 170)
        .background(Style.surface, in: RoundedRectangle(cornerRadius: Style.radius))

    }
}

/// 실행한 사람의 프로필 사진. 받기 전이나 받지 못하면 사람 모양을 보인다.
struct Avatar: View {
    let url: URL?
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                Image(systemName: "person.crop.circle.fill").resizable().foregroundColor(Style.secondary.opacity(0.6))
            }
        }
        .frame(width: 14, height: 14).clipShape(Circle())
        .accessibilityHidden(true)
        .task(id: url) { image = await AvatarCache.shared.image(url) }
    }
}

/// 같은 사람의 사진은 한 번만 받는다. 사람 수만큼만 쌓이고, 앱을 끄면 사라진다.
@MainActor
final class AvatarCache {
    static let shared = AvatarCache()
    // ponytail: 사람 수에 상한이 없다. 수천 명이 실행하는 조직이면 오래된 것부터 지운다.
    private var images: [URL: NSImage] = [:]
    private var loading: [URL: Task<Data?, Never>] = [:]

    func image(_ url: URL?) async -> NSImage? {
        guard let url else { return nil }
        if let image = images[url] { return image }
        let task = loading[url] ?? Task { await AvatarFeed.fetch(url) }
        loading[url] = task
        let data = await task.value
        loading[url] = nil
        if let image = images[url] { return image }
        guard let image = data.flatMap(NSImage.init(data:)) else { return nil }
        images[url] = image
        return image
    }
}
