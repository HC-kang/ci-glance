import Foundation

enum RunState: Equatable {
    case failed, running, queued, waiting, undeployed, deployPending, success, cancelled, skipped

    static func isFailure(_ conclusion: String?) -> Bool {
        ["failure", "timed_out", "startup_failure"].contains(conclusion)
    }

    /// GitHub이 준 실행이나 잡의 `status`와 `conclusion`을 읽는다. 배포를 건너뛴 것은 `Status.state`가 따로 본다.
    init(status: String, conclusion: String?) {
        switch (status, conclusion) {
        case ("completed", _) where Self.isFailure(conclusion): self = .failed
        case ("completed", "success"): self = .success
        case ("completed", "cancelled"): self = .cancelled
        case ("completed", "action_required"): self = .waiting
        case ("completed", _): self = .skipped
        case ("in_progress", _): self = .running
        case ("waiting", _): self = .waiting
        default: self = .queued
        }
    }

    var label: String {
        switch self {
        case .failed: return L("실패", "Failed")
        case .running: return L("도는 중", "Running")
        case .queued: return L("차례 대기", "Queued")
        case .waiting: return L("승인 대기", "Needs approval")
        case .undeployed: return L("배포 안 됨", "Not deployed")
        case .deployPending: return L("배포 대기", "Ready to deploy")
        case .success: return L("성공", "Success")
        case .cancelled: return L("취소됨", "Cancelled")
        case .skipped: return L("결과 없음", "No result")
        }
    }

    /// 목록에서 위로 올릴 순서. 실패와 도는 중이 먼저 온다.
    var rank: Int {
        switch self {
        case .failed: return 0
        case .running, .queued: return 1
        case .undeployed, .waiting: return 2
        default: return 3
        }
    }
}

struct DeployRule: Equatable {
    var keywords: [String]
    var manualBranches: [String]

    /// 배포 잡이 있는데 모두 건너뛰었는가. 하나라도 돌았으면 배포한 것으로 본다.
    /// 서버마다 잡을 나눈 워크플로는 성공한 배포에서도 일부 잡을 건너뛴다.
    func skippedDeploy(_ jobs: [Job]) -> Bool {
        let deploys = deployJobs(jobs)
        return !deploys.isEmpty && deploys.allSatisfy { $0.conclusion == "skipped" }
    }

    func deployJobs(_ jobs: [Job]) -> [Job] {
        jobs.filter { job in keywords.contains { job.name.localizedCaseInsensitiveContains($0) } }
    }
}

enum Status {
    /// `jobs`가 nil이면 배포 잡을 아직 확인하지 못한 것이다.
    static func state(of run: Run, jobs: [Job]?, rule: DeployRule) -> RunState {
        let state = RunState(status: run.status, conclusion: run.conclusion)
        // PR 실행은 배포 잡을 건너뛰는 것이 정상이다.
        guard state == .success, !run.isPullRequest, let jobs, rule.skippedDeploy(jobs) else { return state }
        return rule.manualBranches.contains(run.branch) ? .deployPending : .undeployed
    }

    /// 같은 줄기의 실행끼리는 가장 새것이 지금 상태다.
    /// PR 실행도 `branch`가 PR을 낸 브랜치라서, 나누지 않으면 PR의 성공이 push의 실패를 덮는다.
    struct Line: Hashable, Codable {
        var repo: String
        var workflowID: Int
        var branch: String
        var isPullRequest: Bool

        init(_ run: Run) { (repo, workflowID, branch, isPullRequest) = (run.repo, run.workflowID, run.branch, run.isPullRequest) }
    }

    struct Item: Identifiable, Equatable {
        var run: Run
        var state: RunState
        /// 이 줄기의 지금 상태를 나타내는 실행인가. 아이콘의 수는 이것과 도는 실행만 센다.
        var isCurrent: Bool
        /// 성공했지만 배포 잡을 아직 확인하지 못했는가.
        var deployUnknown: Bool
        var id: Int { run.id }
        var isActive: Bool { state.rank == 1 }
        var canReview: Bool { isCurrent && (state == .failed || state == .undeployed) }
        var reviewed = false
        /// GitHub Actions가 알려 준 결과 그대로. 배포 잡을 건너뛰었는지는 보지 않는다.
        var result: RunState { RunState(status: run.status, conclusion: run.conclusion) }
        /// 이 실행의 브랜치와 짝지은 환경. 묶는 이름표일 뿐이고, 짝이 없으면 비어 있다.
        var environments: [DeployEnvironment] = []
        var needsAttention: Bool { !reviewed && (isActive || isCurrent && state.rank < 3) }
    }

