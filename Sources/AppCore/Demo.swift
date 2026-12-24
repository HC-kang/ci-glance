import Foundation

/// `CIGLANCE_DEMO`를 README에 적힌 값으로 켜면 보이는 지어낸 자료. 네트워크, 토큰, 저장된 설정을 쓰지 않는다.
@MainActor
struct Demo {
    static let login = "demo-user"

    let expandFailure: Bool
    var watched: [String: Monitor.Watched] = [:]
    var jobs: [Int: [Job]] = [:]
    var releases: [String: ReleaseState] = [:]
    var prefs = Prefs()
    var lastContact: Date? = Date()
    var trouble: Monitor.Trouble?
    var update = Monitor.Update.none
    var usage = GitHubClient.Usage(sent: 412, counted: 37, rate: .init(limit: 5000, remaining: 4870, reset: Date() + 2400))

    static let log = """
    $ npm test
    > orchard-api@2.4.0 test
    PASS src/price.test.ts
    FAIL src/coupon.test.ts
      할인 쿠폰 > 기간이 끝난 쿠폰은 쓸 수 없다
        expected 400, got 200
          at src/coupon.test.ts:41:24
    Tests: 1 failed, 86 passed, 87 total
    error: Process completed with exit code 1.
    """

    init(_ name: String) {
        expandFailure = name == "busy"
        prefs.account = Self.login
        prefs.owner = "demo-space"
        let clock = Date()
        let now = clock - (name == "offline" ? 1500 : name == "limited" ? 420 : 0)
        lastContact = now
        var id = 100
        func job(_ name: String, _ conclusion: String?, _ seconds: Double, steps: [Job.Step] = []) -> Job {
            id += 1
            return Job(id: id, name: name, status: conclusion == nil ? "in_progress" : "completed", conclusion: conclusion,
                       startedAt: now - 600, completedAt: conclusion == nil ? nil : now - 600 + seconds, steps: steps)
        }
        func add(_ repo: String, _ branch: String, _ workflow: String, _ title: String, _ status: String, _ conclusion: String?,
                 ago minutes: Double, took seconds: Double = 0, by actor: String = "demo-user", event: String = "push", sha: String? = nil, jobs list: [Job] = []) {
            id += 1
            let start = now - minutes * 60
            let run = Run(id: id, attempt: 1, number: id, workflowID: abs((repo + workflow).hashValue), workflow: workflow,
                          title: title, repo: repo, branch: branch, event: event, status: status, conclusion: conclusion,
                          startedAt: start, updatedAt: conclusion == nil ? now : start + seconds, actor: actor,
                          triggeredBy: actor, url: URL(string: "https://github.com/demo-space/\(repo)/actions/runs/\(id)"), sha: sha)
            let repoState = Repo(name: repo, pushedAt: start)
            watched[repo, default: .init(repo: repoState, checkedAt: now)].runs.append(run)
            jobs[id] = list.isEmpty ? [job("build", conclusion, seconds)] : list
        }
        if name != "good", name != "undeployed" {
            add("orchard-api", "feature/coupon", "시험", "만료된 쿠폰을 막는다", "completed", "failure", ago: 6, took: 192, jobs: [
                job("lint", "success", 24),
                job("test", "failure", 168, steps: [.init(name: "npm test", number: 4, conclusion: "failure")]),
            ])
            add("lantern-app", "develop", "빌드", "지도 화면을 나눈다", "in_progress", nil, ago: 3, by: "demo-bot")
            add("tide-web", "develop", "배포", "머리말 높이를 고친다", "completed", "success", ago: 18, took: 251, by: "demo-ci",
                jobs: [job("build", "success", 240), job("deploy", "skipped", 0)])
        }
        add("orchard-api", "main", "배포", "쿠폰 기능을 합친다", "completed", "success", ago: 42, took: 305, sha: "244f00ba4",
            jobs: [job("build", "success", 300), job("deploy", "skipped", 0)])
        add("tide-web", "main", "배포", "첫 화면 글을 바꾼다", "completed", "success", ago: 65, took: 288, by: "demo-ci",
            event: "workflow_dispatch", jobs: [job("build", "success", 201), job("deploy", "success", 80)])
        add("pebble-batch", "main", "밤 작업", "정산 자료를 모은다", "completed", "success", ago: 180, took: 744, by: "demo-bot", event: "schedule")
        add("lantern-app", "feature/map", "빌드", "지도를 미리 받는다", "completed", "cancelled", ago: 220, took: 35)
        add("harbor-docs", "main", "문서", "설치 안내를 고친다", "completed", "success", ago: 300, took: 58, by: "demo-ci")
        switch name {
        case "failures":
            for n in 1...19 {
                let repo = String(format: "service-%02d", n)
                add(repo, "develop", "검사", "Merge pull request #\(n + 40) from demo-space/fix/cache-\(n)",
                    "completed", "failure", ago: Double(6 + n), took: 92)
            }
            add("release", "main", "출시", "승인을 기다립니다", "waiting", nil, ago: 8)
        case "crowded":
            for n in 1...119 {
                let repo = String(format: "module-%03d", n)
                let title = "Merge pull request #\(n + 8) from demo-space/fix/cache-\(n)"
                if n <= 16 {
                    add(repo, "develop", "검사", title, "in_progress", nil, ago: Double(n))
                } else if n <= 29 {
                    add(repo, "main", "배포", title, "completed", "success", ago: Double(n),
                        took: 91, jobs: [job("deploy", "skipped", 0)])
                } else {
                    add(repo, "develop", "검사", title, "completed", "success", ago: Double(n), took: 87)
                }
            }
        case "empty", "setup":
            watched = [:]
            if name == "setup" { prefs = Prefs(); lastContact = nil }
        case "offline":
            trouble = .offline
        case "limited":
            trouble = .limited(until: clock + 1200)
            usage.rate = .init(limit: 5000, remaining: 214, reset: clock + 1200)
        case "undeployed":
            func release(_ repo: String, deployed hours: Double, _ merges: [(number: Int, title: String, by: String, ago: Double)],
                         commits: Int, paths: [String]) {
                let base = Deployment(id: 1, sha: "0a1b2c3d4e5f", ref: "main", createdAt: now - hours * 3600, updatedAt: now - hours * 3600)
                var list = (0..<max(0, commits - merges.count)).map {
                    Comparison.Commit(sha: "c\($0)", parents: [], message: "작업", date: now - 90 * 3600, login: merges[0].by)
                }
                for (index, merge) in merges.enumerated() {
                    list.append(.init(sha: "\(merge.number)f00ba4", parents: [index == 0 ? base.sha : "\(merges[index - 1].number)f00ba4"],
                                      message: "Merge pull request #\(merge.number) from demo-space/work-\(merge.number)\n\n\(merge.title)",
                                      date: now - merge.ago * 3600, login: merge.by))
                }
                var track = ReleaseState.Track()
                track.deployed = base
                track.branch = "main"
                track.comparison = Comparison(status: "ahead", ahead: commits, commits: list, paths: paths,
                                              url: URL(string: "https://github.com/demo-space/\(repo)/compare/0a1b2c3...main"))
                releases[repo] = ReleaseState(environments: ["prod"], tracks: ["prod": track])
                watched[repo, default: .init(repo: Repo(name: repo, pushedAt: now), checkedAt: now)].checkedAt = now
            }
            release("harbor-docs", deployed: 68, [(16, "검색 색인을 다시 만든다", "demo-ci", 62), (18, "오래된 주소를 새 주소로 넘긴다", "demo-user", 39)],
                    commits: 9, paths: ["src/search.ts", "src/routes.ts"])
            release("lantern-app", deployed: 41, [(26, "지도 연결이 끊기면 다시 잇는다", "demo-user", 26)], commits: 4, paths: ["src/map.ts"])
            release("orchard-api", deployed: 1.5, [(238, "가입 현황을 돌려주는 API", "demo-user", 1.1), (244, "쿠폰 기능을 합친다", "demo-ci", 0.7)],
                    commits: 25, paths: (0..<53).map { "src/file-\($0).ts" })
            release("tide-web", deployed: 22, [(59, "회원 화면에 고치는 곳을 표시한다", "demo-bot", 0.35)], commits: 10, paths: ["src/member.vue"])
            for repo in ["cedar-worker", "maple-admin", "pebble-batch", "willow-queue"] {
                release(repo, deployed: 70, [(15, "배포 잡이 끝나기를 기다리지 않는다", "demo-ci", 50)], commits: 2, paths: [".github/workflows/deploy.yml"])
            }
        case "filtered":
            prefs.mineOnly = true
        case "update":
            update = .available(.init(tag: "v9.0.0", notes: "", assets: []))
        case "loggedout":
            trouble = .token(.ghLoggedOut)
            watched = [:]
            lastContact = nil
        default: break
        }
    }
}
