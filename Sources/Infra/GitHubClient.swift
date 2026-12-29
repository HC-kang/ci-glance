import Foundation

enum APIError: Error, Equatable {
    case offline
    case unauthorized
    case sso(URL?)
    case limited(until: Date)
    case denied
    case server(Int)
    case badData
    case cancelled

    /// 연결이나 토큰이 아니라 그 레포나 실행 하나만 읽지 못한 것인가.
    var isLocal: Bool {
        switch self {
        case .denied, .server, .badData: return true
        default: return false
        }
    }
}

/// GitHub API를 읽기만 한다. 이 파일 밖에서는 요청을 만들지 않는다(`scripts/check-read-only.sh`가 막는다).
/// `gh`가 주는 토큰에는 쓰기 권한이 있으므로 GET이 아닌 요청은 보낼 길을 두지 않는다.
actor GitHubClient {
    struct Page<T> {
        var value: T
        var etag: String?
        /// SSO 승인을 받지 않아 결과에서 빠진 조직이 있는가.
        var partial: Bool

        func map<U>(_ change: (T) -> U) -> Page<U> { Page<U>(value: change(value), etag: etag, partial: partial) }
    }

    /// GitHub이 한 쪽에 주는 가장 큰 수. 이보다 적게 오면 끝 쪽이다.
    static let pageSize = 100

    struct Usage: Equatable {
        /// 지난 1시간에 보낸 요청 수와, 그중 한도를 쓴 수(304가 아닌 응답).
        var sent = 0, counted = 0
        var rate: RateReading?
    }

    static let host = "api.github.com"
    fileprivate static let userAgent = "ci-glance"

    private let token: String
    private let session: URLSession
    private var calls: [(at: Date, counted: Bool)] = []
    /// 한도 통은 API 종류마다 다를 수 있다. 실제로 `orgs/…/repos`와 `repos/…/actions`의 남은 수가 달랐다.
    private var rates: [String: RateReading] = [:]

    init(token: String, session: URLSession = GitHubClient.makeSession()) {
        self.token = token
        self.session = session
    }

    /// 응답을 디스크에 남기지 않는다.
    static func makeSession(protocols: [AnyClass]? = nil) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 60
        if let protocols { config.protocolClasses = protocols }
        return URLSession(configuration: config, delegate: RedirectGuard(), delegateQueue: nil)
    }

    func login() async throws -> String { try await page("/user", as: Account.self)!.value.login }

    func orgs() async throws -> Page<[String]> {
        var names: [String] = [], seen = Set<String>()
        var number = 1, partial = false
        while true {
            let result = try await page("/user/orgs", query: ["per_page": "\(Self.pageSize)", "page": "\(number)"], as: [Account].self)!
            let previous = names.count
            for account in result.value where seen.insert(account.login).inserted { names.append(account.login) }
            partial = partial || result.partial
            if result.value.count < Self.pageSize || previous == names.count { break }
            number += 1
        }
        return Page(value: names, etag: nil, partial: partial)
    }

    /// nil이면 바뀐 것이 없다(304).
    func repos(owner: String, isUser: Bool, page number: Int, etag: String?) async throws -> Page<[Repo]>? {
        // push한 순서로 받으면 쪽을 넘기는 사이에 순서가 바뀌어 빠지는 레포가 생긴다.
        var query = ["per_page": "\(Self.pageSize)", "sort": "full_name", "page": "\(number)"]
        if isUser { query["affiliation"] = "owner" }
        return try await page(isUser ? "/user/repos" : "/orgs/\(owner)/repos", query: query, etag: etag, as: [Repo].self)
    }

    func runs(owner: String, repo: String, etag: String?) async throws -> Page<[Run]>? {
        try await page("/repos/\(owner)/\(repo)/actions/runs",
                       query: ["per_page": "\(Self.pageSize)", "exclude_pull_requests": "true"], etag: etag, as: RunPage.self)
            .map { $0.map(\.workflowRuns) }
    }

    /// 배포 잡이 둘째 쪽 뒤에 있을 수 있어 끝 쪽까지 읽는다. 중간에 실패하면 던져서 배포를 확인하지 못한 것으로 둔다.
    func jobs(owner: String, repo: String, run: Int) async throws -> [Job] {
        var all: [Job] = []
        // ponytail: 20쪽(잡 2000개)에서 멈춘다. 그보다 큰 실행은 배포를 확인하지 못한 것으로 둔다.
        for number in 1...20 {
            let page = try await page("/repos/\(owner)/\(repo)/actions/runs/\(run)/jobs",
                                      query: ["per_page": "\(Self.pageSize)", "page": "\(number)"], as: JobPage.self)!.value
            all += page.jobs
            if page.jobs.count < Self.pageSize || all.count >= (page.total ?? all.count) { return all }
        }
        throw APIError.badData
    }

    // ponytail: 환경은 한 쪽(100개)만 읽는다. PR마다 환경을 만드는 레포에서 운영 환경이 밀리면 다음 쪽도 읽는다.
    func environments(owner: String, repo: String, etag: String?) async throws -> Page<[String]>? {
        try await page("/repos/\(owner)/\(repo)/environments", query: ["per_page": "\(Self.pageSize)"], etag: etag, as: EnvironmentPage.self)
            .map { $0.map { $0.environments.map(\.name) } }
    }

    /// 새것부터 온다.
    func deployments(owner: String, repo: String, environment: String, etag: String?) async throws -> Page<[Deployment]>? {
        try await page("/repos/\(owner)/\(repo)/deployments", query: ["environment": environment, "per_page": "30"],
                       etag: etag, as: [Deployment].self)
    }

    /// 환경을 가리지 않은 최근 배포 100개. 새것부터 온다.
    func deployments(owner: String, repo: String, etag: String?) async throws -> Page<[Deployment]>? {
        try await page("/repos/\(owner)/\(repo)/deployments", query: ["per_page": "\(Self.pageSize)"], etag: etag, as: [Deployment].self)
    }

    /// 배포의 지금 상태. 아직 상태가 없으면 nil이다.
    func deploymentStatus(owner: String, repo: String, id: Int) async throws -> DeploymentStatus? {
        try await page("/repos/\(owner)/\(repo)/deployments/\(id)/statuses", query: ["per_page": "1"],
                       as: [DeploymentStatus].self)!.value.first
    }

    /// 다시 돌리면 잡의 번호가 바뀌지만 옛 번호로도 읽을 수 있다.
    func job(owner: String, repo: String, id: Int) async throws -> Job {
        try await page("/repos/\(owner)/\(repo)/actions/jobs/\(id)", as: Job.self)!.value
    }

    func compare(owner: String, repo: String, base: String, head: String, etag: String?) async throws -> Page<Comparison>? {
        try await page("/repos/\(owner)/\(repo)/compare/\(base)...\(head)", etag: etag, as: Comparison.self)
    }

    func log(owner: String, repo: String, job: Job, step: Job.Step?) async throws -> String {
        let (data, _) = try await get("/repos/\(owner)/\(repo)/actions/jobs/\(job.id)/logs")
        // ponytail: 로그를 통째로 받아 뒤쪽 4 MB만 본다. 더 큰 로그가 흔하면 Range 요청으로 바꾼다.
        return JobLog.tail(String(decoding: data.suffix(4_000_000), as: UTF8.self),
                           from: step?.startedAt, to: step?.completedAt)
    }

    func usage(now: Date) -> Usage {
        calls.removeAll { now.timeIntervalSince($0.at) >= 3600 }
        return Usage(sent: calls.count, counted: calls.lazy.filter(\.counted).count, rate: rate(now: now))
    }

    // 각 요청 앞에서는 한도만 본다. 지난 한 시간의 요청 수는 화면을 갱신할 때만 센다.
    func rate(now: Date) -> RateReading? {
        rates.values.lazy.filter { $0.reset > now }.min { $0.remaining * $1.limit < $1.remaining * $0.limit }
    }

    // MARK: - 요청

    static func request(_ path: String, query: [String: String] = [:], etag: String? = nil, token: String) -> URLRequest {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = host
        parts.path = path
        if !query.isEmpty {
            parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        var request = URLRequest(url: parts.url!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        return request
    }

    private func page<T: Decodable>(_ path: String, query: [String: String] = [:], etag: String? = nil,
                                    as type: T.Type) async throws -> Page<T>? {
        let (data, response) = try await get(path, query: query, etag: etag)
        if response.statusCode == 304 { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = Self.date(text) else { throw APIError.badData }
            return date
        }
        guard let value = autoreleasepool(invoking: { try? decoder.decode(type, from: data) }) else { throw APIError.badData }
        return Page(value: value, etag: response.value(forHTTPHeaderField: "ETag"),
                    partial: response.value(forHTTPHeaderField: "X-GitHub-SSO")?.hasPrefix("partial-results") == true)
    }

    private func get(_ path: String, query: [String: String] = [:], etag: String? = nil) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await Self.send(Self.request(path, query: query, etag: etag, token: token), session)
        let now = Date()
        calls.append((now, response.statusCode != 304))
        if let rate = Self.rate(response) { rates[path.split(separator: "/").first.map(String.init) ?? ""] = rate }
        if let error = Self.failure(status: response.statusCode, headers: response.value(forHTTPHeaderField:),
                                    body: data, now: now) { throw error }
        // 304를 청하지 않았는데 304가 오면 읽을 값이 없다.
        if response.statusCode == 304, etag == nil { throw APIError.badData }
        return (data, response)
    }

    fileprivate static func send(_ request: URLRequest, _ session: URLSession) async throws -> (Data, HTTPURLResponse) {
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw APIError.cancelled }
            throw APIError.offline
        }
        guard let response = response as? HTTPURLResponse else { throw APIError.badData }
        return (data, response)
    }

    private static let seconds = Date.ISO8601FormatStyle()
    private static let fractions = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    static func date(_ text: String) -> Date? {
        (try? seconds.parse(text)) ?? (try? fractions.parse(text))
    }

    private static func rate(_ response: HTTPURLResponse) -> RateReading? {
        func number(_ name: String) -> Int? { response.value(forHTTPHeaderField: name).flatMap(Int.init) }
        guard let limit = number("X-RateLimit-Limit"), let remaining = number("X-RateLimit-Remaining"),
              let reset = number("X-RateLimit-Reset") else { return nil }
        return RateReading(limit: limit, remaining: remaining, reset: Date(timeIntervalSince1970: TimeInterval(reset)))
    }

    static func failure(status: Int, headers: (String) -> String?, body: Data, now: Date) -> APIError? {
        switch status {
        case 200..<300, 304: return nil
        case 401: return .unauthorized
        case 403, 429:
            if let sso = headers("X-GitHub-SSO"), sso.hasPrefix("required") {
                return .sso(sso.components(separatedBy: "url=").last.flatMap(GitHubLink.url))
            }
            if let wait = headers("Retry-After").flatMap(TimeInterval.init) {
                return .limited(until: now.addingTimeInterval(max(1, wait)))
            }
            if headers("X-RateLimit-Remaining") == "0", let reset = headers("X-RateLimit-Reset").flatMap(TimeInterval.init) {
                return .limited(until: max(now.addingTimeInterval(1), Date(timeIntervalSince1970: reset)))
            }
            if status == 429 || String(decoding: body.prefix(2000), as: UTF8.self).contains("secondary rate limit") {
                return .limited(until: now.addingTimeInterval(60))
            }
            return .denied
        case 404, 410, 451: return .denied
        default: return .server(status)
        }
    }
}

