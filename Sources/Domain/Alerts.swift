import Foundation

/// macOS 알림 하나. 누르면 `url`을 연다.
struct Banner: Equatable {
    /// 같은 번호의 알림은 앞의 것을 바꾼다.
    var id: String
    var title: String
    var body: String
    var url: URL?
    var hasSound = false
}

enum RunAlert: Equatable {
    /// `jobs`는 실패한 잡이다. 읽지 못했으면 비어 있다.
    case failed(Run, jobs: [Job] = []), recovered(Run)

    var run: Run {
        switch self { case let .failed(run, _), let .recovered(run): return run }
    }
    var title: String {
        switch self {
        case let .failed(run, _): return L("실패: \(run.repo)", "Failed: \(run.repo)")
        case let .recovered(run): return L("워크플로 다시 성공: \(run.repo)", "Workflow recovered: \(run.repo)")
        }
    }
    /// 다시 성공한 실행도 배포 잡은 건너뛰었을 수 있다. 알림은 늦추지 않고, 배포 결과를 모른다고 쓴다.
    func body(rule: DeployRule) -> String {
        // 실행 이름을 따로 정한 워크플로는 이름과 제목이 같게 온다. 같은 글을 두 줄 쓰지 않는다.
        var lines = ["\(run.branch), \(run.workflow)"] + (run.title == run.workflow ? [] : [run.title])
        // 배너는 앞의 몇 줄만 보인다. 배포가 실패했는지 검사가 실패했는지를 제목보다 먼저 쓴다.
        if case let .failed(_, jobs) = self, let spot = Self.spot(jobs) { lines.insert(spot, at: 1) }
        let text = lines.joined(separator: "\n")
        guard case .recovered = self, !rule.keywords.isEmpty, !run.isPullRequest else { return text }
        return text + "\n" + L("배포 결과는 아직 확인하지 않았습니다.", "The deployment has not been checked yet.")
    }
}

extension RunAlert {
    func banner(rule: DeployRule) -> Banner {
        Banner(id: "\(run.id)-\(run.attempt)", title: title, body: body(rule: rule), url: run.url, hasSound: isFailure)
    }

    var isFailure: Bool { if case .failed = self { return true } else { return false } }

    /// 처음 실패한 잡과 단계. 단계 이름에는 명령 전체가 올 수 있어 줄인다.
    private static func spot(_ jobs: [Job]) -> String? {
        guard let job = jobs.first else { return nil }
        func short(_ text: String) -> String { text.count > 50 ? text.prefix(49) + "…" : text }
        var text = L("실패한 잡: ", "Failed job: ") + short(job.name)
        if let step = job.failedSteps.first { text += L(" (단계: \(short(step.name)))", " (step: \(short(step.name)))") }
        return jobs.count > 1 ? text + L(" 외 \(jobs.count - 1)개", " and \(jobs.count - 1) more") : text
    }
}

extension Gap {
    /// 정한 날이 지나도록 운영에 배포하지 않았다는 알림.
    func overdueBanner(days: Int) -> Banner {
        let what = partial == nil ? landings.last.map { "\($0.label) \($0.title)" } : brief
        let why = partial == nil
            ? L("병합한 지 \(days)일이 지났지만 \(environment)에 배포되지 않았습니다.",
                "Merged " + plural(days, "day") + " ago but not deployed to \(environment).")
            : L("일부만 배포한 지 \(days)일이 지났습니다.", "Only partly deployed for " + plural(days, "day") + ".")
        return Banner(id: reviewKey, title: L("운영에 안 나간 변경: \(repo)", "Not in production: \(repo)"),
                      body: [what, why].compactMap { $0 }.joined(separator: "\n"), url: url)
    }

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

/// 실패했을 때와, 실패하던 줄기가 다시 성공했을 때만 알린다.
struct AlertMemory {
    private struct Seen { var run: Run; var failed: Bool }
    private var lines: [Status.Line: Seen] = [:]
    /// 레포를 처음 본 시각.
    private var known: [String: Date] = [:]

    /// 레포를 처음 본 때의 결과는 기억만 하고 알리지 않는다.
    mutating func observe(repo: String, runs: [Run], now: Date) -> [RunAlert] {
        let first = known[repo] == nil
        let since = known[repo] ?? now
        known[repo] = since
        var latest: [Status.Line: Run] = [:]
        for run in runs where run.conclusion == "success" || RunState.isFailure(run.conclusion) {
            let line = Status.Line(run)
            if let old = latest[line], !Status.isNewer(run, than: old) { continue }
            latest[line] = run
        }
        var alerts: [RunAlert] = []
        for (line, run) in latest {
            let before = lines[line]
            if let before, !Status.isNewer(run, than: before.run) { continue }
            let failed = run.conclusion != "success"
            lines[line] = Seen(run: run, failed: failed)
            // 누가 실행을 지우면 오래된 실행이 목록에 새로 올라온다. GitHub과 이 맥의 시계 차이로 한 시간을 봐준다.
            if first || run.updatedAt < since.addingTimeInterval(-3600) { continue }
            if failed { alerts.append(.failed(run)) } else if before?.failed == true { alerts.append(.recovered(run)) }
        }
        return alerts.sorted { $0.run.updatedAt < $1.run.updatedAt }
    }

    /// 지켜보기를 그만둔 레포를 잊는다. 다시 고르면 처음 본 것으로 친다.
    mutating func forget(repo: String) {
        known[repo] = nil
        lines = lines.filter { $0.key.repo != repo }
    }
}

struct QuietHours: Codable, Equatable {
    var enabled = false
    /// 자정부터 센 분.
    var start = 22 * 60
    var end = 8 * 60

    func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        guard enabled, start != end else { return false }
        let minute = Self.minute(of: date, calendar: calendar)
        return start < end ? (start..<end).contains(minute) : minute >= start || minute < end
    }

    static func minute(of date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}