    static func isNewer(_ a: Run, than b: Run) -> Bool { (a.number, a.attempt) > (b.number, b.attempt) }

    /// 실행을 상태와 함께 화면 순서로 늘어놓는다.
    static func items(_ runs: [Run], jobs: [Int: [Job]], rule: DeployRule, reviews: [String: Date] = [:]) -> [Item] {
        var current: [Line: Run] = [:]
        for run in runs {
            // 취소와 건너뜀은 앞 결과를 덮지 않는다. 실패 뒤에 취소하면 여전히 실패다.
            if [.cancelled, .skipped].contains(state(of: run, jobs: nil, rule: rule)) { continue }
            let line = Line(run)
            if let old = current[line], !isNewer(run, than: old) { continue }
            current[line] = run
        }
        return runs.map { run in
            var item = Item(run: run, state: state(of: run, jobs: jobs[run.id], rule: rule),
                            isCurrent: current[Line(run)]?.id == run.id,
                            deployUnknown: !rule.keywords.isEmpty && run.conclusion == "success"
                                && !run.isPullRequest && jobs[run.id] == nil)
            item.reviewed = item.canReview && reviews[run.reviewKey] != nil
            return item
        }
        .sorted { a, b in
            let (x, y) = (a.needsAttention ? a.state.rank : 3, b.needsAttention ? b.state.rank : 3)
            if x != y { return x < y }
            if a.run.startedAt != b.run.startedAt { return a.run.startedAt > b.run.startedAt }
            return a.id > b.id
        }
    }

    struct Summary: Equatable {
        var failed = 0, running = 0, undeployed = 0, waiting = 0, deployPending = 0, deployUnknown = 0, total = 0, reviewed = 0
        /// 병합하고 정한 날이 지났는데 운영에 배포하지 않은 레포.
        var overdue = 0

        init(_ items: [Item]) {
            running = items.filter(\.isActive).count
            for item in items where item.isCurrent {
                total += 1
                if item.reviewed { reviewed += 1; continue }
                if item.deployUnknown { deployUnknown += 1 }
                switch item.state {
                case .failed: failed += 1
                case .undeployed: undeployed += 1
                case .waiting: waiting += 1
                case .deployPending: deployPending += 1
                default: break
                }
            }
        }
    }
}

/// 목록과 알림에 함께 쓰는 범위.
struct RunFilter: Equatable {
    var branches: Set<String> = []
    var mineOnly = false
    var login = ""
    var hidden: Set<Status.Line> = []
    var since: Date = .distantPast

    func accepts(_ run: Run) -> Bool {
        accepts(branch: run.branch, isMine: run.isMine(login))
            && (!run.isCompleted || run.updatedAt >= since)
            && (hidden.isEmpty || !hidden.contains(Status.Line(run)))
    }

    func accepts(_ gap: Gap) -> Bool { accepts(branch: gap.branch, isMine: gap.people.contains(login.lowercased())) }

    private func accepts(branch: String, isMine: Bool) -> Bool {
        (branches.isEmpty || branches.contains(branch)) && (!mineOnly || isMine)
    }
}

/// 여러 화면이 같이 쓰는 말.
enum Term {
    static var reviewed: String { L("확인함", "Reviewed") }
    static var hidden: String { L("안 보기", "Hidden") }
    static var overdue: String { L("운영 대기", "Overdue") }
    static var newMerges: String { L("새 병합", "New merges") }

    /// 「실패 2, 도는 중 1」. 0인 것은 뺀다.
    static func counts(_ items: [(label: String, count: Int)]) -> String {
        items.filter { $0.count > 0 }.map { "\($0.label) \($0.count)" }.joined(separator: ", ")
    }
}

/// 메뉴 막대에 보일 것. 색이 아니라 모양과 수로 나눈다.
enum Glance: Equatable {
    case setup, lost, loading, quiet, good
    indirect case reviewed(Int, alongside: Glance?)
    indirect case hidden(Int, alongside: Glance)
    case busy(failed: Int, running: Int, undeployed: Int, waiting: Int, unsure: Int = 0, overdue: Int = 0)
    /// 나쁜 결과는 없지만, 확인하지 못한 것이 있어 모두 성공이라고 할 수 없다.
    /// `partial`은 SSO 승인을 받지 않아 레포 목록의 일부만 받은 것이다. 빠진 수는 모른다.
    case unsure(repos: Int, deploys: Int, partial: Bool = false)

