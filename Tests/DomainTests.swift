import Foundation

private let rule = DeployRule(keywords: ["deploy"], manualBranches: ["main"])

func statusTests() {
    print("상태 합치기와 배포 판정")
    func state(_ run: Run, _ jobs: [Job]? = nil) -> RunState { Status.state(of: run, jobs: jobs, rule: rule) }
    let dev = makeRun(1, "success", branch: "develop"), main = makeRun(1, "success")
    let skipped = [makeJob("build", "success"), makeJob("Deploy to dev", "skipped")]

    equal("배포 잡을 건너뛰면 배포 안 됨", state(dev, skipped), .undeployed)
    equal("손으로 배포하는 브랜치는 배포 대기", state(main, skipped), .deployPending)
    equal("배포 잡이 없으면 성공", state(dev, [makeJob("build", "success")]), .success)
    equal("서버별 배포 잡 중 하나라도 돌았으면 성공",
          state(dev, [makeJob("deploy", "success"), makeJob("deploy (server 2)", "skipped")]), .success)
    equal("배포 잡이 모두 건너뛴 것이면 배포 안 됨",
          state(dev, [makeJob("deploy", "skipped"), makeJob("deploy (server 2)", "skipped")]), .undeployed)
    equal("PR 실행은 배포를 건너뛰어도 성공", state(makeRun(1, "success", branch: "develop", event: "pull_request"), skipped), .success)
    equal("실패한 실행은 배포를 건너뛰어도 실패", state(makeRun(1, "failure", branch: "develop"), skipped), .failed)
    equal("잡을 아직 모르면 성공", state(dev), .success)
    equal("배포 잡의 이름을 바꿀 수 있다",
          Status.state(of: dev, jobs: [makeJob("release", "skipped")], rule: .init(keywords: ["ship", "release"], manualBranches: [])), .undeployed)
    equal("이름을 비우면 배포를 판정하지 않는다",
          Status.state(of: dev, jobs: skipped, rule: .init(keywords: [], manualBranches: [])), .success)

    for (conclusion, expected) in [("failure", RunState.failed), ("timed_out", .failed), ("startup_failure", .failed),
                                   ("cancelled", .cancelled), ("skipped", .skipped), ("neutral", .skipped), ("action_required", .waiting)] {
        equal("결론 \(conclusion)", state(makeRun(1, conclusion)), expected)
    }
    for (status, expected) in [("in_progress", RunState.running), ("queued", .queued), ("pending", .queued), ("waiting", .waiting)] {
        equal("상태 \(status)", state(makeRun(1, nil, status: status)), expected)
    }

    func summary(_ runs: [Run], jobs: [Int: [Job]] = [:]) -> Status.Summary { .init(Status.items(runs, jobs: jobs, rule: rule)) }
    equal("고친 실패는 세지 않는다", summary([makeRun(1, "failure"), makeRun(2, "success")]).failed, 0)
    equal("실패 뒤에 취소하면 여전히 실패", summary([makeRun(1, "failure"), makeRun(2, "cancelled")]).failed, 1)
    let rerun = summary([makeRun(1, "failure"), makeRun(2, nil)])
    equal("실패 뒤에 다시 돌면 도는 중만 센다", [rerun.failed, rerun.running], [0, 1])
    equal("새 실행에 밀려도 아직 돌면 센다", summary([makeRun(1, nil), makeRun(2, nil, status: "queued")]).running, 2)
    equal("브랜치와 워크플로를 따로 센다",
          summary([makeRun(1, "failure"), makeRun(1, "failure", branch: "develop"), makeRun(1, "failure", workflow: 2)]).failed, 3)
    equal("PR의 성공이 같은 브랜치의 push 실패를 덮지 않는다",
          summary([makeRun(2, "failure", branch: "develop"), makeRun(3, "success", branch: "develop", event: "pull_request")]).failed, 1)
    equal("옛 실행을 다시 돌려 실패해도 지금 상태는 새 실행이다",
          summary([makeRun(1, "failure", attempt: 2, at: t0 + 500), makeRun(2, "success")]).failed, 0)
    equal("나중에 배포하면 앞의 배포 안 됨은 세지 않는다",
          summary([dev, makeRun(2, "success", branch: "develop", event: "workflow_dispatch")],
                  jobs: [dev.id: skipped]).undeployed, 0)

    let order = Status.items([
        makeRun(9, "success", branch: "a", at: t0 + 900), makeRun(1, "failure", branch: "b", at: t0),
        makeRun(5, nil, branch: "c", at: t0 + 500), dev, makeRun(8, "failure", branch: "d", at: t0 + 800),
        makeRun(9, "success", branch: "d", at: t0 + 850),
    ], jobs: [dev.id: skipped], rule: rule)
    equal("실패, 도는 중, 배포 안 됨, 나머지 순서", order.map { "\($0.run.branch)\($0.run.number)" }, ["b1", "c5", "develop1", "a9", "d9", "d8"])

    print("거르기")
    let mine = makeRun(1, "success", actor: "Dana"), other = makeRun(1, "success", actor: "noah")
    equal("내 실행만", [mine, other].map(RunFilter(mineOnly: true, login: "dana").accepts), [true, false])
    var retried = other
    retried.triggeredBy = "dana"
    check("내가 다시 돌린 실행도 내 실행이다", RunFilter(mineOnly: true, login: "dana").accepts(retried))
    equal("브랜치", [mine, dev].map(RunFilter(branches: ["develop"]).accepts), [false, true])
    equal("오래된 실행은 빼고 도는 실행은 둔다", [mine, makeRun(2, nil)].map(RunFilter(since: t0 + 3600).accepts), [false, true])

    print("메뉴 막대")
    let none = Status.Summary([]), some = summary([makeRun(1, "failure"), makeRun(2, nil, branch: "develop")]), good = summary([main])
    func glance(_ s: Status.Summary, configured: Bool = true, lost: Bool = false, loading: Bool = false) -> Glance {
        Glance(summary: s, configured: configured, lost: lost, loading: loading)
    }
    let checked = summary([main], jobs: [main.id: [makeJob("deploy", "success")]])
    equal("실패와 도는 중을 함께 보인다", glance(some).text, "실패 1, 도는 중 1")
    equal("연결이 끊기면 앞 결과를 내세우지 않는다", glance(good, lost: true), .lost)
    equal("다 불러오기 전에는 모두 성공이라고 하지 않는다", glance(good, loading: true), .loading)
    equal("모두 성공", glance(checked), .good)
    equal("배포를 확인하지 못했으면 모두 성공이라고 하지 않는다", glance(good), .unsure(repos: 0, deploys: 1))
    equal("확인하지 못한 레포가 있으면 모두 성공이라고 하지 않는다", Glance(summary: checked, unsureRepos: 2), .unsure(repos: 2, deploys: 0))
    equal("SSO 승인이 없어 일부 레포만 받았으면 모두 성공이라고 하지 않는다",
          [Glance(summary: checked, partial: true)], [.unsure(repos: 0, deploys: 0, partial: true)])
    equal("빠진 수를 모르면 일부만 확인했다고 쓴다", Glance(summary: checked, unsureRepos: 1, partial: true).text,
          "일부 레포만 확인했습니다, 새로 확인하지 못한 레포 1개")
    let pending = Status.Summary(Status.items([main], jobs: [main.id: skipped], rule: rule))
    equal("수동 배포 대기는 따로 센다", [pending.deployPending, Glance(summary: pending) == .good ? 1 : 0], [1, 1])
    let off = DeployRule(keywords: [], manualBranches: [])
    equal("실패가 있어도 확인하지 못한 레포를 함께 알린다", Glance(summary: some, unsureRepos: 1).text, "실패 1, 도는 중 1, 확인 못 한 레포 1")
    equal("배포 판정을 끄면 배포를 확인하지 않아도 된다", Glance(summary: .init(Status.items([main], jobs: [:], rule: off))), .good)
    equal("실행이 없으면 성공이라고 하지 않는다", glance(none), .quiet)
    let mixed = Glance.busy(failed: 2, running: 17, undeployed: 3, waiting: 4)
    let deploy = Glance.busy(failed: 0, running: 17, undeployed: 3, waiting: 4)
    let approval = Glance.busy(failed: 0, running: 17, undeployed: 0, waiting: 4)
    let active = Glance.busy(failed: 0, running: 17, undeployed: 0, waiting: 0)
    let stale = Glance(summary: summary([makeRun(1, nil)]), unsureRepos: 2).badge
    equal("도는 중이어도 확인하지 못한 레포를 메뉴 막대에 먼저 보인다", [stale.mark == .unsure ? 1 : 0, stale.count], [1, 2])
    equal("가장 먼저 볼 상태의 수만 쓴다", [mixed, deploy, approval, active].compactMap { $0.badge.count }, [2, 3, 4, 17])
    equal("툴팁에는 모두 쓴다", mixed.text, "실패 2, 도는 중 17, 배포 안 됨 3, 승인 대기 4")
    let symbols = [glance(none, configured: false), .lost, .loading, .quiet, .good, .unsure(repos: 1, deploys: 0),
                   mixed, deploy, approval, active].map { $0.badge.mark }
    equal("상태마다 그림이 다르다", Set(symbols).count, 10)
}