/// 로그 주소는 다른 호스트로 넘어간다. 그 호스트에 토큰을 보내면 안 된다.
final class RedirectGuard: NSObject, URLSessionTaskDelegate {
    static func follow(_ request: URLRequest, from original: URLRequest?) -> URLRequest? {
        guard let url = request.url, url.scheme == "https" else { return nil }
        var next = request
        let same = url.host == GitHubClient.host
        next.setValue(same ? original?.value(forHTTPHeaderField: "Authorization") : nil, forHTTPHeaderField: "Authorization")
        return next
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(Self.follow(request, from: task.originalRequest))
    }
}

/// 누구나 볼 수 있는 자료를 토큰 없이 받는다. GET만 한다.
enum PublicFeed {
    static let session = GitHubClient.makeSession()

    /// `hosts`의 https 주소에만 요청한다.
    static func fetch(_ url: URL, hosts: [String], session: URLSession = session) async throws -> Data {
        guard url.scheme == "https", hosts.contains(url.host ?? "") else { throw APIError.denied }
        var request = URLRequest(url: url)
        request.setValue(GitHubClient.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await GitHubClient.send(request, session)
        if let error = GitHubClient.failure(status: response.statusCode, headers: response.value(forHTTPHeaderField:),
                                            body: data, now: Date()) { throw error }
        return data
    }
}

/// 앱의 새 판을 찾고 받는다.
enum ReleaseFeed {
    static let repo = "HC-kang/ci-glance"
    static let page = URL(string: "https://github.com/\(repo)/releases/latest")!

