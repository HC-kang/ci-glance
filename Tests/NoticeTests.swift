import Foundation

/// 실패 알림에 붙는 잡 이름과, GitHub 장애 알림 띠.
@MainActor
func noticeTests() async {
    print("실패한 잡과 GitHub 장애")
    let rule = DeployRule(keywords: ["deploy"], manualBranches: [])
    func job(_ name: String, step: String? = nil) -> Job {
        Job(id: 1, name: name, status: "completed", conclusion: "failure", steps: step.map { [.init(name: "checkout", number: 1, conclusion: "success"), .init(name: $0, number: 2, conclusion: "failure")] })
    }
    let run = makeRun(3, "failure")
    func body(_ jobs: [Job]) -> [String] { RunAlert.failed(run, jobs: jobs).body(rule: rule).components(separatedBy: "\n") }
    equal("잡을 모르면 전과 같다", body([]), ["main, 배포", "제목 3"])
    equal("실패한 잡과 단계를 제목 앞에 쓴다", body([job("deploy", step: "npm run deploy")]), ["main, 배포", "실패한 잡: deploy (단계: npm run deploy)", "제목 3"])
    var named = run
    named.title = named.workflow
    equal("워크플로 이름과 제목이 같으면 한 번만 쓴다", RunAlert.failed(named, jobs: [job("deploy")]).body(rule: rule), "main, 배포\n실패한 잡: deploy")
    let failed = RunAlert.failed(run).banner(rule: rule), recovered = RunAlert.recovered(run).banner(rule: rule)
    equal("실패 알림에만 소리를 내고, 누르면 실행을 연다", [failed.hasSound, recovered.hasSound, failed.url == run.url, failed.id == "\(run.id)-1"], [true, false, true, true])
    equal("여럿이면 나머지 수를 쓴다", body([job("lint"), job("test"), job("e2e")])[1], "실패한 잡: lint 외 2개")
    equal("긴 단계 이름은 줄인다", body([job("local", step: String(repeating: "가", count: 80))])[1].count, "실패한 잡: local (단계: )".count + 50)

    let (defaults, clean) = scratchDefaults("notice")
    defer { clean(); Monitor.detailWait = 10 }
    var clock = t0, runs: [String] = [], jobs = FakeGitHub.Reply(), slow = 0.0, remaining = 5000
    func serve() {
        let list = runs.joined(separator: ","), jobs = jobs, slow = slow
        let rate = ["X-RateLimit-Limit": "5000", "X-RateLimit-Remaining": "\(remaining)", "X-RateLimit-Reset": "4000000000"]
        FakeGitHub.reset { request in
            let path = request.url!.path
            if path == "/user" { return .init(body: #"{"login":"dana"}"#) }
            if path.hasSuffix("/repos") { return .init(body: #"[{"name":"orchard-api"}]"#) }
            if path.hasSuffix("/jobs") { if slow > 0 { Thread.sleep(forTimeInterval: slow) }; return jobs }
            return .init(headers: rate, body: "{\"workflow_runs\":[\(list)]}")
        }
    }
    let monitor = fakeMonitor(defaults, now: { clock })
    var sent: [String] = []
    monitor.onAlert = { sent += $0.map { $0.body(rule: rule).components(separatedBy: "\n").dropFirst().first ?? "" } }
    monitor.prefs = Prefs(account: "dana", owner: "maple-works", watchReleases: false)
    monitor.stop()
    var number = 1
    func fail() async -> [String] {
        number += 1
        sent = []
        clock += 600
        runs = [runJSON(number, "failure", at: clock)]
        serve()
        await monitor.cycle()
        await monitor.delivery?.value
        return sent
    }
    runs = [runJSON(1, "success", at: clock)]
    serve()
    await monitor.cycle()
    let failure = #"{"id":2,"name":"deploy","status":"completed","conclusion":"failure","steps":[{"name":"upload","number":3,"conclusion":"failure"}]}"#
    jobs = .init(body: #"{"total_count":2,"jobs":[{"id":1,"name":"build","status":"completed","conclusion":"success"},\#(failure)]}"#)
    equal("실패하면 실패한 잡을 읽어 알린다", await fail(), ["실패한 잡: deploy (단계: upload)"])
    jobs = .init(status: 502)
    equal("잡을 읽지 못해도 알린다", await fail(), ["제목"])
    jobs = .init(body: #"{"jobs":[]}"#)
    equal("잡이 없는 실패(워크플로 파일 오류)도 알린다", await fail(), ["제목"])
    jobs = .init(body: #"{"total_count":1,"jobs":[\#(failure)]}"#)
    (Monitor.detailWait, slow) = (0.1, 3)
    let start = Date()
    equal("답이 늦으면 기다리지 않고 알린다", await fail(), ["제목"])
    check("늦은 답을 끝까지 기다리지 않는다", Date().timeIntervalSince(start) < 2)
    (Monitor.detailWait, slow) = (10, 0)
    remaining = 600
    equal("한도가 얼마 안 남았으면 잡을 읽지 않고 알린다", await fail(), ["제목"])

    // 장애
    func decode(_ text: String) -> [Incident] { try! JSONDecoder().decode([Incident].self, from: Data(text.utf8)) }
    let actions = #"{"name":"Disruption with some services","started_at":"2026-12-10T17:16:56.537Z","components":[{"name":"Issues"},{"name":"Actions"}]}"#
    let pages = #"{"name":"Incident with Pages, not Actions","components":[{"name":"Pages"}]}"#
    var asked = 0, reply: [Incident]? = decode("[\(pages),\(actions)]")
    monitor.fetchIncidents = { asked += 1; guard let reply else { throw APIError.offline }; return reply }
    clock += 600
    await monitor.checkIncident()
    equal("이름이 아니라 영향받은 서비스로 Actions 장애를 고른다", monitor.incident?.name, "Disruption with some services")
    check("시작한 시각을 읽는다", monitor.incident?.started.flatMap(GitHubClient.date) != nil)
    clock += 299
    await monitor.checkIncident()
    equal("5분 안에는 다시 묻지 않는다", asked, 1)
    reply = decode("[\(pages)]")
    clock += 1
    await monitor.checkIncident()
    equal("끝나면 사라진다", [monitor.incident == nil ? 0 : 1, asked], [0, 2])
    reply = decode("[\(actions)]")
    clock += 300
    await monitor.checkIncident()
    reply = nil
    clock += 300
    await monitor.checkIncident()
    equal("확인하지 못하면 장애라고 하지 않는다", monitor.incident, nil)

    FakeGitHub.reset { _ in .init(body: "{\"incidents\":[\(actions)]}") }
    let found = try? await StatusFeed.unresolved(session: GitHubClient.makeSession(protocols: [FakeGitHub.self]))
    let request = FakeGitHub.seen.first
    equal("상태 페이지의 응답을 읽는다", found?.count, 1)
    check("상태 페이지에는 토큰 없이 GET만 보낸다", request?.httpMethod == "GET" && request?.url?.host == "www.githubstatus.com"
        && request?.value(forHTTPHeaderField: "Authorization") == nil)
    monitor.stop()
}
