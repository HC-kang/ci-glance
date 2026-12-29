import Foundation

private func titled(_ message: String, title: String = "제목", event: String = "push") -> Run {
    var run = makeRun(1, "success", event: event)
    run.title = title
    run.merge = MergeNote(message: message)
    return run
}

func titleTests() {
    print("실행 제목")
    let pull = titled("Merge pull request #7 from maple-works/feature/coupon-dev\n\nfeat(api): 쿠폰을 합친다\n\n자세한 설명", title: "Merge pull request #7 from maple-works/feature/cou…")
    equal("병합 실행은 PR 제목을 쓰고 앞의 갈래를 뺀다", pull.headline, "쿠폰을 합친다")
    equal("잘린 제목 대신 병합한 브랜치를 끝까지 보인다", pull.source, "feature/coupon-dev")
    equal("까닭에 PR 번호를 쓴다", pull.cause, "PR #7 병합")
    equal("포크의 이름은 남긴다", titled("Merge pull request #7 from dana/fix\n\n고친다").source, "dana/fix")
    let bare = titled("Merge pull request #7 from maple-works/fix/a", title: "Merge pull request #7 from maple-works/fix/a")
    equal("PR 제목이 없으면 번호와 브랜치를 보인다", bare.headline, "#7  fix/a")
    let branch = titled("Merge branch 'feature/map' into develop", title: "Merge branch 'feature/map' into develop")
    equal("PR 없이 병합하면 브랜치 이름을 쓴다", [branch.headline, branch.source, branch.cause], ["feature/map 병합", "feature/map", "푸시"])
    equal("원격 브랜치의 origin은 뺀다", titled("Merge remote-tracking branch 'origin/stage' into main").source, "stage")
    equal("병합이 아니면 없다", ["가격을 고친다 (#8)", "Merge the coupon feature", "Merge pull request #x from a/b", ""].map { MergeNote(message: $0) }, [nil, nil, nil, nil])
    equal("갈래처럼 보이지 않는 앞말은 둔다", ["fix!: 고친다", "WORK-1: 고친다", "주의: 고친다", "docs: "].map { titled("", title: $0).headline },
          ["고친다", "WORK-1: 고친다", "주의: 고친다", "배포"])
    equal("돈 까닭", ["pull_request", "workflow_dispatch", "schedule", "release"].map { titled("", event: $0).cause }, ["PR 검사", "손으로 시작", "예약", "release"])

    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    func decoded(_ event: String) -> Run? {
        try? decoder.decode(Run.self, from: Data(runJSON(1, "success", event: event, message: "Merge pull request #7 from maple-works/fix\n\n고친다").utf8))
    }
    equal("push 실행만 커밋에서 병합을 읽는다", ["push", "workflow_dispatch", "pull_request"].map { decoded($0)?.merge?.number }, [7, nil, nil])
}

func boardTests() {
    print("환경별 표")
    let production = Prefs.list(Prefs().releaseEnvironments)
    func environment(_ name: String) -> DeployEnvironment { .init(name, production: production) }
    equal("올라가는 순서로 놓는다", ["prod", "Preview", "stg", "qa", "Production", "dev", "staging"].map(environment).sorted().map(\.name),
          ["dev", "qa", "Preview", "staging", "stg", "Production", "prod"])
    equal("운영 전 환경을 운영으로 보지 않는다", environment("preprod").kind, .staging)
    func deployment(_ ref: String, _ name: String?) -> Deployment { .init(id: 1, sha: "a", ref: ref, environment: name, createdAt: t0, updatedAt: t0) }
    equal("배포 기록에서 브랜치와 환경의 짝을 모은다", DeployEnvironment.routes([
        deployment("develop", "dev"), deployment("main", "prod"), deployment("main", "stage"), deployment("develop", "dev"),
        deployment("old", "removed"), deployment("main", nil),
    ], existing: ["dev", "stage", "prod"]), ["develop": ["dev"], "main": ["prod", "stage"]])

    func item(_ number: Int, _ state: RunState, _ names: [String], repo: String = "orchard-api") -> Status.Item {
        var item = Status.Item(run: makeRun(number, state == .running || state == .queued ? nil : "success", repo: repo, at: t0 + Double(number)),
                               state: state, isCurrent: true, deployUnknown: false)
        item.environments = names.map(environment)
        return item
    }
    let board = EnvironmentBoard([
        item(5, .queued, ["dev"]), item(4, .running, ["dev"]), item(3, .success, ["dev"]),
        item(9, .cancelled, ["prod"]), item(2, .failed, ["prod"]), item(8, .success, []),
        item(20, .success, ["dev", "prod"], repo: "tide-web"), item(6, .queued, ["stage"], repo: "lantern-app"), item(7, .queued, ["stage"], repo: "lantern-app"),
    ])
    func cell(_ repo: String, _ name: String) -> [Int]? {
        board.rows.first { $0.repo == repo }?.cells[environment(name)].map { [$0.item.run.number, $0.queued] }
    }
    equal("환경마다 도는 것과 차례를 기다리는 것을 센다", board.columns.map { "\($0.environment.name) \($0.running) \($0.queued)" }, ["dev 1 1", "stage 0 2", "prod 0 0"])
    equal("도는 레포가 먼저, 다음은 최근에 돈 순서", board.rows.map(\.repo), ["lantern-app", "orchard-api", "tide-web"])
    equal("도는 실행을 보이고 뒤에 기다리는 수를 센다", cell("orchard-api", "dev"), [4, 1])
    equal("도는 것이 없으면 먼저 시작할 실행을 보인다", cell("lantern-app", "stage"), [6, 1])
    equal("취소한 실행은 앞 결과를 덮지 않는다", cell("orchard-api", "prod"), [2, 0])
    equal("한 브랜치가 두 환경에 배포하면 두 칸에 보인다", [cell("tide-web", "dev"), cell("tide-web", "prod")], [[20, 0], [20, 0]])
    check("배포하지 않는 실행만 있으면 비어 있다", EnvironmentBoard([item(1, .running, [])]).rows.isEmpty)

    let running = RunList([item(9, .queued, ["prod"]), item(8, .running, []), item(7, .running, ["dev"]), item(6, .running, ["prod"])], expanded: [])
    equal("도는 것 중 운영에 나가는 것을 먼저 보인다", running.rows.map(\.id), [6, 7, 8, 9].map { .run(1_000_000 + $0) })
    let six = (1...6).map { item($0, .running, ["dev"]) }
    equal("여섯 개까지는 묶지 않고, 일곱 개부터 묶는다", [RunList(six, expanded: []).rows.count, RunList(six + [item(7, .running, [])], expanded: []).rows.count], [6, 6])
    equal("일곱 개의 끝은 묶음이다", RunList(six + [item(7, .running, [])], expanded: []).rows.last?.id, .group(.active))
}

