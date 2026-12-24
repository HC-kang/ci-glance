import Foundation

/// 서버마다 배포 잡을 나눈 레포에서 일부만 나간 것과, 끝 커밋이 안 나간 까닭.
@MainActor
func partialTests() async {
    print("일부만 배포한 것과 까닭")
    let suite = "ci-glance-partial-tests"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    defer { defaults.removePersistentDomain(forName: suite) }
    func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
    let one = "deploy", two = "deploy (server 2)"
    typealias Deploy = (id: Int, sha: String, state: String, run: Int, job: String)
    var clock = t0, pushed = t0, tool = "https://github.com/maple-works/orchard-api/actions/runs", lostJobs = false
    /// 새것부터.
    var history: [Deploy] = []
    /// 실행마다 잡의 이름과 결과. 결과가 `completed`의 결론이 아니면 도는 상태로 본다.
    var jobs: [Int: [(String, String)]] = [:]
    var landed = false, runs: [String] = []
    func serve() {
        let history = history, jobs = jobs, landed = landed, runs = runs, pushed = pushed, tool = tool, lostJobs = lostJobs, at = clock
        FakeGitHub.reset { request in
            let path = request.url!.path, id = Int(path.split(separator: "/").dropLast().last ?? "") ?? 0
            func job(_ number: Int, _ name: String, _ result: String) -> String {
                let live = ["in_progress", "queued", "waiting"].contains(result)
                return #"{"id":\#(number),"name":"\#(name)","status":"\#(live ? result : "completed")","conclusion":\#(live ? "null" : "\"\(result)\"")}"#
            }
            if path == "/user" { return .init(body: #"{"login":"dana"}"#) }
            if path.hasSuffix("/repos") { return .init(body: #"[{"name":"orchard-api","default_branch":"main","pushed_at":"\#(iso(pushed))"}]"#) }
            if path.hasSuffix("/environments") { return .init(body: #"{"environments":[{"name":"prod"}]}"#) }
            if path.hasSuffix("/statuses") {
                let item = history.first { $0.id == id }!
                return .init(body: #"[{"state":"\#(item.state)","log_url":"\#(tool)/\#(item.run)/job/\#(item.id)"}]"#)
            }
            if path.hasSuffix("/deployments") {
                let tag = "\"\(history.map { "\($0.id)\($0.state)" })\""
                if request.value(forHTTPHeaderField: "If-None-Match") == tag { return .init(status: 304) }
                return .init(headers: ["ETag": tag], body: "[" + history.map {
                    #"{"id":\#($0.id),"sha":"\#($0.sha)","ref":"main","created_at":"\#(iso(t0))","updated_at":"\#(iso(t0 + Double($0.state.count)))"}"#
                }.joined(separator: ",") + "]")
            }
            if path.contains("/compare/") {
                let commit = #"{"sha":"c9","parents":[],"author":{},"commit":{"message":"제목 (#9)","committer":{"date":"\#(iso(at))"}}}"#
                return .init(body: #"{"status":"\#(landed ? "ahead" : "identical")","ahead_by":\#(landed ? 1 : 0),"commits":[\#(landed ? commit : "")],"files":[]}"#)
            }
            if path.contains("/actions/jobs/") {
                if lostJobs { return .init(status: 404) }
                return .init(body: job(1, history.first { "\($0.id)" == path.split(separator: "/").last! }!.job, "success"))
            }
            if path.hasSuffix("/jobs") {
                return .init(body: #"{"total_count":\#(jobs[id]!.count),"jobs":[\#(jobs[id]!.enumerated().map { job($0 + 900, $1.0, $1.1) }.joined(separator: ","))]}"#)
            }
            return .init(body: "{\"workflow_runs\":[\(runs.joined(separator: ","))]}")
        }
    }
    let monitor = Monitor(defaults: defaults, now: { clock }, token: { _ in "secret-token" }, makeClient: FakeGitHub.client)
    monitor.fetchIncidents = { [] }
    var notices: [String] = []
    monitor.onOverdue = { notices += $0.map(\.id) }
    monitor.prefs = Prefs(account: "dana", owner: "maple-works")
    func cycle(after seconds: TimeInterval = 1900) async { monitor.stop(); clock += seconds; serve(); await monitor.cycle() }
    /// 처음부터 다시 읽는다.
    func fresh(_ list: [Deploy], _ results: [Int: [(String, String)]]) async -> [String]? {
        (history, jobs) = (list, results)
        monitor.reconnect()
        await cycle(after: 0)
        return monitor.gaps.first?.partial?.jobs.map(\.name)
    }
    // 앞 커밋 p1은 실행 10에서 두 서버에 나갔다.
    let both: [Deploy] = [(2, "p1", "success", 10, two), (1, "p1", "success", 10, one)]

    equal("앞에서 같이 나가던 서버 하나가 빠지면 알린다", await fresh([(3, "p2", "success", 11, one)] + both, [11: [("build", "success"), (one, "success"), (two, "skipped"), ("notify", "skipped")]]), [two])
    let gap = monitor.gaps[0]
    equal("새 병합이 없어도 줄이 남고, 실행을 연다", [gap.ahead == 0, gap.ignorable, gap.url?.path == "/maple-works/orchard-api/actions/runs/11", gap.landings.isEmpty],
          [true, false, true, true])
    equal("안 나간 레포로 세지만 새 병합으로는 세지 않는다", [monitor.freshCount, monitor.mergedCount], [1, 0])
    await cycle()
    equal("바뀐 것이 없으면 잡을 다시 읽지 않는다", FakeGitHub.count("/jobs"), 0)
    clock = t0 + 86_400
    await cycle(after: 0)
    equal("하루가 지나면 세고 알린다", [[monitor.overdueCount == 1 ? "1" : "0"], notices], [["1"], ["orchard-api/prod"]])
    history.insert((4, "p2", "success", 11, two), at: 0)
    jobs[11] = [(one, "success"), (two, "success")]
    await cycle()
    equal("나머지 서버도 배포하면 사라진다", monitor.gaps.count, 0)

    equal("한 서버가 실패해도 알린다", await fresh([(4, "p2", "failure", 11, two), (3, "p2", "success", 11, one)] + both, [11: [(one, "success"), (two, "failure")]]), [two])
    equal("승인을 기다리는 서버도 안 나간 것이다", await fresh([(4, "p2", "waiting", 11, two), (3, "p2", "success", 11, one)] + both, [11: [(one, "success"), (two, "waiting")]]), [two])
    equal("도는 중이면 기다린다", await fresh([(3, "p2", "success", 11, one)] + both, [11: [(one, "success"), (two, "queued")]]), nil)
    jobs[11] = [(one, "success"), (two, "skipped")]
    await cycle()
    equal("배포 기록이 그대로여도 실행이 끝나면 다시 본다", monitor.gaps.first?.partial?.jobs.map(\.name), [two])
    equal("두 번 이어서 빠져도 알린다", await fresh([(4, "p3", "success", 12, one), (3, "p2", "success", 11, one)] + both, [12: [(one, "success"), (two, "skipped")]]), [two])

    equal("번갈아 배포하는 잡은 빠진 것이 아니다", await fresh(
        [(5, "p3", "success", 12, "app a"), (4, "p2", "success", 11, "app b"), (3, "p2", "failure", 11, "app b"), (2, "p1", "success", 10, "app a"), (1, "p1", "success", 9, "app b")],
        [12: [("app a", "success"), ("app b", "skipped")]]), nil)
    equal("같은 커밋이 다른 실행에서 나갔으면 빠진 것이 아니다", await fresh([(4, "p2", "success", 12, one), (3, "p2", "success", 11, two)] + both, [12: [(one, "success"), (two, "skipped")]]), nil)
    equal("배포 잡이 하나뿐인 레포", await fresh([(2, "p2", "success", 11, one), (1, "p1", "success", 10, one)], [11: [(one, "success"), (two, "skipped")]]), nil)
    equal("이런 레포는 잡을 읽지 않는다", FakeGitHub.count("/jobs"), 0)
    tool = "https://orchard-api.vercel.app"
    equal("다른 도구의 배포는 판정하지 않는다", await fresh([(3, "p2", "success", 11, one)] + both, [:]), nil)
    tool = "https://github.com/maple-works/orchard-api/actions/runs"
    lostJobs = true
    _ = await fresh([(3, "p2", "success", 11, one)] + both, [11: [(one, "success"), (two, "skipped")]])
    await cycle()
    await cycle()
    equal("옛 실행이 지워졌으면 판정하지 않고, 레포는 확인한 것으로 둔다", [monitor.gaps.count, monitor.unsureReleases.count, monitor.releaseCounts.judged], [0, 0, 1])
    lostJobs = false

    // 끝 커밋이 안 나간 까닭
    landed = true
    pushed = clock
    func reason(_ list: [String]) async -> RunState? {
        runs = list + [runJSON(11, "success", branch: "main", at: clock - 7200, sha: "p2", workflow: 7)]
        _ = await fresh([(3, "p2", "success", 11, one)], [11: [(one, "success")], 21: [("build", "success"), (one, "skipped")]])
        monitor.expandedGaps = ["orchard-api/prod"]
        await cycle(after: 5)
        return monitor.reason(monitor.gaps[0])?.state
    }
    func head(_ conclusion: String?, workflow: Int = 7, status: String? = nil) -> String {
        runJSON(21, conclusion, branch: "main", at: clock - 60, sha: "c9", workflow: workflow, status: status)
    }
    equal("까닭: 실패", await reason([head("failure")]), .failed)
    equal("까닭: 도는 중", await reason([head(nil)]), .running)
    equal("까닭: 승인 대기", await reason([head(nil, status: "waiting")]), .waiting)
    equal("까닭: 배포를 건너뜀", await reason([head("success")]), .deployPending)
    equal("배포하지 않는 워크플로의 실패는 까닭이 아니다", await reason([head("failure", workflow: 8)]), nil)
    monitor.stop()
}

@MainActor
func languageTests() {
    print("언어")
    defer { Language.isKorean = true }
    let busy = Glance.busy(failed: 2, running: 0, undeployed: 0, waiting: 1)
    equal("한국어", [busy.text, RunState.deployPending.label], ["실패 2, 승인 대기 1", "배포 대기"])
    Language.isKorean = false
    equal("영어", [busy.text, RunState.deployPending.label], ["Failed 2, Needs approval 1", "Ready to deploy"])
    equal("수와 단위", [plural(1, "repo"), plural(2, "repo"), plural(0, "branch", "branches")], ["1 repo", "2 repos", "0 branches"])
    let states: [RunState] = [.failed, .running, .queued, .waiting, .undeployed, .deployPending, .success, .cancelled, .skipped]
    let glances: [Glance] = [.setup, .lost, .loading, .quiet, .good, .reviewed(1, alongside: nil), .hidden(1, alongside: .good), .unsure(repos: 1, deploys: 1, partial: true), busy]
    let groups: [RunList.Group] = [.more, .active, .pending, .moreGaps, .ignored]
    let list = RunList([], expanded: [])
    let run = makeRun(1, "success"), rule = DeployRule(keywords: ["deploy"], manualBranches: [])
    let updates = [UpdateError.missingAsset, .badChecksum, .badSignature, .badVersion, .unzipFailed, .notWritable, .translocated].map { Monitor.message($0) }
    // 한 식으로 이으면 CI의 컴파일러가 시간 안에 형을 정하지 못한다.
    var texts: [String] = states.map(\.label)
    texts += glances.map(\.text)
    for group in groups { texts += [list.title(group, open: true), list.title(group, open: false)] }
    texts += updates
    texts += [RunAlert.failed(run).title, RunAlert.recovered(run).title, run.starterNote ?? ""]
    texts += RunAlert.recovered(run).body(rule: rule).split(separator: "\n").suffix(1).map(String.init)
    equal("영어 화면에 한글이 섞이지 않는다", texts.filter { $0.contains { ("가"..."힣").contains($0) } }, [])
}
