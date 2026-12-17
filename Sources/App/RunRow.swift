import SwiftUI

struct RunRow: View {
    @ObservedObject var monitor: Monitor
    var item: Status.Item
    var openLink: (URL) -> Void
    var selected: Bool
    var hide: () -> Void
    var select: () -> Void
    @State private var hovering = false

    private var run: Run { item.run }
    private var isOpen: Bool { monitor.expanded.contains(run.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Button { select(); monitor.toggle(run) } label: {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .foregroundColor(.secondary).imageScale(.small).frame(width: 18, height: 32).contentShape(Rectangle())
                }
                .accessibilityLabel("\(run.repo), \(run.branch), \(run.shortTitle), 잡 \(isOpen ? "접기" : "펼치기")")
                Button { run.url.map(openLink) } label: { summary }
                    .help("\(run.repo) / \(run.branch)\n\(run.workflow): \(run.title)\nGitHub에서 실행 열기").disabled(run.url == nil)
                    .accessibilityLabel(spoken)
                    .accessibilityHint("GitHub 실행 페이지를 엽니다")
                    .accessibilityActions {
                        if item.canReview { Button(reviewLabel, action: review) }
                        Button("이 줄기 안 보기", action: hide)
                    }
                // 나타날 때 옆의 글이 밀리지 않게 자리를 늘 차지하고, 평소에는 흐리게 둔다.
                if item.canReview {
                    Button(action: review) {
                        Image(systemName: item.reviewed ? "arrow.uturn.backward" : "eye")
                            .font(.callout.weight(.semibold)).frame(width: 26, height: 26)
                            .background(Color.primary.opacity(0.08), in: Circle())
                    }
                    .opacity(hovering || selected || isOpen ? 1 : 0.4)
                    .help("\(reviewLabel) (⌘K)")
                    .accessibilityLabel("\(run.repo), \(run.branch), \(reviewLabel)")
                }
            }
            .buttonStyle(.plain)
            if isOpen {
                VStack(alignment: .leading, spacing: 8) {
                    JobList(monitor: monitor, run: run)
                    Divider()
                    Button(action: hide) {
                        Label("이 줄기 안 보기", systemImage: "eye.slash")
                    }
                    .buttonStyle(.borderless).font(.callout)
                    .help("같은 레포, 워크플로, 브랜치, PR 여부의 실행과 알림을 숨깁니다 (⇧⌘K)")
                }
                    .padding(10)
                    .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
                    .padding(.leading, 24).padding(.top, 8)
            }
        }
        .padding(.leading, 8).padding(.trailing, 14).padding(.vertical, 8)
        .background {
            if hovering {
                RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.065))
            } else if item.needsAttention && !item.isActive {
                RoundedRectangle(cornerRadius: 10).fill(item.state.tint.opacity(0.07))
            }
        }
        .onHover { hovering = $0 }
        .contextMenu {
            if item.canReview { Button(reviewLabel, action: review) }
            Button("이 줄기 안 보기", action: hide)
        }
    }

    private var summary: some View {
        HStack(spacing: 10) {
            StatusGlyph(state: item.state, current: !item.reviewed && (item.isCurrent || item.isActive))
            VStack(alignment: .leading, spacing: 3) {
                if isOpen {
                    Text(run.repo).fontWeight(.semibold)
                    Text(run.branch).font(.system(size: 11, design: .monospaced)).foregroundColor(.secondary)
                } else {
                    HStack(spacing: 6) {
                        Text(run.repo).fontWeight(.semibold).lineLimit(1).layoutPriority(1)
                        Text(run.branch).font(.system(size: 11, design: .monospaced)).foregroundColor(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Text("\(run.workflow): \(run.shortTitle)").font(.callout).foregroundColor(.secondary)
                    .lineLimit(isOpen ? nil : 1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text(stateText).font(.callout.weight(item.needsAttention ? .semibold : .regular)).foregroundColor(item.needsAttention ? .primary : .secondary)
                HStack(spacing: 6) {
                    Text(staleTime ?? Format.time(run.startedAt))
                    duration
                }
                .font(.caption).foregroundColor(.secondary).monospacedDigit()
            }
            .fixedSize()
        }
        .contentShape(Rectangle())
    }

    private var reviewLabel: String { item.reviewed ? "확인함 되돌리기" : "확인함으로 표시" }

    private func review() { monitor.toggleReview(item) }

    private var stateText: String {
        if item.reviewed { return "\(item.state.label), 확인함" }
        return item.deployUnknown ? "\(item.state.label), 배포 확인 전" : item.state.label
    }

    /// 이 레포만 새로 확인하지 못했으면 언제의 정보인지 보인다.
    private var staleTime: String? {
        guard let state = monitor.watched[run.repo], state.failures > 0 || monitor.isUnsure(state), let time = state.checkedAt else { return nil }
        return "\(Format.time(time)) 기준"
    }

    @ViewBuilder private var duration: some View {
        if let seconds = run.duration {
            Text(Format.duration(seconds))
        } else if !monitor.isLost {
            Text(run.startedAt, style: .timer)
        }
    }

    private var spoken: String {
        [stateText, run.repo, run.branch, run.workflow, run.title, staleTime ?? Format.time(run.startedAt), run.duration.map(Format.duration)]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

private struct JobList: View {
    @ObservedObject var monitor: Monitor
    var run: Run

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch monitor.details[Monitor.RunKey(run)] {
            case let .loaded(jobs):
                if jobs.isEmpty { Text("잡이 없습니다").foregroundColor(.secondary) }
                ForEach(jobs) { job($0) }
            case .failed:
                Text("잡을 불러오지 못했습니다. 접었다가 다시 펼쳐 주세요.").foregroundColor(.secondary)
            case .loading, nil:
                ProgressView().controlSize(.small)
            }
        }
        .font(.callout)
        .padding(.trailing, 4)
    }

    @ViewBuilder private func job(_ job: Job) -> some View {
        HStack(spacing: 6) {
            Image(systemName: job.state.symbol).accessibilityHidden(true).foregroundColor(job.state.tint).frame(width: 16)
            Text(job.name).fontWeight(.medium).lineLimit(2).truncationMode(.middle).help(job.name)
            Spacer(minLength: 6)
            Text([job.label, job.duration.map(Format.duration)].compactMap { $0 }.joined(separator: " "))
                .font(.caption).foregroundColor(.secondary).monospacedDigit().fixedSize()
        }
        .accessibilityElement(children: .combine)
        if job.state == .failed {
            HStack {
                Text(job.failedSteps.isEmpty ? "실패한 단계가 없습니다" : "실패한 단계: \(job.failedSteps.map(\.name).joined(separator: ", "))")
                    .font(.caption).lineLimit(2)
                Spacer()
                Button(monitor.logs[job.id] == nil ? "로그 끝부분" : "로그 접기") { monitor.toggleLog(run, job: job) }
                    .controlSize(.small)
                    .accessibilityLabel("\(job.name) 로그 \(monitor.logs[job.id] == nil ? "끝부분 보기" : "접기")")
            }
            .padding(.leading, 22)
            switch monitor.logs[job.id] {
            case .loading: ProgressView().controlSize(.small).padding(.leading, 22)
            case let .failed(text): Text(text).font(.caption).foregroundColor(.secondary).padding(.leading, 22)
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
                Text(text).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8).id("log")
            }
            .onAppear { proxy.scrollTo("log", anchor: .bottom) }
        }
        .frame(height: 170)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12)))
    }
}
