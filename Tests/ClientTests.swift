import Foundation

/// 가짜 GitHub. 시험은 네트워크를 쓰지 않는다.
final class FakeGitHub: URLProtocol {
    struct Reply {
        var status = 200
        var headers: [String: String] = [:]
        var body = "{}"
        var error: URLError.Code?
    }

    nonisolated(unsafe) static var handler: (URLRequest) -> Reply = { _ in Reply() }
    nonisolated(unsafe) static var seen: [URLRequest] = []
    private static let lock = NSLock()

    static func reset(_ handler: @escaping (URLRequest) -> Reply) {
        lock.withLock { seen = []; self.handler = handler }
    }
    static func count(_ part: String) -> Int { lock.withLock { seen.filter { $0.url!.path.contains(part) }.count } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let reply = Self.lock.withLock { () -> Reply in
            Self.seen.append(request)
            return Self.handler(request)
        }
        if let code = reply.error {
            client?.urlProtocol(self, didFailWithError: URLError(code))
            return
        }
        if let next = reply.headers["Location"].flatMap(URL.init) {
            // 진짜 세션처럼 앞 요청의 머리말을 그대로 들고 넘어간다.
            var moved = request
            moved.url = next
            client?.urlProtocol(self, wasRedirectedTo: moved, redirectResponse:
                HTTPURLResponse(url: request.url!, statusCode: 302, httpVersion: nil, headerFields: reply.headers)!)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    /// 앞에서 준 것과 같으면 304로 답한다.
    static func tagged(_ request: URLRequest, _ body: String, headers: [String: String] = [:]) -> Reply {
        let tag = "\"\(body.hashValue)\""
        return request.value(forHTTPHeaderField: "If-None-Match") == tag ? Reply(status: 304, headers: headers)
            : Reply(headers: headers.merging(["ETag": tag]) { $1 }, body: body)
    }

    static func client(_ token: String = "secret-token") -> GitHubClient {
        GitHubClient(token: token, session: GitHubClient.makeSession(protocols: [FakeGitHub.self]))
    }
}

func runJSON(_ number: Int, _ conclusion: String?, repo: String = "orchard-api", branch: String = "develop", at date: Date = Date(),
             attempt: Int = 1, event: String = "push", head: String? = nil, sha: String = "f0", workflow: Int = 7, status: String? = nil, message: String? = nil) -> String {
    let time = iso(date)
    return """
    {"id":\(number),"run_attempt":\(attempt),"run_number":\(number),"workflow_id":\(workflow),"name":"배포","display_title":"제목","head_branch":"\(branch)","head_sha":"\(sha)",
     "head_commit":\(message.map { "{\"message\":\"\($0.replacingOccurrences(of: "\n", with: "\\n"))\"}" } ?? "null"),
     "event":"\(event)","status":"\(status ?? (conclusion == nil ? "in_progress" : "completed"))","conclusion":\(conclusion.map { "\"\($0)\"" } ?? "null"),
     "created_at":"\(time)","run_started_at":"\(time)","updated_at":"\(time)","actor":{"login":"dana"},"triggering_actor":null,
     "html_url":"https://github.com/maple-works/\(repo)/actions/runs/\(number)",
     "repository":{"name":"\(repo)","full_name":"maple-works/\(repo)"},"head_repository":{"name":"\(repo)","full_name":"\(head ?? "maple-works/\(repo)")"}}
    """
}

func clientTests() async {
    print("GitHub 읽기")
    FakeGitHub.reset { request in
        let first = request.url!.query!.contains("page=1&") || request.url!.query!.hasSuffix("page=1")
        let names = first ? Array(0..<100) : [99, 100]
        let body = names.map { "{\"login\":\"space-\($0)\"}" }.joined(separator: ",")
        return .init(headers: first ? ["X-GitHub-SSO": "partial-results"] : [:], body: "[\(body)]")
    }
    let organizations = try? await FakeGitHub.client().orgs()
    equal("조직 100개를 넘어도 중복 없이 모두 불러온다", organizations?.value.count, 101)
    equal("첫 페이지의 SSO 경고를 보존한다", organizations?.partial, true)
    let client = FakeGitHub.client()
    FakeGitHub.reset { request in
        let path = request.url!.path
        let body = path == "/user" ? #"{"login":"dana"}"# : path.hasSuffix("/logs") ? "로그" : path.hasSuffix("/jobs") ? #"{"jobs":[]}"#
            : path.hasSuffix("/runs") ? #"{"workflow_runs":[\#(runJSON(3, "success")),\#(runJSON(4, nil, branch: "main", head: "noah/orchard-api"))]}"# : "[]"
        return .init(headers: ["ETag": "W/\"a\"", "X-RateLimit-Limit": "5000", "X-RateLimit-Reset": "4000000000",
                               "X-RateLimit-Remaining": path.hasPrefix("/orgs") ? "4900" : "1200"], body: body)
    }
    let job = Job(id: 1, name: "test", status: "completed", conclusion: "failure")
    _ = try? await client.login()
    _ = try? await client.orgs()
    _ = try? await client.repos(owner: "maple-works", isUser: false, page: 1, etag: nil)
    _ = try? await client.repos(owner: "dana", isUser: true, page: 1, etag: "W/\"a\"")
    let page = try? await client.runs(owner: "maple-works", repo: "orchard-api", etag: nil)
    _ = try? await client.jobs(owner: "maple-works", repo: "orchard-api", run: 3)
    _ = try? await client.log(owner: "maple-works", repo: "orchard-api", job: job, step: nil)
    _ = try? await client.environments(owner: "maple-works", repo: "orchard-api", etag: nil)
    _ = try? await client.deployments(owner: "maple-works", repo: "orchard-api", environment: "prod", etag: nil)
    _ = try? await client.deploymentStatus(owner: "maple-works", repo: "orchard-api", id: 1)
    _ = try? await client.job(owner: "maple-works", repo: "orchard-api", id: 1)
    _ = try? await client.compare(owner: "maple-works", repo: "orchard-api", base: "a1", head: "main", etag: nil)
    equal("앱이 쓰는 API를 모두 불렀다", FakeGitHub.seen.count, 12)
    check("모든 요청이 본문 없는 GET이고 api.github.com으로만 간다", FakeGitHub.seen.allSatisfy {
        $0.httpMethod == "GET" && $0.httpBody == nil && $0.httpBodyStream == nil && $0.url?.host == "api.github.com" && $0.url?.scheme == "https"
    })
    check("토큰을 주소에 넣지 않는다", FakeGitHub.seen.allSatisfy { !$0.url!.absoluteString.contains("secret-token") })
    equal("조건부 요청에는 ETag를 보낸다", FakeGitHub.seen[3].value(forHTTPHeaderField: "If-None-Match"), "W/\"a\"")
    equal("실행을 읽는다", page?.value.map(\.branch), ["develop", "noah:main"])
    let usage = await client.usage(now: Date())
    let currentRate = await client.rate(now: Date())
    equal("요청 직전과 화면의 호출 한도가 같다", currentRate, usage.rate)
    let expiredRate = await client.rate(now: Date(timeIntervalSince1970: 4000000000))
    equal("한도 초기화 시각부터는 이전 한도를 쓰지 않는다", expiredRate, nil)
    equal("여러 한도 통 중 가장 적게 남은 것을 본다", usage.rate?.remaining, 1200)

    let rerun = runJSON(5, "failure").replacingOccurrences(of: #""actor":{"login":"dana"},"triggering_actor":null"#, with:
        #""actor":{"login":"dana","avatar_url":"https://avatars.githubusercontent.com/u/1?v=4"},"triggering_actor":{"login":"noah","avatar_url":"https://avatars.githubusercontent.com/u/2?v=4"}"#)
    let forged = runJSON(6, "failure").replacingOccurrences(of: #""actor":{"login":"dana"}"#,
        with: #""actor":{"login":"dana","avatar_url":"https://example.com/u/1?v=4"}"#)
    FakeGitHub.reset { _ in .init(body: #"{"workflow_runs":[\#(rerun),\#(forged)]}"#) }
    let people = try? await FakeGitHub.client().runs(owner: "maple-works", repo: "orchard-api", etag: nil)?.value
    equal("다시 돌린 사람과 그 사람의 사진을 보인다", [people?[0].starter, people?[0].avatar?.absoluteString],
          ["noah", "https://avatars.githubusercontent.com/u/2?v=4&s=40"])
    equal("처음 실행한 사람도 함께 적는다", people?[0].starterNote, "실행: dana, 다시 실행: noah")
    equal("사진 호스트가 아니면 사진을 받지 않는다", [people?[1].starter, people?[1].avatar?.absoluteString], ["dana", nil])
    equal("http 사진 주소도 받지 않는다", AvatarFeed.url("http://avatars.githubusercontent.com/u/1"), nil)
    let notAvatar = await AvatarFeed.fetch(URL(string: "https://example.com/u/1")!)
    equal("다른 호스트에는 요청하지 않는다", notAvatar, nil)

    var refused: [APIError?] = []
    for address in ["https://example.com/a", "http://github.com/a"] {
        do { _ = try await ReleaseFeed.fetch(URL(string: address)!); refused.append(nil) } catch { refused.append(error as? APIError) }
    }
    equal("새 판은 GitHub의 https 주소에서만 받는다", refused, [.denied, .denied])

    FakeGitHub.reset { _ in .init(status: 304) }
    var unchanged = false
    do { unchanged = try await client.runs(owner: "maple-works", repo: "orchard-api", etag: "W/\"a\"") == nil } catch {}
    check("304는 바뀐 것이 없다는 뜻이다", unchanged)
    let after = await client.usage(now: Date())
    equal("304는 한도를 쓴 수에 넣지 않는다", [after.sent, after.counted], [13, 12])

    FakeGitHub.reset { request in
        request.url!.host == "api.github.com" ? .init(status: 302, headers: ["Location": "https://logs.example.net/1"]) : .init(body: "끝")
    }
    let text = try? await client.log(owner: "maple-works", repo: "orchard-api", job: job, step: nil)
    equal("로그는 다른 호스트에서 받고, 그 호스트에는 토큰을 보내지 않는다",
          [text] + FakeGitHub.seen.map { $0.value(forHTTPHeaderField: "Authorization") }, ["끝", "Bearer secret-token", nil])
    FakeGitHub.reset { _ in
        .init(body: #"{"jobs":[{"id":1,"name":"test","status":"completed","started_at":"2027-01-05T01:00:00Z","completed_at":"2027-01-05T01:00:05.250Z","steps":[{"name":"test","number":1,"started_at":"2027-01-05T01:00:01Z","completed_at":"2027-01-05T01:00:05Z"}]}]}"#)
    }
    let timed = try? await client.jobs(owner: "demo", repo: "sample", run: 1).first
    equal("잡의 소수점 초를 보존한다", timed?.duration, 5.25)
    equal("단계의 시작과 종료 시각을 읽는다", timed?.steps?.first?.completedAt?.timeIntervalSince(timed?.steps?.first?.startedAt ?? .distantPast), 4)
    check("소수점 초가 있는 시각도 읽는다", GitHubClient.date("2027-01-05T01:00:05.250Z") != nil && GitHubClient.date("2027-01-05T01:00:05Z") != nil)

    func jobs(_ count: Int, total: Int?) -> String {
        let list = (0..<count).map { #"{"id":\#($0),"name":"build \#($0)","status":"completed","conclusion":"success"}"# }
        return "{\(total.map { "\"total_count\":\($0)," } ?? "")\"jobs\":[\(list.joined(separator: ","))]}"
    }
    func pageNumber(_ request: URLRequest) -> String? {
        URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "page" }?.value
    }
    FakeGitHub.reset { request in
        pageNumber(request) == "1" ? .init(body: jobs(100, total: 101))
            : .init(body: #"{"total_count":101,"jobs":[{"id":500,"name":"deploy","status":"completed","conclusion":"skipped"}]}"#)
    }
    let long = try? await client.jobs(owner: "demo", repo: "sample", run: 1)
    equal("잡이 100개를 넘으면 다음 쪽의 배포 잡까지 읽는다", [long?.count, long?.last?.id, FakeGitHub.seen.count], [101, 500, 2])
    FakeGitHub.reset { _ in .init(body: jobs(100, total: 100)) }
    _ = try? await client.jobs(owner: "demo", repo: "sample", run: 1)
    equal("잡이 정확히 100개면 한 쪽만 읽는다", FakeGitHub.seen.count, 1)
    FakeGitHub.reset { request in pageNumber(request) == "1" ? .init(body: jobs(100, total: 150)) : .init(status: 502) }
    var broke = false
    do { _ = try await client.jobs(owner: "demo", repo: "sample", run: 1) } catch { broke = true }
    check("다음 쪽을 읽지 못하면 앞 쪽만으로 판정하지 않는다", broke)
    FakeGitHub.reset { _ in .init(body: jobs(100, total: 5000)) }
    broke = false
    do { _ = try await client.jobs(owner: "demo", repo: "sample", run: 1) } catch { broke = true }
    equal("잡이 너무 많으면 20쪽에서 멈추고 판정하지 않는다", [broke ? 1 : 0, FakeGitHub.seen.count], [1, 20])

    func failure(_ status: Int, _ headers: [String: String] = [:], _ body: String = "{}") -> APIError? {
        GitHubClient.failure(status: status, headers: { headers[$0] }, body: Data(body.utf8), now: t0)
    }
    equal("401", failure(401), .unauthorized)
    equal("403은 이 레포만 볼 수 없는 것이다", failure(403), .denied)
    equal("404", failure(404), .denied)
    equal("502", failure(502), .server(502))
    equal("SSO", failure(403, ["X-GitHub-SSO": "required; url=https://github.com/orgs/maple-works/sso?authorization_request=A1"]),
          .sso(URL(string: "https://github.com/orgs/maple-works/sso?authorization_request=A1")))
    equal("SSO 주소가 GitHub이 아니면 열지 않는다", failure(403, ["X-GitHub-SSO": "required; url=https://example.com/sso"]), .sso(nil))
    equal("한도를 다 썼으면 풀릴 때까지 기다린다",
          failure(403, ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "1800000900"]), .limited(until: t0 + 900))
    equal("Retry-After", failure(429, ["Retry-After": "30"]), .limited(until: t0 + 30))
    equal("짧은 시간에 많이 부른 경우", failure(403, [:], "You have exceeded a secondary rate limit"), .limited(until: t0 + 60))

    let errors: [(Error, Monitor.Trouble)] = [
        (TokenError.ghMissing, .token(.ghMissing)), (APIError.unauthorized, .unauthorized), (APIError.sso(nil), .sso(nil)),
        (APIError.limited(until: t0), .limited(until: t0)), (APIError.server(502), .server(502)), (APIError.denied, .ownerDenied),
        (APIError.offline, .offline), (APIError.badData, .offline)
    ]
    equal("오류마다 할 일이 다른 문제로 나눈다", errors.map { Monitor.Trouble($0.0) }, errors.map(\.1))

    let original = GitHubClient.request("/repos/a/b/actions/jobs/1/logs", token: "secret-token")
    func follow(_ url: String) -> URLRequest? {
        var next = URLRequest(url: URL(string: url)!)
        next.setValue("Bearer secret-token", forHTTPHeaderField: "Authorization")
        return RedirectGuard.follow(next, from: original)
    }
    check("다른 호스트로 넘어갈 때 토큰을 뺀다", follow("https://logs.example.net/1").map { $0.value(forHTTPHeaderField: "Authorization") == nil } == true)
    equal("이름이 바뀐 레포로 넘어갈 때는 토큰을 둔다",
          follow("https://api.github.com/repositories/1")?.value(forHTTPHeaderField: "Authorization"), "Bearer secret-token")
    check("https가 아니면 따라가지 않는다", follow("http://api.github.com/x") == nil)
    equal("앱은 github.com 주소만 연다", ["https://github.com/a", "http://github.com/a", "https://github.com.example.net/a", "file:///etc"]
        .map { GitHubLink.url($0) != nil }, [true, false, false, false])
}

@MainActor
func monitorTests() async {
    print("지켜보기")
    let (defaults, clean) = scratchDefaults("monitor")
    defer { clean() }
    var clock = Date()
    var tokens = 0, runs = [runJSON(1, "success")], mode = FakeGitHub.Reply(), alerts: [String] = []
    /// 경로에 이 글자가 있으면 이 상태로 답한다.
    var broken: (part: String, status: Int)?, deploy = "skipped", limit = 5000, pushed = "2027-01-05T00:00:00Z", sso: String?
    func serve() {
        let body = "{\"workflow_runs\":[\(runs.joined(separator: ","))]}", mode = mode, broken = broken, deploy = deploy, pushed = pushed
        let sso = sso
        let rate = ["X-RateLimit-Limit": "5000", "X-RateLimit-Remaining": "\(limit)", "X-RateLimit-Reset": "\(Int(clock.timeIntervalSince1970) + 1800)"]
        FakeGitHub.reset { request in
            if mode.status != 200 || mode.error != nil { return mode }
            let path = request.url!.path
            if let broken, path.hasSuffix(broken.part) { return .init(status: broken.status) }
            if path == "/user" { return .init(body: #"{"login":"dana"}"#) }
            if path.hasSuffix("/repos") {
                // 304에는 SSO 머리말을 붙이지 않는다. 앞 쪽의 경고를 기억해야 한다.
                let tag = "\"repos-\(sso ?? "")\""
                if request.value(forHTTPHeaderField: "If-None-Match") == tag { return .init(status: 304) }
                return .init(headers: (sso.map { ["X-GitHub-SSO": $0] } ?? [:]).merging(["ETag": tag]) { $1 }, body: #"[{"name":"orchard-api","pushed_at":"\#(pushed)"},{"name":"secret-box"},{"name":"tide-web"},{"name":"attic","archived":true}]"#)
            }
            if path.contains("secret-box") { return .init(status: 403) }
            if path.contains("tide-web") { return .init(body: #"{"workflow_runs":[]}"#) }
            if path.hasSuffix("/jobs") {
                return .init(body: #"{"jobs":[{"id":1,"name":"deploy","status":"completed","conclusion":"\#(deploy)"}]}"#)
            }
            return FakeGitHub.tagged(request, body, headers: rate)
        }
    }
    let monitor = fakeMonitor(defaults, now: { clock }, token: { tokens += 1; return "secret-token" })
    monitor.onAlert = { alerts += $0.map(\.title) }
    equal("고르기 전에는 연결하지 않는다", monitor.glance, .setup)
    monitor.prefs = Prefs(account: "dana", owner: "maple-works", watchReleases: false)
    monitor.stop()
    func cycle(after seconds: TimeInterval = 600) async { clock += seconds; serve(); await monitor.cycle(); await monitor.delivery?.value }

    runs = [runJSON(1, "failure")]
    await cycle(after: 0)
    equal("볼 수 없는 레포가 있으면 실패와 함께 알린다", monitor.glance, .busy(failed: 1, running: 0, undeployed: 0, waiting: 0, unsure: 1))
    await cycle(after: 60)
    await cycle(after: 60)
    equal("실패 하나를 보인다", monitor.glance, .busy(failed: 1, running: 0, undeployed: 0, waiting: 0))
    equal("이미 있던 실패로는 알리지 않는다", alerts, [])
    equal("보관된 레포는 빼고, 권한 없는 레포는 따로 알린다", [monitor.repoNames, monitor.deniedRepos], [["orchard-api", "secret-box", "tide-web"], ["secret-box"]])

    monitor.toggleReview(monitor.items[0])
    equal("실패를 확인하면 설정에 남는다", Prefs.load(defaults).reviews["1:1"], clock)
    equal("확인한 뒤 새 실패가 없으면 확인함만 보인다", monitor.glance.text, "새로 볼 것이 없습니다, 확인함 1")
    runs = [runJSON(2, "success"), runJSON(1, "failure")]
    await cycle()
    equal("확인한 실패가 다시 성공해도 알린다", alerts, ["워크플로 다시 성공: orchard-api"])
    equal("성공했지만 배포하지 않은 실행을 구분한다", monitor.glance, .busy(failed: 0, running: 0, undeployed: 1, waiting: 0))
    await cycle()
    equal("끝난 실행의 잡은 한 번만 읽는다", FakeGitHub.count("/jobs"), 0)
    await cycle(after: 5)
    equal("간격이 되기 전에는 부르지 않는다", FakeGitHub.seen.count, 0)

    let checked = monitor.lastContact
    mode = .init(error: .notConnectedToInternet)
    await cycle()
    equal("네트워크가 끊기면 알린다", [monitor.trouble == .offline, monitor.glance == .lost, monitor.lastContact == checked], [true, true, true])
    check("앞에서 본 실행은 남겨 둔다", !monitor.items.isEmpty)
    mode = .init()
    await cycle(after: 6)
    equal("연결되면 곧바로 풀린다", [monitor.trouble == nil, monitor.isLost], [true, false])

    tokens = 0
    mode = .init(status: 401)
    await cycle()
    equal("401이면 먼저 토큰을 다시 읽는다", monitor.trouble, nil)
    await cycle(after: 5)
    equal("다시 읽은 토큰도 안 되면 알린다", [monitor.trouble == .unauthorized, monitor.glance == .lost, tokens == 1], [true, true, true])
    await cycle(after: 5)
    equal("그 뒤에는 자주 묻지 않는다", FakeGitHub.seen.count, 0)
    mode = .init()
    await cycle()
    equal("토큰이 살아나면 풀린다", monitor.trouble, nil)

    mode = .init(status: 403, headers: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "\(Int(clock.timeIntervalSince1970) + 600 + 900)"])
    await cycle()
    check("한도를 다 쓰면 멈춘다", { if case .limited = monitor.trouble { return true } else { return false } }())
    monitor.refreshNow()
    await cycle(after: 60)
    equal("눌러도 한도가 풀리기 전에는 부르지 않는다", FakeGitHub.seen.count, 0)
    mode = .init()
    await cycle(after: 900)
    equal("한도가 풀리면 다시 본다", monitor.trouble, nil)

    // 레포 하나나 API 하나만 안 되는 경우. 다른 답이 온다고 이 레포의 정보가 새것이 되지 않는다.
    deploy = "success"
    runs = [runJSON(10, "success")]
    await cycle()
    monitor.prefs.deployKeywords = "deploy"
    equal("배포까지 확인하면 모두 성공", monitor.glance, .good)
    broken = ("/orchard-api/actions/runs", 502)
    for _ in 0..<4 { await cycle(after: 300) }
    equal("실행 API만 안 되면 모두 성공이라고 하지 않는다", [monitor.glance], [.unsure(repos: 1, deploys: 0)])
    equal("어느 레포인지 알린다", [monitor.trouble == nil ? [] : ["문제"], monitor.unsureRepos], [[], ["orchard-api"]])
    broken = nil
    await cycle()
    equal("다시 답이 오면 풀린다", monitor.glance, .good)
    broken = ("/orchard-api/actions/runs", 403)
    await cycle()
    equal("성공 뒤 처음 거부되면 바로 모두 성공이라고 하지 않는다", [monitor.glance], [.unsure(repos: 1, deploys: 0)])
    broken = nil
    await cycle()
    sso = "partial-results"
    await cycle()
    equal("SSO로 일부 레포만 받으면 모두 성공이라고 하지 않는다", [monitor.glance], [.unsure(repos: 0, deploys: 0, partial: true)])
    await cycle()
    equal("레포 목록이 304여도 일부만 받았다는 것을 기억한다",
          [monitor.glance == .unsure(repos: 0, deploys: 0, partial: true) ? 1 : 0, FakeGitHub.count("/orgs/")], [1, 1])
    sso = nil
    await cycle()
    equal("레포 목록을 다시 다 받으면 풀린다", monitor.glance, .good)

    alerts = []
    runs = [runJSON(11, "failure")]
    await cycle()
    broken = ("/orchard-api/actions/runs", 404)
    await cycle(after: 60)
    equal("404가 한 번 왔다고 실패를 지우지 않고, 확인하지 못한 레포로 센다",
          monitor.glance, .busy(failed: 1, running: 0, undeployed: 0, waiting: 0, unsure: 1))
    broken = nil
    runs = [runJSON(12, "success")]
    await cycle()
    equal("그 뒤의 회복도 알린다", alerts, ["실패: orchard-api", "워크플로 다시 성공: orchard-api"])
    broken = ("/orchard-api/actions/runs", 502)
    await cycle()
    await cycle()
    broken = ("/orchard-api/actions/runs", 404)
    await cycle()
    equal("502 뒤의 404 한 번은 거부가 아니다", monitor.deniedRepos, ["secret-box"])
    for _ in 0..<3 { await cycle() }
    equal("계속 404면 볼 수 없는 레포로 본다", monitor.deniedRepos, ["orchard-api", "secret-box"])
    equal("보이던 레포가 안 보이면 모두 성공이라고 하지 않는다", monitor.glance, .unsure(repos: 1, deploys: 0))
    broken = nil
    alerts = []
    runs = [runJSON(13, "failure")]
    await cycle()
    equal("다시 보이면 그 사이의 실패를 알린다", alerts, ["실패: orchard-api"])

    broken = ("/jobs", 502)
    runs = [runJSON(14, "success")]
    await cycle()
    equal("배포 잡을 읽지 못하면 모두 성공이라고 하지 않는다", monitor.glance, .unsure(repos: 0, deploys: 1))
    broken = nil
    limit = 600
    await cycle()
    await cycle()
    equal("한도가 적게 남아도 지금 상태의 배포는 확인한다", monitor.glance, .good)
    limit = 200
    await cycle(after: 1200)
    await cycle(after: 5)
    check("한도가 5% 아래면 멈추고 알린다", { if case .limited = monitor.trouble { return FakeGitHub.seen.isEmpty } else { return false } }())
    limit = 5000
    await cycle(after: 1900)
    monitor.prefs.deployKeywords = ""
    runs = [runJSON(15, "success")]
    await cycle()
    equal("배포 판정을 끄면 잡을 읽지 않는다", [FakeGitHub.count("/jobs"), monitor.glance == .good ? 1 : 0], [0, 1])
    monitor.prefs.deployKeywords = "deploy"

    // 묶음이 화면에 보이는 100개보다 많은 경우.
    runs = (200..<330).map { runJSON($0, "success", branch: "topic-\($0)") }
    deploy = "success"
    for _ in 0..<5 { await cycle(after: 5) }
    await cycle()
    for _ in 0..<5 { await cycle(after: 5) }
    equal("화면에 다 보이지 않아도 지금 상태의 배포를 모두 확인한다", [monitor.glance], [.good])

    func conclusions(_ run: Run) -> [String?] {
        if case let .loaded(jobs) = monitor.details[.init(run)] { return jobs.map(\.conclusion) } else { return [] }
    }
    // 펼쳐 둔 실행을 GitHub에서 다시 돌린 경우.
    monitor.isListVisible = true
    deploy = "failure"
    runs = [runJSON(15, "failure")]
    await cycle()
    let first = monitor.items[0].run
    monitor.toggle(first)
    await cycle(after: 20)
    deploy = "success"
    runs = [runJSON(15, "success", attempt: 2)]
    await cycle()
    let again = monitor.items[0].run
    equal("다시 돌린 실행에는 새 시도의 잡을 보인다", ["\(again.attempt)"] + conclusions(again), ["2", "success"])
    // 도는 실행이 있는 레포의 실행 API만 안 되는 경우.
    runs = [runJSON(331, nil)]
    await cycle()
    broken = ("/orchard-api/actions/runs", 502)
    for _ in 0..<4 { await cycle(after: 60) }
    equal("도는 중이 낡았으면 확인하지 못했다고 함께 알린다", monitor.glance, .busy(failed: 0, running: 1, undeployed: 0, waiting: 0, unsure: 1))
    broken = ("/actions/runs", 502)
    for _ in 0..<4 { await cycle(after: 1200) }
    equal("모든 레포를 새로 확인하지 못하면 끊긴 것으로 본다", monitor.glance, .lost)
    broken = nil
    await cycle()
    // 도는 중에 읽은 잡은 끝난 뒤에 다시 읽는다.
    monitor.toggle(monitor.items[0].run)
    await cycle(after: 20)
    runs = [runJSON(331, "failure")]
    deploy = "failure"
    await cycle()
    equal("끝난 실행의 잡을 다시 읽는다", conclusions(monitor.items[0].run), ["failure"])
    monitor.isListVisible = false

    tokens = 0
    broken = ("/repos", 401)
    for _ in 0..<10 { await cycle(after: 10) }
    equal("/user만 되고 나머지가 401이어도 토큰을 되풀이해 읽지 않는다", [tokens, monitor.trouble == .unauthorized ? 1 : 0], [1, 1])
    broken = nil
    await cycle()

    // 서버가 정상인데 레포가 조용해져 간격이 늘어나는 동안.
    pushed = iso(clock - 5 * 86_400)
    runs = [runJSON(335, "success", at: clock - 86_400 + 1200)]
    deploy = "success"
    await cycle()
    var glances: Set<String> = []
    for _ in 0..<120 {
        await cycle(after: 30)
        glances.insert(monitor.glance.text)
    }
    equal("조용해진 레포를 확인하지 못했다고 하지 않는다", glances, ["모두 성공했습니다"])
    pushed = "2027-01-05T00:00:00Z"

    alerts = []
    monitor.prefs.quiet = QuietHours(enabled: true, start: 0, end: 1440)  // 시계가 하루 중 언제여도 걸리게 한다
    runs = [runJSON(341, "failure")]
    await cycle()
    equal("알림을 끄는 시간대에는 보내지 않는다", alerts, [])
    monitor.prefs.quiet.enabled = false
    monitor.prefs.mineOnly = true
    runs = [runJSON(342, "failure").replacingOccurrences(of: #""login":"dana""#, with: #""login":"noah""#)]
    await cycle()
    equal("내 실행만 볼 때는 남의 실패를 알리지 않는다", alerts, [])
    monitor.prefs.mineOnly = false
    let hidden = monitor.items[0].run
    monitor.prefs.hide(hidden)
    runs = [runJSON(343, "failure", at: clock)]
    await cycle()
    equal("숨긴 줄기의 새 실패는 알리지 않는다", alerts, [])
    equal("숨긴 실패만 남으면 성공으로 표시하지 않는다", monitor.glance.badge.mark, .hidden)
    equal("설정에 숨긴 줄기가 남는다", Prefs.load(defaults).hidden.count, 1)
    monitor.prefs.restore(Status.Line(hidden))
    await cycle()
    equal("복원해도 기존 실패를 알리지 않는다", alerts, [])
    equal("복원하면 실패 수에 다시 들어간다", monitor.glance.badge.count, 1)
    runs = [runJSON(344, "failure", at: clock)]
    await cycle()
    equal("복원 뒤 새 실패는 알린다", alerts, ["실패: orchard-api"])
    let expiry = monitor.items[0].run.updatedAt + Double(monitor.prefs.windowDays) * 86_400
    clock = expiry
    equal("조회 기간 경계의 실행은 남는다", monitor.items.count, 1)
    clock += 1
    equal("응답이 없어도 기간을 지난 실행은 빠진다", monitor.items.count, 0)
    clock -= 2
    equal("시계를 되돌리면 실행을 다시 계산한다", monitor.items.count, 1)
    check("저장된 설정에 토큰이 없다", !"\(defaults.dictionaryRepresentation())".contains("secret-token"))
}

/// 같은 자료로 30분 동안 확인한 시각을 모두 비교한다. 실제 네트워크와 시계는 쓰지 않는다.
@MainActor
func cadenceTests() async {
    let (defaults, clean) = scratchDefaults("cadence")
    defer { clean() }
    var clock = t0
    var prefs = Prefs(account: "demo", owner: "sample")
    prefs.deployKeywords = ""
    prefs.watchReleases = false
    prefs.save(defaults)
    let monitor = fakeMonitor(defaults, now: { clock })
    var sent: [String: [Int]] = [:], notices: [Int] = []
    monitor.onAlert = { _ in notices.append(Int(clock.timeIntervalSince(t0))) }
    let active = runJSON(1, nil, repo: "hot", branch: "active", at: t0)
    let warm = runJSON(2, "success", repo: "warm", at: t0 - 3600)
    let cold = runJSON(3, "success", repo: "cold", at: t0 - 172800)
    for second in stride(from: 0, through: 1800, by: 5) {
        clock = t0 + Double(second)
        let transition = runJSON(second < 20 ? 4 : second < 40 ? 5 : 6, second == 20 ? "failure" : "success",
                                 repo: "hot", at: clock)
        FakeGitHub.reset { request in
            let path = request.url!.path
            if path == "/user" { return .init(body: #"{"login":"demo"}"#) }
            if path.hasSuffix("/repos") {
                return .init(body: #"[{"name":"hot"},{"name":"warm"},{"name":"cold"},{"name":"idle"}]"#)
            }
            let rows = path.contains("/hot/") ? active + "," + transition :
                path.contains("/warm/") ? warm : path.contains("/cold/") ? cold : ""
            return .init(body: #"{"workflow_runs":[\#(rows)]}"#)
        }
        await monitor.cycle()
        await monitor.delivery?.value
        for request in FakeGitHub.seen {
            guard let url = request.url, url.path.hasSuffix("/actions/runs") else { continue }
            sent[url.pathComponents[3], default: []].append(second)
        }
    }
    for (name, interval) in [("hot", 20), ("warm", 120), ("cold", 600), ("idle", 1800)] {
        equal("\(name) 레포의 30분간 요청 시각과 횟수를 유지한다", sent[name], Array(stride(from: 0, through: 1800, by: interval)))
    }
    equal("실패와 회복을 읽은 순환에서 바로 알린다", notices, [20, 40])
}
