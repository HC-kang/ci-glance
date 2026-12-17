import Foundation

/// `CIGLANCE_DEMO`를 busy, good, offline, limited, loggedout 중 하나로 켜면 보이는 지어낸 자료. 네트워크, 토큰, 저장된 설정을 쓰지 않는다.
@MainActor
struct Demo {
    static let login = "dana"

    var watched: [String: Monitor.Watched] = [:]
    var jobs: [Int: [Job]] = [:]
    var prefs = Prefs()
    var lastContact: Date? = Date()
    var trouble: Monitor.Trouble?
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
        prefs.account = Self.login
        prefs.owner = "maple-works"
        let now = Date()
        var id = 100
        func job(_ name: String, _ conclusion: String?, _ seconds: Double, steps: [Job.Step] = []) -> Job {
            id += 1
            return Job(id: id, name: name, status: conclusion == nil ? "in_progress" : "completed", conclusion: conclusion,
                       startedAt: now - 600, completedAt: conclusion == nil ? nil : now - 600 + seconds, steps: steps)
        }
        func add(_ repo: String, _ branch: String, _ workflow: String, _ title: String, _ status: String, _ conclusion: String?,
                 ago minutes: Double, took seconds: Double = 0, by actor: String = "dana", event: String = "push", jobs list: [Job] = []) {
            id += 1
            let start = now - minutes * 60
            let run = Run(id: id, attempt: 1, number: id, workflowID: abs((repo + workflow).hashValue), workflow: workflow,
                          title: title, repo: repo, branch: branch, event: event, status: status, conclusion: conclusion,
                          startedAt: start, updatedAt: conclusion == nil ? now : start + seconds, actor: actor,
                          triggeredBy: actor, url: URL(string: "https://github.com/maple-works/\(repo)/actions/runs/\(id)"))
            let repoState = Repo(name: repo, pushedAt: start)
            watched[repo, default: .init(repo: repoState, checkedAt: now)].runs.append(run)
            jobs[id] = list.isEmpty ? [job("build", conclusion, seconds)] : list
        }
        if name != "good" {
            add("orchard-api", "feature/coupon", "시험", "만료된 쿠폰을 막는다", "completed", "failure", ago: 6, took: 192, jobs: [
                job("lint", "success", 24),
                job("test", "failure", 168, steps: [.init(name: "npm test", number: 4, conclusion: "failure")]),
            ])
            add("lantern-app", "develop", "빌드", "지도 화면을 나눈다", "in_progress", nil, ago: 3, by: "noah")
            add("tide-web", "develop", "배포", "머리말 높이를 고친다", "completed", "success", ago: 18, took: 251, by: "mina",
                jobs: [job("build", "success", 240), job("deploy", "skipped", 0)])
        }
        add("orchard-api", "main", "배포", "쿠폰 기능을 합친다", "completed", "success", ago: 42, took: 305,
            jobs: [job("build", "success", 300), job("deploy", "skipped", 0)])
        add("tide-web", "main", "배포", "첫 화면 글을 바꾼다", "completed", "success", ago: 65, took: 288, by: "mina",
            event: "workflow_dispatch", jobs: [job("build", "success", 201), job("deploy", "success", 80)])
        add("pebble-batch", "main", "밤 작업", "정산 자료를 모은다", "completed", "success", ago: 180, took: 744, by: "noah", event: "schedule")
        add("lantern-app", "feature/map", "빌드", "지도를 미리 받는다", "completed", "cancelled", ago: 220, took: 35)
        add("harbor-docs", "main", "문서", "설치 안내를 고친다", "completed", "success", ago: 300, took: 58, by: "mina")
        switch name {
        case "offline":
            trouble = .offline
            lastContact = now - 1500
        case "limited":
            trouble = .limited(until: now + 1200)
            lastContact = now - 420
            usage.rate = .init(limit: 5000, remaining: 214, reset: now + 1200)
        case "loggedout":
            trouble = .token(.ghLoggedOut)
            watched = [:]
            lastContact = nil
        default: break
        }
    }
}