func alertTests() {
    print("알림 조건")
    let back = makeRun(2, "success", branch: "develop")
    equal("회복 알림은 워크플로가 다시 성공했다고만 쓴다", RunAlert.recovered(back).title, "워크플로 다시 성공: \(back.repo)")
    check("배포를 판정하면 회복 알림에 배포 결과를 모른다고 쓴다",
          RunAlert.recovered(back).body(rule: rule).hasSuffix("\n배포 결과는 아직 확인하지 않았습니다."))
    check("배포를 판정하지 않으면 붙이지 않는다",
          !RunAlert.recovered(back).body(rule: .init(keywords: [], manualBranches: [])).contains("배포 결과"))
    check("실패 알림과 PR 실행에는 붙이지 않는다",
          !RunAlert.failed(back).body(rule: rule).contains("배포 결과")
          && !RunAlert.recovered(makeRun(2, "success", event: "pull_request")).body(rule: rule).contains("배포 결과"))
    func feed(_ steps: [[Run]]) -> [[String]] {
        var memory = AlertMemory()
        return steps.map { memory.observe(repo: "orchard-api", runs: $0, now: t0).map { alert in
            if case .failed = alert { return "실패 \(alert.run.number)" } else { return "회복 \(alert.run.number)" }
        } }
    }
    let ok1 = makeRun(1, "success"), bad2 = makeRun(2, "failure"), bad3 = makeRun(3, "failure"), ok4 = makeRun(4, "success")
    equal("처음 본 실패는 알리지 않는다", feed([[bad2], [bad2]]), [[], []])
    equal("처음부터 실패하던 브랜치가 성공하면 알린다", feed([[bad2], [ok4, bad2]]), [[], ["회복 4"]])
    equal("실패하면 한 번 알린다", feed([[ok1], [bad2, ok1], [bad2, ok1]]), [[], ["실패 2"], []])
    equal("이어서 실패하면 실행마다 알린다", feed([[ok1], [bad2], [bad3, bad2]]), [[], ["실패 2"], ["실패 3"]])
    equal("성공 뒤의 성공은 알리지 않는다", feed([[ok1], [ok4, ok1]]), [[], []])
    equal("도는 중과 취소는 알리지 않는다", feed([[ok1], [makeRun(2, nil), ok1], [makeRun(2, "cancelled"), ok1]]), [[], [], []])
    equal("실패, 취소, 성공 순서면 회복을 알린다", feed([[bad2], [makeRun(3, "cancelled"), bad2], [ok4, bad2]]), [[], [], ["회복 4"]])
    equal("못 본 사이의 실패와 성공은 마지막 상태만 본다", feed([[ok1], [ok4, bad3, bad2, ok1]]), [[], []])
    equal("다시 돌려서 성공하면 회복을 알린다", feed([[bad2], [makeRun(2, "success", attempt: 2)]]), [[], ["회복 2"]])
    equal("켠 뒤에 생긴 브랜치의 실패는 알린다", feed([[ok1], [makeRun(1, "failure", branch: "feature/map"), ok1]]), [[], ["실패 1"]])
    equal("다른 브랜치의 성공은 회복이 아니다", feed([[bad2], [makeRun(9, "success", branch: "develop"), bad2]]), [[], []])
    equal("PR의 성공은 push 실패의 회복이 아니다",
          feed([[ok1], [bad2, ok1], [makeRun(3, "success", event: "pull_request"), bad2, ok1]]), [[], ["실패 2"], []])
    equal("실행을 지워서 올라온 옛 실패는 알리지 않는다",
          feed([[ok1], [ok1, makeRun(1, "failure", branch: "old", at: t0 - 20 * 86_400)]]), [[], []])
    equal("실행이 없던 레포의 첫 실패는 알린다", feed([[], [bad2]]), [[], ["실패 2"]])
    var memory = AlertMemory()
    _ = memory.observe(repo: "orchard-api", runs: [ok1], now: t0)
    memory.forget(repo: "orchard-api")
    equal("다시 고른 레포는 처음 본 것으로 친다", memory.observe(repo: "orchard-api", runs: [bad2], now: t0), [])

    print("알림을 끄는 시간대")
    var seoul = Calendar(identifier: .gregorian)
    seoul.timeZone = TimeZone(identifier: "Asia/Seoul")!
    func at(_ hour: Int, _ minute: Int) -> Date { seoul.date(from: DateComponents(year: 2027, month: 1, day: 5, hour: hour, minute: minute))! }
    let night = QuietHours(enabled: true, start: 22 * 60, end: 8 * 60), lunch = QuietHours(enabled: true, start: 12 * 60, end: 13 * 60)
    equal("자정을 넘는 시간대", [at(21, 59), at(22, 0), at(3, 0), at(7, 59), at(8, 0)].map { night.contains($0, calendar: seoul) },
          [false, true, true, true, false])
    equal("낮 시간대", [at(11, 59), at(12, 0), at(13, 0)].map { lunch.contains($0, calendar: seoul) }, [false, true, false])
    equal("꺼 두었거나 시작과 끝이 같으면 쉬지 않는다", [QuietHours(start: 0, end: 1439), QuietHours(enabled: true, start: 60, end: 60)]
        .map { $0.contains(at(1, 0), calendar: seoul) }, [false, false])
}

