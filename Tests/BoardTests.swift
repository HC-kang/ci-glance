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
    equal("갈래처럼 보이지 않는 앞말은 둔다", ["fix!: 고친다", "Feat(api): 고친다", "WORK-1: 고친다", "payments: 고친다", "docs: "].map { titled("", title: $0).headline },
          ["고친다", "고친다", "WORK-1: 고친다", "payments: 고친다", "배포"])
    equal("돈 까닭", ["pull_request", "workflow_dispatch", "schedule", "release"].map { titled("", event: $0).cause }, ["PR 검사", "손으로 시작", "예약", "release"])

    var up = titled("Merge pull request #7 from maple-works/develop\n\n올린다")
    up.branch = "stage"
    equal("출발한 브랜치와 도착한 브랜치를 모두 보인다", up.routeText, "develop → stage")
    up.branch = "develop"
    equal("같은 브랜치를 당겨 온 병합과 병합이 아닌 실행은 하나만 보인다", [up.routeText, makeRun(1, "success").routeText], ["develop", makeRun(1, "success").branch])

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
    func ordered(_ names: [String]) -> [String] { names.map(environment).sorted().map(\.name) }
    equal("널리 쓰는 이름을 올라가는 순서로 놓는다", ordered(["prod", "Preview", "stg", "qa", "Production", "dev", "staging"]),
          ["dev", "qa", "Preview", "staging", "stg", "prod", "Production"])
    equal("환경이 둘이고 이름이 달라도 순서가 맞다", ordered(["live", "beta"]), ["beta", "live"])
    equal("환경이 다섯이어도 순서가 맞다", ordered(["live", "canary", "integration", "tokyo", "alpha"]), ["alpha", "integration", "tokyo", "canary", "live"])
    equal("모르는 이름은 번호 순서로 놓는다", ordered(["ring-10", "ring-2", "ring-1"]), ["ring-1", "ring-2", "ring-10"])
    equal("운영 전 환경을 운영으로 보지 않는다", ["preprod", "pre-prod", "non-prod", "pre-prd", "eu-live"].map { environment($0).kind }, [.staging, .staging, .staging, .staging, .production])
    equal("prd도 운영으로 본다", ordered(["prd", "stage", "dev"]), ["dev", "stage", "prd"])
    equal("낱말의 가운데는 보지 않는다", ["latest", "delivery"].map { environment($0).kind }, [.other, .other])
    func deployment(_ ref: String, _ name: String?) -> Deployment { .init(id: 1, sha: "a", ref: ref, environment: name, createdAt: t0, updatedAt: t0) }
    equal("배포 기록에서 브랜치와 환경의 짝을 모은다", DeployEnvironment.routes([
        deployment("develop", "dev"), deployment("main", "prod"), deployment("main", "stage"), deployment("develop", "dev"),
        deployment("old", "removed"), deployment("main", nil),
    ], existing: ["dev", "stage", "prod"]), ["develop": ["dev"], "main": ["prod", "stage"]])

    func item(_ number: Int, _ state: RunState, _ names: [String], repo: String = "orchard-api", workflow: Int = 7, branch: String = "develop") -> Status.Item {
        let conclusions: [RunState: String] = [.failed: "failure", .cancelled: "cancelled"]
        let active = state == .running || state == .queued
        var run = makeRun(number, active ? nil : conclusions[state] ?? "success", status: state == .queued ? "queued" : nil, repo: repo, branch: branch, at: t0 + Double(number))
        run.workflowID = workflow
        var item = Status.Item(run: run, state: state, isCurrent: true, deployUnknown: false)
        item.environments = names.map(environment)
        return item
    }
    let items = [
        item(5, .queued, ["dev"]), item(4, .running, ["dev"]), item(3, .success, ["dev"]),
        item(9, .cancelled, ["prod"]), item(2, .failed, ["prod"]), item(8, .success, []),
        item(20, .success, ["dev", "prod"], repo: "tide-web"), item(6, .queued, ["stage"], repo: "lantern-app"), item(7, .queued, ["stage"], repo: "lantern-app"),
    ]
    let board = EnvironmentBoard(items)
    func cards(_ board: EnvironmentBoard, _ repo: String, _ name: String) -> [[Int]] {
        board.rows.first { $0.repo == repo }?.cells[environment(name)]?.cards.map { [$0.item.run.number, $0.queued] } ?? []
    }
    equal("환경마다 도는 것과 차례를 기다리는 것을 센다", board.columns.map { "\($0.environment.name) \($0.running) \($0.queued)" }, ["dev 1 1", "stage 0 2", "prod 0 0"])
    equal("실패한 레포, 도는 레포, 최근에 돈 레포 순서", board.rows.map(\.repo), ["orchard-api", "lantern-app", "tide-web"])
    equal("도는 실행을 보이고 뒤에 기다리는 수를 센다", cards(board, "orchard-api", "dev"), [[4, 1]])
    equal("도는 것이 없으면 먼저 시작할 실행을 보인다", cards(board, "lantern-app", "stage"), [[6, 1]])
    equal("취소한 실행은 앞 결과를 덮지 않는다", cards(board, "orchard-api", "prod"), [[2, 0]])
    equal("한 브랜치가 두 환경과 짝이면 두 칸에 보인다", [cards(board, "tide-web", "dev"), cards(board, "tide-web", "prod")], [[[20, 0]], [[20, 0]]])
    check("짝지은 환경이 없는 실행만 있으면 비어 있다", EnvironmentBoard([item(1, .running, [])]).rows.isEmpty)

    let mixed = EnvironmentBoard([item(1, .failed, ["dev"], workflow: 1), item(2, .running, ["dev"], workflow: 2), item(3, .success, ["dev"], workflow: 3), item(4, .success, ["dev"], workflow: 4)])
    equal("한 워크플로의 실패를 다른 워크플로의 성공이 가리지 않는다", cards(mixed, "orchard-api", "dev"), [[1, 0], [2, 0]])
    equal("나머지는 결과와 수로 줄인다", mixed.rows.first?.cells[environment("dev")]?.restText, "성공 2")
    let branches = EnvironmentBoard([item(1, .failed, ["dev"], branch: "develop"), item(2, .success, ["dev"], branch: "next")])
    equal("다른 브랜치의 성공도 실패를 가리지 않는다", cards(branches, "orchard-api", "dev"), [[1, 0]])
    var seen = item(1, .failed, ["dev"], workflow: 1)
    seen.reviewed = true
    let reviewed = EnvironmentBoard([seen, item(2, .success, ["dev"], workflow: 2)])
    equal("확인한 실패는 물러나고 수로 남는다", [cards(reviewed, "orchard-api", "dev").description, reviewed.rows.first?.cells[environment("dev")]?.restText], ["[[2, 0]]", "확인함 1"])
    var old = item(1, .failed, ["dev"])
    old.isCurrent = false
    equal("뒤의 실행이 덮은 실패는 봐야 할 것이 아니다", EnvironmentBoard([old]).rows.first?.cells[environment("dev")]?.cards.first?.isOpen, false)
    let covered = EnvironmentBoard([old, item(2, .success, ["dev"], workflow: 2)])
    equal("뒤의 실행이 덮은 실패도 나머지에 센다", covered.rows.first?.cells[environment("dev")]?.restText, "실패 1")
    let skipped = EnvironmentBoard([item(1, .undeployed, ["dev"]), item(2, .deployPending, ["prod"], branch: "main")])
    equal("배포했는지는 판단하지 않고 Actions의 결과만 보인다", skipped.rows.first.map { row in ["dev", "prod"].compactMap { row.cells[environment($0)]?.cards.first?.state } }, [.success, .success])
    equal("성공으로 보이는 실행은 확인할 것이 없다", skipped.rows.first?.cells[environment("dev")]?.cards.first?.canReview, false)

    func columns(_ shown: String) -> [String] { EnvironmentBoard(items, shown: Prefs.list(shown)).columns.map(\.environment.name) }
    equal("보일 환경과 순서를 바꾼다", [columns("prod, dev"), columns("PROD, *"), columns("live")], [["prod", "dev"], ["prod", "dev", "stage"], []])
    equal("보이지 않는 환경만 있는 레포는 뺀다", EnvironmentBoard(items, shown: ["stage"]).rows.map(\.repo), ["lantern-app"])

    let grid = EnvironmentBoard([
        item(9, .failed, ["dev"], repo: "a", workflow: 1), item(8, .running, ["dev"], repo: "a", workflow: 2), item(7, .success, ["prod"], repo: "a", branch: "main"),
        item(6, .success, ["prod"], repo: "b", branch: "main"), item(5, .success, ["dev"], repo: "c"),
    ])
    func walk(_ from: EnvironmentBoard.Key?, _ steps: [EnvironmentBoard.Direction]) -> [Int] {
        var key = from
        return steps.map { key = grid.move(from: key, $0); return grid.card(key)?.item.run.number ?? 0 }
    }
    equal("처음에는 첫 실행을 고른다", walk(nil, [.down]), [9])
    equal("아래로 모든 줄을 지난다", walk(nil, [.down, .down, .down, .down, .down]), [9, 8, 6, 5, 5])
    equal("위와 옆으로 이동하고 끝에서 멈춘다", walk(nil, [.down, .left, .right, .right, .down, .up]), [9, 9, 7, 7, 6, 7])
    equal("빈 표에서 이동한다", EnvironmentBoard([]).move(from: nil, .down), nil)
    let next = EnvironmentBoard([item(30, .running, ["prod"], repo: "b", branch: "main")])
    equal("같은 줄기의 새 실행이 와도 고른 자리가 남는다", next.card(grid.move(from: grid.move(from: grid.move(from: nil, .down), .down), .down))?.item.run.number, 30)

    let running = RunList([item(9, .queued, ["prod"]), item(8, .running, []), item(7, .running, ["dev"]), item(6, .running, ["prod"])], expanded: [])
    equal("도는 것 다음에 차례를 기다리는 것을 보인다", running.rows.map(\.id), [8, 7, 6, 9].map { .run(1_000_000 + $0) })
    let six = (1...6).map { item($0, .running, ["dev"]) }
    equal("여섯 개까지는 묶지 않고, 일곱 개부터 묶는다", [RunList(six, expanded: []).rows.count, RunList(six + [item(7, .running, [])], expanded: []).rows.count], [6, 6])
    equal("일곱 개의 끝은 묶음이다", RunList(six + [item(7, .running, [])], expanded: []).rows.last?.id, .group(.active))
}

