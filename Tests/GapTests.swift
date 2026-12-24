import Foundation

private func commit(_ sha: String, _ parents: [String], _ message: String, at date: Date = t0, by login: String? = "dana") -> Comparison.Commit {
    .init(sha: sha, parents: parents, message: message, date: date, login: login)
}

private let deployed = Deployment(id: 1, sha: "p0", ref: "main", createdAt: t0 - 86_400, updatedAt: t0 - 86_400)

private func gap(_ commits: [Comparison.Commit], status: String = "ahead", ahead: Int? = nil, paths: [String]? = ["src/a.ts"],
                 repo: String = "orchard-api", ignore: [String] = [".github/**", "docs/**", "*.md"]) -> Gap? {
    Gap(repo: repo, environment: "prod", branch: "main", deployment: deployed,
        comparison: Comparison(status: status, ahead: ahead ?? commits.count, commits: commits, paths: paths,
                               url: URL(string: "https://github.com/maple-works/\(repo)/compare/p0...main")), ignore: ignore)
}

func gapTests() {
    print("운영에 안 나간 변경")
    // PR 안의 커밋은 병합하기 닷새 전에 만들었다.
    let merged = [commit("w1", ["p0"], "작업", at: t0 - 5 * 86_400, by: "noah"),
                  commit("n1", ["w1", "x"], "Merge branch 'main' into feature", at: t0 - 4 * 86_400, by: "noah"),
                  commit("m1", ["p0", "n1"], "Merge pull request #7 from maple-works/feature\n\n쿠폰을 합친다", at: t0 - 7200),
                  commit("s1", ["m1"], "가격을 고친다 (#8)\n\n자세한 설명", at: t0 - 3600)]
    let two = gap(merged)!
    equal("병합 커밋과 스쿼시에서 PR 번호와 제목을 읽는다", two.landings.map { "\($0.label) \($0.title)" }, ["#8 가격을 고친다", "#7 쿠폰을 합친다"])
    equal("PR 안의 커밋이 아니라 병합한 때부터 센다", two.since, t0 - 7200)
    equal("PR 주소를 만든다", two.landings[0].url?.absoluteString, "https://github.com/maple-works/orchard-api/pull/8")
    equal("PR 안에서 커밋한 사람도 「내 실행만」에 든다", two.people, ["dana", "noah"])
    let direct = gap([commit("abcdef1234", ["p0"], "바로 올린다")])!
    equal("PR 없이 올린 커밋은 커밋 번호로 보인다", [direct.landings[0].label, direct.landings[0].url?.lastPathComponent], ["abcdef1", "abcdef1234"])
    equal("제목의 괄호를 PR로 잘못 읽지 않는다", Gap.landing(commit("a", [], "값을 고친다 (#초안)")).number, nil)
    check("앞선 커밋이 없으면 만들지 않는다", gap([]) == nil && gap(merged, status: "behind", ahead: 0) == nil)

    equal("정한 날이 지나기 전과 뒤", [86_399, 86_400].map { direct.isOverdue(days: 1, now: t0 + $0) }, [false, true])
    check("상관없는 경로만 바뀌면 세지 않는다", { let g = gap(merged, paths: [".github/workflows/a.yml", "docs/x/y.png", "README.md"])!
        return g.ignorable && !g.isOverdue(days: 1, now: t0 + 9 * 86_400) }())
    equal("하나라도 다른 경로면 센다", gap(merged, paths: [".github/a.yml", "src/a.ts"])?.ignorable, false)
    equal("바뀐 파일을 다 모르면 상관없다고 하지 않는다", gap(merged, paths: nil)?.ignorable, false)
    equal("이력이 갈라지면 늦었다고 세지 않는다", gap(merged, status: "diverged")!.isOverdue(days: 1, now: t0 + 9 * 86_400), false)
    equal("커밋을 일부만 받으면 표시한다", gap(merged, ahead: 400)?.truncated, true)
    equal("환경 이름을 맞춘다", ["prod", "Production", "production-toss", "preprod", "stg"].map { Glob.matches($0, ["prod", "production", "production-*"]) },
          [true, true, true, false, false])
    equal("폴더 이름만 써도 된다", [Glob.matches("docs/a/b.txt", ["docs/"]), Glob.matches("src/docs.ts", ["docs/"])], [true, false])

    func files(_ count: Int) -> String {
        (0..<count).map { #"{"filename":"docs/\#($0).md"}"# }.joined(separator: ",")
    }
    func decode(_ files: String) -> Comparison? {
        try? JSONDecoder().decode(Comparison.self, from: Data(#"{"status":"ahead","ahead_by":1,"commits":[],"files":[\#(files)]}"#.utf8))
    }
    equal("파일이 300개면 나머지를 모르는 것으로 본다", [decode(files(299))?.paths?.count, decode(files(300))?.paths?.count], [299, nil])
    equal("옮긴 파일은 옛 경로도 본다", decode(#"{"filename":"docs/a.md","previous_filename":"src/a.ts"}"#)?.paths, ["docs/a.md", "src/a.ts"])

    // 쓰지 않는 환경
    func judged(days: Double, ahead: Int) -> Bool {
        var track = ReleaseState.Track()
        track.deployed = deployed
        track.comparison = Comparison(status: "ahead", ahead: ahead, commits: [commit("z", ["p0"], "작업", at: deployed.createdAt + days * 86_400)])
        return track.isJudged
    }
    equal("오래전에 버린 환경만 판정에서 뺀다", [judged(days: 91, ahead: 251), judged(days: 89, ahead: 251), judged(days: 400, ahead: 1)], [false, true, true])
    let names = Prefs.list(Prefs().releaseEnvironments)
    equal("기본 운영 환경 이름", ["prod", "prod-eu", "Production", "Production – docs", "production-toss", "preprod", "product-docs", "Preview"].map { Glob.matches($0, names) },
          [true, true, true, true, true, false, false, false])

    var memory = OverdueMemory()
    equal("처음 본 때 이미 늦은 것은 알리지 않고, 넘긴 순간에 한 번 알린다", [
        memory.observe(repo: "a", overdue: ["a/prod"]), memory.observe(repo: "b", overdue: []),
        memory.observe(repo: "b", overdue: ["b/prod"]), memory.observe(repo: "b", overdue: ["b/prod"]),
    ], [[], [], ["b/prod"], []])

    // 목록
    let main = makeRun(1, "success"), other = makeRun(2, "success", repo: "tide-web")
    let skipped = [makeJob("deploy", "skipped")]
    let items = Status.items([main, other], jobs: [main.id: skipped, other.id: skipped],
                             rule: .init(keywords: ["deploy"], manualBranches: ["main"]))
    let list = RunList(items, gaps: [two], covered: ["orchard-api/main"], expanded: [])
    equal("판정한 레포의 배포 대기는 레포 묶음이 대신하고, 나머지는 남는다", list.rows.map(\.id), [.gap("orchard-api/prod"), .run(other.id)])
    equal("구역의 시작", [list.gapStart, list.recentStart], [.gap("orchard-api/prod"), .run(other.id)])
    equal("숨긴 배포 대기도 검색하면 나온다", RunList(items, gaps: [two], covered: ["orchard-api/main"], expanded: [], query: "orchard").rows.map(\.id),
          [.gap("orchard-api/prod"), .run(main.id)])
    equal("PR 번호로 레포를 찾는다", RunList(items, gaps: [two], expanded: [], query: "#7").rows.map(\.id), [.gap("orchard-api/prod")])
    let many = (0..<9).map { gap(merged, repo: "r\($0)")! } + (0..<3).map { gap(merged, paths: ["a.md"], repo: "d\($0)")! }
    equal("다섯 개 다음은 묶고, 상관없는 것은 따로 묶는다", RunList([], gaps: many, expanded: []).rows.suffix(2).map(\.id),
          [.group(.moreGaps), .group(.ignored)])
    equal("펼치면 모두 나온다", RunList([], gaps: many, expanded: [.moreGaps, .ignored]).rows.count, 14)
    var seen = two
    seen.reviewed = true
    check("확인한 것은 목록에서 빠진다", RunList([], gaps: [seen], expanded: []).rows.isEmpty)
    var late = Status.Summary([])
    late.overdue = 2
    equal("늦은 배포는 도는 중보다 먼저, 실패보다 나중에 보인다", [Glance(summary: late).badge.mark,
        Glance.busy(failed: 0, running: 3, undeployed: 0, waiting: 0, overdue: 2).badge.mark,
        Glance.busy(failed: 1, running: 3, undeployed: 0, waiting: 0, overdue: 2).badge.mark], [.overdue, .overdue, .failed])
}

/// 가짜 GitHub으로 배포 기록을 읽는 것부터 알림까지 본다.
@MainActor
func releaseTests() async {
    let suite = "ci-glance-release-tests"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    defer { defaults.removePersistentDomain(forName: suite) }
    var clock = t0
    func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
    var pushed = t0, environments = ["dev", "prod"], broken: (part: String, status: Int)?, files = "src/a.ts"
    /// 새것부터: 번호, 커밋, ref, 상태.
    var history: [(id: Int, sha: String, ref: String, state: String)] = [(2, "p2", "main", "waiting"), (1, "p1", "main", "success")]
    /// main에서 p1 뒤에 들어온 커밋.
    var landed: [(sha: String, number: Int, at: Date)] = []
    /// 새것부터: 번호, 커밋, 이벤트, 배포 잡의 결과.
    var runs: [(id: Int, sha: String, event: String, deploy: String)] = []
    func serve() {
        let runs = runs, ranAt = clock - 5 * 86_400
        let pushed = pushed, environments = environments, broken = broken, files = files, history = history, landed = landed
        FakeGitHub.reset { request in
            let path = request.url!.path
            if let broken, path.contains(broken.part) { return .init(status: broken.status) }
            func tagged(_ body: String) -> FakeGitHub.Reply {
                let tag = "\"\(body.hashValue)\""
                return request.value(forHTTPHeaderField: "If-None-Match") == tag ? .init(status: 304) : .init(headers: ["ETag": tag], body: body)
            }
            if path == "/user" { return .init(body: #"{"login":"dana"}"#) }
            if path.hasSuffix("/repos") {
                return .init(body: #"[{"name":"orchard-api","default_branch":"develop","pushed_at":"\#(iso(pushed))"}]"#)
            }
            if path.hasSuffix("/environments") {
                return tagged("{\"environments\":[\(environments.map { "{\"name\":\"\($0)\"}" }.joined(separator: ","))]}")
            }
            if path.hasSuffix("/statuses") {
                let id = Int(path.split(separator: "/").dropLast().last!)
                return .init(body: #"[{"state":"\#(history.first { $0.id == id }!.state)"}]"#)
            }
            if path.hasSuffix("/deployments") {
                return tagged("[" + history.map {
                    #"{"id":\#($0.id),"sha":"\#($0.sha)","ref":"\#($0.ref)","created_at":"\#(iso(t0 - 9000))","updated_at":"\#(iso(t0 - ($0.state == "success" ? 8000 : 9000)))"}"#
                }.joined(separator: ",") + "]")
            }
            if path.contains("/compare/") {
                let base = path.components(separatedBy: "/compare/")[1].components(separatedBy: "...")[0]
                let rest = landed.firstIndex { $0.sha == base }.map { Array(landed[($0 + 1)...]) } ?? landed
                let commits = rest.enumerated().map { index, item in
                    #"{"sha":"\#(item.sha)","parents":[{"sha":"\#(index == 0 ? base : rest[index - 1].sha)"}],"author":{},"commit":{"message":"제목 (#\#(item.number))","author":{"name":"Dana"},"committer":{"date":"\#(iso(item.at))"}}}"#
                }
                return tagged(#"{"status":"\#(rest.isEmpty ? "identical" : "ahead")","ahead_by":\#(rest.count),"html_url":"https://github.com/maple-works/orchard-api/compare/x","commits":[\#(commits.joined(separator: ","))],"files":[{"filename":"\#(files)"}]}"#)
            }
            if path.hasSuffix("/jobs") {
                let id = Int(path.split(separator: "/").dropLast().last!)
                return .init(body: #"{"total_count":2,"jobs":[{"id":1,"name":"build","status":"completed","conclusion":"success"},{"id":2,"name":"deploy","status":"completed","conclusion":"\#(runs.first { $0.id == id }!.deploy)"}]}"#)
            }
            let list = runs.map { runJSON($0.id, "success", branch: "main", at: ranAt, event: $0.event, sha: $0.sha) }
            return .init(body: "{\"workflow_runs\":[\(list.joined(separator: ","))]}")
        }
    }
    let monitor = Monitor(defaults: defaults, now: { clock }, token: { _ in "secret-token" }, makeClient: FakeGitHub.client)
    monitor.fetchIncidents = { [] }
    var notices: [String] = []
    monitor.onOverdue = { notices += $0.map(\.id) }
    monitor.prefs = Prefs(account: "dana", owner: "maple-works")
    monitor.stop()
    func cycle(after seconds: TimeInterval = 600) async { clock += seconds; serve(); await monitor.cycle() }
    func paths(_ part: String) -> [String] { FakeGitHub.seen.map(\.url!.path).filter { $0.contains(part) } }

    await cycle(after: 0)
    equal("승인을 기다리는 배포를 건너뛰고 성공한 배포와 비교한다", paths("/compare/"), ["/repos/maple-works/orchard-api/compare/p1...main"])
    equal("다 나갔으면 비어 있고, 판정한 레포로 센다", [monitor.gaps.count, monitor.releaseCounts.judged, monitor.coveredBranches == ["orchard-api/main"] ? 1 : 0], [0, 1, 1])
    await cycle()
    equal("push가 없으면 다시 비교하지 않는다", FakeGitHub.count("/compare/"), 0)

    landed = [("c1", 7, clock)]
    pushed = clock
    let merged = clock
    await cycle(after: 60)
    equal("병합하면 나온다", [monitor.gaps.first?.landings.first?.label], ["#7"])
    equal("새 병합은 메뉴 막대에 세지 않는다", [monitor.overdueCount, monitor.freshCount], [0, 1])
    equal("하루가 지나기 전에는 알리지 않는다", notices, [])
    clock = merged + 86_400 - 10
    await cycle(after: 0)
    equal("하루가 되기 직전", [notices.count, monitor.overdueCount], [0, 0])
    await cycle(after: 10)
    equal("하루가 지나면 새 응답이 없어도 알린다", [notices, [monitor.glance.badge.mark == .overdue ? "운영 대기" : ""]], [["orchard-api/prod"], ["운영 대기"]])
    await cycle()
    equal("한 번만 알린다", notices.count, 1)

    monitor.toggleReview(monitor.gaps[0])
    equal("확인하면 세지 않는다", [monitor.overdueCount, monitor.reviewedGaps.count, monitor.glance.text.hasSuffix("확인함 1") ? 1 : 0], [0, 1, 1])
    landed.append(("c2", 8, clock))
    pushed = clock
    await cycle()
    equal("확인한 뒤 새로 병합하면 다시 보인다", [monitor.reviewedGaps.count, monitor.gaps.first?.landings.count, monitor.overdueCount], [0, 2, 1])

    history[0] = (2, "c1", "main", "success")
    await cycle(after: 1900)
    equal("승인한 배포가 성공하면 남은 것만 보인다", [monitor.gaps.first?.landings.map(\.label)], [["#8"]])
    history.insert((3, "c2", "main", "failure"), at: 0)
    await cycle(after: 1900)
    equal("실패한 배포는 나간 것으로 보지 않는다", monitor.gaps.count, 1)
    history.insert((4, "c2", "v1.2.0", "success"), at: 0)
    await cycle(after: 1900)
    equal("태그로 배포하면 태그가 아니라 기본 브랜치와 비교한다", paths("/compare/"), ["/repos/maple-works/orchard-api/compare/c2...develop"])
    equal("모두 나가면 사라진다", monitor.gaps.count, 0)

    broken = ("/deployments", 403)
    await cycle(after: 1900)
    await cycle(after: 1900)
    equal("배포 기록을 볼 수 없으면 알리고, 배포 대기를 숨기지 않는다", [monitor.unsureReleases, Array(monitor.coveredBranches)], [["orchard-api"], []])
    equal("그래도 실행을 보는 데는 문제가 없다", [monitor.trouble == nil, monitor.isLost], [true, false])
    broken = nil
    await cycle(after: 3700)
    equal("다시 읽으면 풀린다", monitor.unsureReleases, [])

    // 앱을 켰을 때 이미 늦은 것.
    landed.append(("c3", 9, clock - 5 * 86_400))
    history[0] = (4, "c2", "main", "success")
    pushed = clock
    notices = []
    monitor.reconnect()
    monitor.stop()
    await cycle()
    equal("켰을 때 이미 늦은 것은 보이기만 하고 알리지 않는다", [monitor.overdueCount, notices.count], [1, 0])
    files = ".github/workflows/a.yml"
    landed.append(("c4", 10, clock))
    pushed = clock
    await cycle()
    equal("CI 파일만 바뀌었으면 세지 않는다", [monitor.gaps.first?.ignorable == true ? 1 : 0, monitor.overdueCount, monitor.freshCount], [1, 0, 0])
    monitor.prefs.releaseIgnore = ""
    await cycle(after: 5)
    equal("설정을 바꿔서 늦은 것이 되면 알리지 않는다", [monitor.overdueCount, notices.count], [1, 0])
    // 배포를 건너뛴 실행. 목록의 기간(3일)보다 오래된 실행이다.
    runs = [(11, "c4", "push", "skipped"), (10, "c3", "push", "skipped")]
    await cycle(after: 1900)
    equal("접혀 있으면 기간 밖의 실행의 잡을 읽지 않는다", [FakeGitHub.count("/jobs"), monitor.items.count], [0, 0])
    monitor.expandedGaps = ["orchard-api/prod"]
    await cycle(after: 5)
    equal("펼치면 브랜치 끝의 배포를 건너뛴 실행을 찾는다", [monitor.reason(monitor.gaps[0])?.id, FakeGitHub.count("/jobs")], [11, 1])
    await cycle(after: 5)
    equal("읽은 잡은 다시 읽지 않는다", FakeGitHub.count("/jobs"), 0)
    runs.insert((12, "c4", "workflow_dispatch", "success"), at: 0)
    await cycle(after: 1900)
    equal("같은 커밋을 다시 돌려 배포 잡이 돌았으면 건너뛰었다고 하지 않는다", monitor.reason(monitor.gaps[0])?.id, nil)
    runs = [(11, "c4", "pull_request", "skipped"), (10, "c3", "push", "skipped")]
    await cycle(after: 1900)
    equal("PR 실행과 앞 커밋의 실행은 이유로 쓰지 않는다", monitor.reason(monitor.gaps[0])?.id, nil)
    monitor.expandedGaps = []
    runs = []
    monitor.prefs.watchReleases = false
    await cycle(after: 4000)
    equal("끄면 요청하지 않고 보이지도 않는다", [FakeGitHub.count("/deployments") + FakeGitHub.count("/environments"), monitor.gaps.count], [0, 0])
    monitor.prefs.watchReleases = true
    environments = ["dev"]
    await cycle(after: 4000)
    equal("운영 환경이 없으면 판정하지 않는다", [monitor.gaps.count, monitor.releaseCounts.judged, monitor.releaseCounts.none], [0, 0, 1])
}