func scheduleTests() {
    print("요청 간격")
    func tier(pushed: TimeInterval?, _ runs: [Run] = []) -> Schedule.Tier {
        Schedule.Activity(runs).tier(pushedAt: pushed.map { t0 - $0 }, now: t0)
    }
    equal("레포 확인 간격을 초 단위로 유지한다",
          [Schedule.Tier.hot, .warm, .cold, .idle].map(\.rawValue), [20, 120, 600, 1800])
    equal("push 후 10분과 하루 경계에서 간격을 바꾼다",
          [599, 600, 86399, 86400].map { tier(pushed: Double($0)) }, [.hot, .cold, .cold, .idle])
    equal("방금 push된 레포", tier(pushed: 300), .hot)
    equal("도는 실행이 있는 레포", tier(pushed: 5 * 86_400, [makeRun(1, nil, at: t0 - 600)]), .hot)
    equal("오늘 push된 레포", tier(pushed: 7200, [makeRun(1, "success", at: t0 - 7200)]), .warm)
    equal("push 없이 오늘 실행한 레포", tier(pushed: 9 * 86_400, [makeRun(1, "success", at: t0 - 7200)]), .warm)
    equal("며칠 조용한 레포", tier(pushed: 5 * 86_400, [makeRun(1, "success", at: t0 - 5 * 86_400)]), .cold)
    equal("실행이 한 번도 없던 레포", tier(pushed: 5 * 86_400), .idle)
    equal("승인을 기다리는 실행은 자주 보지 않는다", tier(pushed: 5 * 86_400, [makeRun(1, nil, status: "waiting", at: t0 - 600)]), .warm)
    equal("며칠째 멈춘 실행은 자주 보지 않는다", tier(pushed: 5 * 86_400, [makeRun(1, nil, status: "queued", at: t0 - 3 * 86_400)]), .cold)

    var watched = Monitor.Watched(repo: Repo(name: "api"))
    watched.runs = [makeRun(2, nil, at: t0), makeRun(1, nil, at: t0 - 5000)]
    equal("같은 실행도 두 시간이 지나면 간격이 바뀐다",
          [7199, 7200].map { watched.activity.tier(pushedAt: nil, now: t0 + Double($0)) }, [.hot, .warm])
    watched.runs = []
    equal("실행을 지우면 이전 활동 시각을 잊는다", watched.activity.tier(pushedAt: nil, now: t0), .idle)
    equal("실행 응답이 그대로여도 새 push를 반영한다", watched.activity.tier(pushedAt: t0, now: t0), .hot)

    func slow(_ remaining: Int, reset: TimeInterval = 600) -> Double? {
        Schedule.slowdown(RateReading(limit: 5000, remaining: remaining, reset: t0 + reset), now: t0)
    }
    equal("남은 한도에 따라 늘린다", [slow(4000), slow(1400), slow(700), slow(200)], [1, 2, 4, nil])
    equal("풀릴 시각이 지났으면 늘리지 않는다", slow(0, reset: -1), 1)
    equal("볼 수 없는 레포는 차츰 드물게 본다", [1, 2, 3, 5, 6].map(Schedule.denied), [60, 60, 300, 300, 3600])
    equal("실패가 이어지면 2분까지 늘린다", (1...7).map(Schedule.backoff), [5, 10, 20, 40, 80, 120, 120])

    // 가장 나쁜 경우: 레포 35개가 한 시간 내내 바쁘고 모든 응답이 한도를 쓴다.
    var remaining = 5000, calls = 0, due = [TimeInterval](repeating: 0, count: 36)
    for second in stride(from: 0.0, to: 3600, by: 5) {
        for i in due.indices where second >= due[i] {
            guard let factor = slow(remaining, reset: 3600 - second) else { break }
            calls += 1
            remaining -= 1
            due[i] = second + factor * (i == 35 ? Schedule.repoListInterval : Schedule.Tier.hot.rawValue)
        }
    }
    check("레포 35개가 모두 바빠도 한도의 5%를 남긴다", remaining >= 249 && calls > 3000, "부른 수 \(calls), 남은 수 \(remaining)")
}