func orderTests() {
    print("보일 환경과 순서")
    let found = ["dev", "qa", "stage", "prod"]
    func order(_ setting: String, _ found: [String] = found) -> EnvironmentOrder { .init(found: found, patterns: Prefs.list(setting)) }
    func rows(_ order: EnvironmentOrder) -> [String] { order.rows.map { ($0.isShown ? "" : "-") + ($0.isFound ? "" : "?") + $0.name } }
    func edited(_ order: EnvironmentOrder, _ change: (inout EnvironmentOrder) -> Void) -> String { var next = order; change(&next); return next.setting }
    equal("비어 있으면 모두 자동 순서로 보인다", [rows(order("")), [order("").setting]], [found, [""]])
    equal("적은 순서로 놓고 나머지는 숨긴 것으로 둔다", rows(order("prod, d*")), ["prod", "dev", "-qa", "-stage"])
    equal("숨기면 남은 것만 적는다", edited(order("")) { $0.toggle("qa") }, "dev, stage, prod")
    equal("다시 켜면 끝에 온다", edited(order("prod, dev")) { $0.toggle("stage") }, "prod, dev, stage")
    equal("옮긴다", [edited(order("")) { $0.move("prod", to: 0) }, edited(order("")) { $0.move("dev", to: 1) }, edited(order("")) { $0.move("dev", to: 99) }],
          ["prod, dev, qa, stage", "qa, dev, stage, prod", "qa, stage, prod, dev"])
    equal("자동과 같아지면 비운다", edited(order("qa, dev, stage, prod")) { $0.move("dev", to: 0) }, "")
    equal("숨긴 것은 옮기지 않는다", edited(order("prod, dev")) { $0.move("qa", to: 0) }, "prod, dev")
    equal("마지막 하나는 끄지 않는다", edited(order("prod")) { $0.toggle("prod") }, "prod")
    equal("아직 찾지 못한 환경도 지우지 않는다", [rows(order("live, prod")).description, edited(order("live, prod")) { $0.toggle("dev") }],
          [["?live", "prod", "-dev", "-qa", "-stage"].description, "live, prod, dev"])
    equal("찾지 못한 환경은 끄면 빠진다", edited(order("live, prod")) { $0.toggle("?live") }, "prod")
    equal("대소문자만 다른 이름은 한 줄이다", rows(order("", ["prod", "Prod"])), ["prod"])
    let odd = ["a*", "ab", "x, y", "[z]"]
    let kept = edited(order("", odd)) { $0.toggle("ab") }
    equal("특별한 글자가 든 이름도 그 이름만 찾는다", rows(order(kept, odd)), ["a*", "x, y", "[z]", "-ab"])
}

/// 가짜 GitHub의 배포 기록에서 실행의 환경을 배우는지 본다.
@MainActor
func environmentTests() async {
    print("실행의 환경")
    let (defaults, clean) = scratchDefaults("environment")
    defer { clean() }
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
    let monitor = fakeMonitor(defaults, now: { clock })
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
    equal("설정에 보일 환경을 찾는다", monitor.environmentNames, ["dev", "stage"])
    monitor.prefs.boardEnvironments = "stage"
    equal("설정에서 고른 환경만 표에 보인다", monitor.board.columns.map(\.environment.name), ["stage"])
    monitor.prefs.watchReleases = false
    equal("배포 기록을 읽지 않으면 환경도 보이지 않는다", names()[12], [])
    monitor.prefs.showsBoard = true
    equal("고른 화면을 기억한다", Prefs.load(defaults).showsBoard, true)
}