    struct Release: Decodable, Equatable {
        struct Asset: Decodable, Equatable {
            var name: String
            var url: URL
            enum CodingKeys: String, CodingKey { case name, url = "browser_download_url" }
        }
        var tag: String
        var notes: String
        var assets: [Asset]
        enum CodingKeys: String, CodingKey { case tag = "tag_name", notes = "body", assets }

        var version: String { tag.hasPrefix("v") ? String(tag.dropFirst()) : tag }
        /// 바뀐 것을 적은 쪽.
        var page: URL? { GitHubLink.url("https://github.com/\(ReleaseFeed.repo)/releases/tag/\(tag)") }
        func asset(_ name: String) -> URL? { assets.first { $0.name == name }?.url }
    }

    static func latest() async throws -> Release {
        let data = try await fetch(URL(string: "https://\(GitHubClient.host)/repos/\(repo)/releases/latest")!)
        guard let release = try? JSONDecoder().decode(Release.self, from: data) else { throw APIError.badData }
        return release
    }

    /// 릴리스 파일은 github.com에서 파일 호스트로 넘어간다. 토큰을 보내지 않으므로 넘어가도 된다.
    static func fetch(_ url: URL) async throws -> Data {
        try await PublicFeed.fetch(url, hosts: [GitHubClient.host, "github.com"])
    }
}

/// GitHub의 상태 페이지. API와 다른 호스트라 호출 한도를 쓰지 않는다.
enum StatusFeed {
    static let host = "www.githubstatus.com"
    private struct Page: Decodable { var incidents: [Incident] }

    static func unresolved(session: URLSession = PublicFeed.session) async throws -> [Incident] {
        let data = try await PublicFeed.fetch(URL(string: "https://\(host)/api/v2/incidents/unresolved.json")!, hosts: [host], session: session)
        return try JSONDecoder().decode(Page.self, from: data).incidents
    }
}

/// 실행한 사람의 프로필 사진을 받는다.
enum AvatarFeed {
    static let host = "avatars.githubusercontent.com"

    /// 받은 주소가 사진 호스트의 https 주소일 때만 쓴다. 목록에 작게 보이므로 40px로 받는다.
    static func url(_ text: String) -> URL? {
        guard var parts = URLComponents(string: text), parts.scheme == "https", parts.host == host else { return nil }
        parts.queryItems = (parts.queryItems ?? []).filter { $0.name != "s" } + [URLQueryItem(name: "s", value: "40")]
        return parts.url
    }

    static func fetch(_ url: URL) async -> Data? {
        guard let data = try? await PublicFeed.fetch(url, hosts: [host]), data.count < 200_000 else { return nil }
        return data
    }
}