func parsingTests() {
    print("로그 끝부분")
    let iso = ISO8601DateFormatter()
    let start = iso.date(from: "2027-01-05T01:00:05Z"), end = iso.date(from: "2027-01-05T01:00:07Z")
    let log = """
    \u{FEFF}2027-01-05T01:00:01.1000000Z 준비
    2027-01-05T01:00:05.1000000Z ##[group]Run npm test
    2027-01-05T01:00:06.1000000Z \u{1B}[31mFAIL\u{1B}[0m coupon
      이어지는 줄
    2027-01-05T01:00:07.1000000Z ##[error]Process completed with exit code 1.
    2027-01-05T01:00:07.2000000Z Post job cleanup.
    2027-01-05T01:00:09.1000000Z 정리
    """
    equal("실패한 단계만 남기고 꾸밈을 지운다", JobLog.tail(log, from: start, to: end),
          "Run npm test\nFAIL coupon\n  이어지는 줄\nerror: Process completed with exit code 1.")
    equal("끝에서 몇 줄만 보인다", JobLog.tail(log, from: start, to: end, lines: 1), "error: Process completed with exit code 1.")
    check("단계의 시각을 모르면 오류 줄까지 보인다", JobLog.tail(log, from: nil, to: nil).hasSuffix("exit code 1."))
    equal("빈 로그", JobLog.tail("", from: start, to: end), "")

    print("설정")
    equal("없는 항목은 기본값으로 채운다", Prefs.decode(Data(#"{"owner":"maple-works"}"#.utf8))?.deployKeywords, "deploy")
    equal("저장한 값을 그대로 읽는다", Prefs.decode(try! JSONEncoder().encode(Prefs(owner: "a", repos: ["b"], quiet: .init(enabled: true)))),
          Prefs(owner: "a", repos: ["b"], quiet: .init(enabled: true)))
    equal("쉼표로 나눈 목록", Prefs.list(" deploy, release ,,"), ["deploy", "release"])
    equal("조직 이름", ["maple-works", "", "-x", "a/b", "a b"].map(Prefs.isOwner), [true, false, false, false, false])

    print("gh")
    equal("로그인한 계정을 모두 읽는다", GH.parseAccounts("""
    github.com
      ✓ Logged in to github.com account dana (keyring)
      - Active account: true
      X Failed to log in to github.com account noah-k (keyring)
    """), ["dana", "noah-k"])
    equal("로그인하지 않았으면 비어 있다", GH.parseAccounts("You are not logged into any GitHub hosts."), [])
    equal("정한 위치에 gh가 없으면 다른 곳을 찾지 않는다", [GH.find(custom: "/nowhere/gh"), GH.find(custom: "gh"), GH.find(custom: "/bin")], [nil, nil, nil])
    let env = GH.environment(["HOME": "/h", "GH_TOKEN": "x", "GITHUB_TOKEN": "x", "GH_CONFIG_DIR": "/c"])
    equal("환경의 토큰이 고른 계정을 덮지 못한다", [env["GH_TOKEN"], env["GITHUB_TOKEN"], env["GH_CONFIG_DIR"]], [nil, nil, "/c"])
    check("활성 계정을 바꾸는 명령을 쓰지 않는다",
          !(GH.statusArguments + GH.tokenArguments("dana")).contains { ["switch", "login", "refresh"].contains($0) })
    equal("토큰처럼 생기지 않은 출력은 버린다", ["gho_0123456789abcdefghij", "no oauth token found", ""].map(GH.isToken), [true, false, false])
}