/// 가짜 GitHub의 배포 기록에서 실행의 환경을 배우는지 본다.
@MainActor
func environmentTests() async {
    print("실행의 환경")
    let suite = "ci-glance-environment-tests"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    defer { defaults.removePersistentDomain(forName: suite) }
    var clock = t0
    func serve(_ runs: [String]) {
        FakeGitHub.reset { request in
            let path = request.url!.path, query = request.url!.query ?? ""
            if path == "/user" { return .init(body: #"{"login":"dana"}"#) }
            if path.hasSuffix("/repos") { return .init(body: #"[{"name":"orchard-api","default_branch":"main","pushed_at":"2027-01-15T08:00:00Z"}]"#) }
            if path.hasSuffix("/environments") { return .init(body: #"{"environments":[{"name":"dev"},{"name":"stage"}]}"#) }
            if path.hasSuffix("/deployments"), !query.contains("environment=") {
                if request.value(forHTTPHeaderField: "If-None-Match") == "\"d1\"" { return .init(status: 304) }
                return .init(headers: ["ETag": "\"d1\""], body: "[" + [("develop", "dev"), ("stage", "stage"), ("stage", "gone")].map {
                    #"{"id":1,"sha":"a","ref":"\#($0)","environment":"\#($1)","created_at":"2027-01-15T08:00:00Z","updated_at":"2027-01-15T08:00:00Z"}"#
                }.joined(separator: ",") + "]")
            }
            if path.hasSuffix("/jobs") {
                let name = path.contains("/runs/8") ? "lint" : "deploy"
                return .init(body: #"{"total_count":1,"jobs":[{"id":1,"name":"\#(name)","status":"completed","conclusion":"success"}]}"#)
            }
            return .init(body: "{\"workflow_runs\":[\(runs.joined(separator: ","))]}")
        }
    }
    let monitor = Monitor(defaults: defaults, now: { clock }, token: { _ in "secret-token" }, makeClient: FakeGitHub.client)
    monitor.fetchIncidents = { [] }
    monitor.prefs = Prefs(account: "dana", owner: "maple-works")
    monitor.stop()
    let runs = [runJSON(12, nil, branch: "develop", at: t0), runJSON(11, "success", branch: "stage", at: t0),
                runJSON(80, "success", branch: "develop", at: t0, workflow: 8), runJSON(81, nil, branch: "develop", at: t0, workflow: 8),
                runJSON(13, "success", branch: "develop", at: t0, event: "pull_request"), runJSON(14, "success", branch: "feature", at: t0)]
    func names() -> [Int: [String]] { Dictionary(uniqueKeysWithValues: monitor.items.map { ($0.id, $0.environments.map(\.name)) }) }
    func asked() -> Int { FakeGitHub.seen.filter { $0.url!.path.hasSuffix("/deployments") }.count }
    // 앞선 검사 실행의 잡은 목록이 보일 때만 읽는다. 그 전에는 지금 도는 검사가 배포인지 모른다.
    monitor.isListVisible = true
    serve(runs)
    await monitor.cycle()
    equal("배포하는 실행에만 환경을 붙인다", names(), [12: ["dev"], 11: ["stage"], 80: [], 81: [], 13: [], 14: []])
    equal("운영 환경이 없어도 한 번에 읽는다", asked(), 1)
    clock += 600
    serve(runs)
    await monitor.cycle()
    equal("한 시간 안에는 다시 묻지 않는다", asked(), 0)
    clock += 3600
    serve(runs)
    await monitor.cycle()
    equal("바뀌지 않았으면 배운 것을 유지한다", [asked(), names()[12] == ["dev"] ? 1 : 0], [1, 1])
    monitor.prefs.watchReleases = false
    equal("배포 기록을 읽지 않으면 환경도 보이지 않는다", names()[12], [])
    monitor.prefs.showsBoard = true
    equal("고른 화면을 기억한다", Prefs.load(defaults).showsBoard, true)
}
