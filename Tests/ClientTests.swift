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
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    static func client(_ token: String = "secret-token") -> GitHubClient {
        GitHubClient(token: token, session: GitHubClient.makeSession(protocols: [FakeGitHub.self]))
    }
}

func runJSON(_ number: Int, _ conclusion: String?, repo: String = "orchard-api", branch: String = "develop", at date: Date = Date(),
             head: String? = nil) -> String {
    let time = ISO8601DateFormatter().string(from: date)
    return """
    {"id":\(number),"run_attempt":1,"run_number":\(number),"workflow_id":7,"name":"배포","display_title":"제목","head_branch":"\(branch)",
     "event":"push","status":"\(conclusion == nil ? "in_progress" : "completed")","conclusion":\(conclusion.map { "\"\($0)\"" } ?? "null"),
     "created_at":"\(time)","run_started_at":"\(time)","updated_at":"\(time)","actor":{"login":"dana"},"triggering_actor":null,
     "html_url":"https://github.com/maple-works/\(repo)/actions/runs/\(number)",
     "repository":{"name":"\(repo)","full_name":"maple-works/\(repo)"},"head_repository":{"name":"\(repo)","full_name":"\(head ?? "maple-works/\(repo)")"}}
    """
}

func clientTests() async {
    print("GitHub 읽기")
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
    equal("앱이 쓰는 API를 모두 불렀다", FakeGitHub.seen.count, 7)
    check("모든 요청이 본문 없는 GET이고 api.github.com으로만 간다", FakeGitHub.seen.allSatisfy {
        $0.httpMethod == "GET" && $0.httpBody == nil && $0.httpBodyStream == nil && $0.url?.host == "api.github.com" && $0.url?.scheme == "https"
    })
    check("토큰을 주소에 넣지 않는다", FakeGitHub.seen.allSatisfy { !$0.url!.absoluteString.contains("secret-token") })
    equal("조건부 요청에는 ETag를 보낸다", FakeGitHub.seen[3].value(forHTTPHeaderField: "If-None-Match"), "W/\"a\"")
    equal("실행을 읽는다", page?.value.map(\.branch), ["develop", "noah:main"])
    let usage = await client.usage(now: Date())
    equal("여러 한도 통 중 가장 적게 남은 것을 본다", usage.rate?.remaining, 1200)

    FakeGitHub.reset { _ in .init(status: 304) }
    var unchanged = false
    do { unchanged = try await client.runs(owner: "maple-works", repo: "orchard-api", etag: "W/\"a\"") == nil } catch {}
    check("304는 바뀐 것이 없다는 뜻이다", unchanged)
    let after = await client.usage(now: Date())
    equal("304는 한도를 쓴 수에 넣지 않는다", [after.sent, after.counted], [8, 7])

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
    let defaults = UserDefaults(suiteName: "ci-glance-tests-\(UUID().uuidString)")!
    var clock = Date()
    var tokens = 0, runs = [runJSON(1, "success")], mode = FakeGitHub.Reply(), alerts: [String] = []
    func serve() {
        let body = "{\"workflow_runs\":[\(runs.joined(separator: ","))]}", mode = mode
        FakeGitHub.reset { request in
            if mode.status != 200 || mode.error != nil { return mode }
            let path = request.url!.path
            if path == "/user" { return .init(body: #"{"login":"dana"}"#) }
            if path.hasSuffix("/repos") {
                return .init(body: #"[{"name":"orchard-api","pushed_at":"2027-01-05T00:00:00Z"},{"name":"secret-box"},{"name":"attic","archived":true}]"#)
            }
            if path.contains("secret-box") { return .init(status: 403) }
            if path.hasSuffix("/jobs") {
                return .init(body: #"{"jobs":[{"id":1,"name":"deploy","status":"completed","conclusion":"skipped"}]}"#)
            }
            let tag = "\"\(body.hashValue)\""
            return request.value(forHTTPHeaderField: "If-None-Match") == tag ? .init(status: 304) : .init(headers: ["ETag": tag], body: body)
        }
    }
    let monitor = Monitor(defaults: defaults, now: { clock }, token: { _ in tokens += 1; return "secret-token" }, makeClient: FakeGitHub.client)
    monitor.onAlert = { alerts += $0.map(\.title) }
    equal("고르기 전에는 연결하지 않는다", monitor.glance, .setup)
    monitor.prefs = Prefs(account: "dana", owner: "maple-works")
    monitor.stop()
    func cycle(after seconds: TimeInterval = 600) async { clock += seconds; serve(); await monitor.cycle() }

    runs = [runJSON(1, "failure")]
    await cycle(after: 0)
    equal("실패 하나를 보인다", monitor.glance, .busy(failed: 1, running: 0, undeployed: 0, waiting: 0))
    equal("이미 있던 실패로는 알리지 않는다", alerts, [])
    equal("보관된 레포는 빼고, 권한 없는 레포는 따로 알린다", [monitor.repoNames, monitor.deniedRepos], [["orchard-api", "secret-box"], ["secret-box"]])

    runs = [runJSON(2, "success"), runJSON(1, "failure")]
    await cycle()
    equal("다시 성공하면 알린다", alerts, ["다시 성공: orchard-api"])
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

    alerts = []
    monitor.prefs.quiet = QuietHours(enabled: true, start: 0, end: 1439)
    runs = [runJSON(3, "failure")]
    await cycle()
    equal("알림을 끄는 시간대에는 보내지 않는다", alerts, [])
    monitor.prefs.quiet.enabled = false
    monitor.prefs.mineOnly = true
    runs = [runJSON(4, "failure").replacingOccurrences(of: #""login":"dana""#, with: #""login":"noah""#)]
    await cycle()
    equal("내 실행만 볼 때는 남의 실패를 알리지 않는다", alerts, [])
    check("저장된 설정에 토큰이 없다", !"\(defaults.dictionaryRepresentation())".contains("secret-token"))
}