    init(summary: Status.Summary, configured: Bool = true, lost: Bool = false, loading: Bool = false, unsureRepos: Int = 0,
         partial: Bool = false) {
        if !configured {
            self = .setup
        } else if lost {
            self = .lost
        } else if summary.failed + summary.running + summary.undeployed + summary.waiting + summary.overdue > 0 {
            self = .busy(failed: summary.failed, running: summary.running,
                         undeployed: summary.undeployed, waiting: summary.waiting, unsure: unsureRepos,
                         overdue: summary.overdue)
        } else if loading {
            self = .loading
        } else if unsureRepos + summary.deployUnknown > 0 || partial {
            self = .unsure(repos: unsureRepos, deploys: summary.deployUnknown, partial: partial)
        } else {
            self = summary.total == 0 ? .quiet : .good
        }
        if summary.reviewed > 0 {
            self = .reviewed(summary.reviewed, alongside: self == .good ? nil : self)
        }
    }

    // 숨긴 줄기는 레포가 더 이상 보이지 않아도 직접 복원하기 전까지 남는다.
    func withHidden(_ count: Int) -> Glance {
        count > 0 ? .hidden(count, alongside: self) : self
    }

    enum Mark: Hashable {
        case setup, lost, loading, quiet, good, unsure, failed, undeployed, waiting, overdue, running, reviewed, hidden
    }

    /// 메뉴 막대에는 가장 먼저 볼 상태의 수만 쓴다. 나머지는 툴팁과 목록에 보인다.
    var badge: (mark: Mark, count: Int?) {
        switch self {
        case let .hidden(count, other):
            return other == .good || other == .quiet ? (.hidden, count) : other.badge
        case let .reviewed(count, other): return other?.badge ?? (.reviewed, count)
        case .setup: return (.setup, nil)
        case .lost: return (.lost, nil)
        case .loading: return (.loading, nil)
        case .quiet: return (.quiet, nil)
        case .good: return (.good, nil)
        case .unsure: return (.unsure, nil)
        case let .busy(failed, running, undeployed, waiting, unsure, overdue):
            if failed > 0 { return (.failed, failed) }
            if undeployed > 0 { return (.undeployed, undeployed) }
            if waiting > 0 { return (.waiting, waiting) }
            // 확인하지 못한 레포가 있으면 도는 중도 낡은 정보일 수 있다.
            if unsure > 0 { return (.unsure, unsure) }
            if overdue > 0 { return (.overdue, overdue) }
            return (.running, running)
        }
    }

    var text: String {
        switch self {
        case let .hidden(count, other):
            let label = other == .good ? L("표시한 실행은 성공했습니다", "Visible runs passed")
                : other == .quiet ? L("표시할 실행이 없습니다", "No runs to show") : other.text
            return "\(label), \(Term.hidden) \(count)"
        case let .reviewed(count, other):
            return (other?.text ?? L("새로 볼 것이 없습니다", "Nothing new")) + ", \(Term.reviewed) \(count)"
        case .setup: return L("연결할 계정과 조직을 고르지 않았습니다", "No account or organization chosen")
        case .lost: return L("새 정보를 받지 못하고 있습니다", "Not getting updates")
        case .loading: return L("처음 불러오는 중입니다", "Loading for the first time")
        case .quiet: return L("최근 실행이 없습니다", "No recent runs")
        case .good: return L("모두 성공했습니다", "All runs passed")
        case let .unsure(repos, deploys, partial):
            return ((partial ? [L("일부 레포만 확인했습니다", "Only some repos checked")] : []) +
                    [(L("새로 확인하지 못한 레포", "Repos not checked"), repos), (L("배포를 확인하지 못한 실행", "Runs with unchecked deploys"), deploys)]
                .filter { $0.1 > 0 }.map { L("\($0.0) \($0.1)개", "\($0.0) \($0.1)") }).joined(separator: ", ")
        case let .busy(failed, running, undeployed, waiting, unsure, overdue):
            return Term.counts([(RunState.failed.label, failed), (RunState.running.label, running), (RunState.undeployed.label, undeployed),
                                (RunState.waiting.label, waiting), (Term.overdue, overdue), (L("확인 못 한 레포", "Unchecked repos"), unsure)])
        }
    }
}
