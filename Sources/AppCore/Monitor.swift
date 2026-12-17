import Combine
import Foundation

/// 레포를 돌아가며 보고 화면과 알림에 쓸 상태를 모은다.
@MainActor
final class Monitor: ObservableObject {
    /// 사용자가 무엇을 해야 하는지가 서로 다른 연결 문제.
    enum Trouble: Equatable {
        case token(TokenError), unauthorized, sso(URL?), offline, limited(until: Date), server(Int), ownerDenied
    }

    struct Watched {
        var repo: Repo
        var runs: [Run] = []
        var etag: String?
        /// 마지막으로 시도한 시각과 성공한 시각.
        var triedAt: Date?
        var checkedAt: Date?
        var failures = 0
        var denied = false
    }

    enum JobsState: Equatable { case loading, loaded([Job]), failed }
    enum LogState: Equatable { case loading, text(String), failed(String) }

    @Published private(set) var watched: [String: Watched] = [:]
    @Published private(set) var trouble: Trouble?
    @Published private(set) var lastContact: Date?
    @Published private(set) var login = ""
    @Published private(set) var usage = GitHubClient.Usage()
    @Published private(set) var ssoPartial = false
    @Published private(set) var listLoaded = false
    @Published private(set) var details: [Int: JobsState] = [:]
    @Published private(set) var logs: [Int: LogState] = [:]
    @Published private(set) var expanded: Set<Int> = []
    /// 사용자가 누른 확인이 끝나지 않았는가.
    @Published private(set) var isChecking = false
    @Published var prefs: Prefs { didSet { if prefs != oldValue { prefsChanged(from: oldValue) } } }

    var onAlert: ([RunAlert]) -> Void = { _ in }
    /// 목록이 화면에 보일 때만 펼친 실행의 잡을 다시 읽는다.
    var isListVisible = false

    private let defaults: UserDefaults
    private let now: () -> Date
    private let token: (Prefs) async throws -> String
    private let makeClient: (String) -> GitHubClient
    private let isDemo: Bool

    private var client: GitHubClient?
    private var loop: Task<Void, Never>?
    private var generation = 0
    private var memory = AlertMemory()
    private var deployJobs: [Int: (attempt: Int, jobs: [Job])] = [:]
    private var deployFailures: [Int: Date] = [:]
    private var listTags: [Int: String] = [:]
    private var listPages: [Int: [Repo]] = [:]
    private var listTriedAt = Date.distantPast
    private var waitUntil = Date.distantPast
    private var networkFailures = 0
    private var tokenRetried = false

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init, demo: Bool = false,
         token: @escaping (Prefs) async throws -> String = Monitor.readToken,
         makeClient: @escaping (String) -> GitHubClient = { GitHubClient(token: $0) }) {
        self.defaults = defaults
        self.now = now
        self.token = token
        self.makeClient = makeClient
        isDemo = demo
        prefs = demo ? Prefs() : .load(defaults)
    }

    nonisolated static func readToken(_ prefs: Prefs) async throws -> String {
        switch prefs.method {
        case .gh: return try await GH.token(account: prefs.account, path: prefs.ghPath)
        case .pasted: return try Keychain.load()
        }
    }

    // MARK: - 화면이 읽는 값

    /// 지켜보는 레포의 실행. 거르기는 상태를 정한 뒤에 한다. 먼저 거르면 남이 고친 브랜치가 실패로 남는다.
    var items: [Status.Item] {
        let filter = RunFilter(branches: prefs.branches, mineOnly: prefs.mineOnly, login: login,
                               since: now().addingTimeInterval(-Double(prefs.windowDays) * 86_400))
        let runs = watched.values.filter(isPicked).flatMap(\.runs)
        var jobs: [Int: [Job]] = [:]
        for run in runs { if let known = deployJobs[run.id], known.attempt == run.attempt { jobs[run.id] = known.jobs } }
        return Status.items(runs, jobs: jobs, rule: prefs.deployRule)
            .filter { filter.accepts($0.run) }
    }

    var repoNames: [String] { watched.keys.sorted() }
    /// 여러 레포에서 쓰는 브랜치가 먼저 온다.
    var branchNames: [String] {
        var count: [String: Set<String>] = [:]
        for run in watched.values.flatMap(\.runs) { count[run.branch, default: []].insert(run.repo) }
        for branch in prefs.branches where count[branch] == nil { count[branch] = [] }
        return count.sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.map(\.key)
    }
    var deniedRepos: [String] { watched.filter { $0.value.denied && isPicked($0.value) }.keys.sorted() }
    var pickedCount: Int { watched.values.filter(isPicked).count }

    /// 지금 보이는 것을 새 정보로 믿으면 안 되는가.
    var isLost: Bool {
        switch trouble {
        case .token, .unauthorized, .sso, .ownerDenied: return true
        case .offline, .server, .limited: return lastContact.map { now().timeIntervalSince($0) > 60 } ?? true
        case nil: return lastContact.map { now().timeIntervalSince($0) > 300 } ?? false
        }
    }

    var isLoading: Bool {
        !listLoaded || watched.values.contains { isPicked($0) && $0.checkedAt == nil && !$0.denied }
    }

    var glance: Glance {
        Glance(summary: Status.Summary(items), configured: prefs.isConfigured, lost: isLost, loading: isLoading)
    }

    private func isPicked(_ state: Watched) -> Bool { prefs.repos.isEmpty || prefs.repos.contains(state.repo.name) }

    // MARK: - 돌리기

    func start() {
        guard !isDemo else { return }
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.cycle()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    func stop() { loop?.cancel() }

    /// 잠에서 깼을 때, 네트워크가 돌아왔을 때, 사용자가 눌렀을 때. 한도 때문에 멈춘 것은 풀지 않는다.
    func refreshNow() {
        guard !isDemo else { return }
        if case .limited = trouble, waitUntil > now() { return }
        waitUntil = .distantPast
        listTriedAt = .distantPast
        networkFailures = 0
        tokenRetried = false
        isChecking = true
        for name in watched.keys { watched[name]?.triedAt = nil }
        start()
    }

    private func reset() {
        generation += 1
        loop?.cancel()
        client = nil
        watched = [:]; details = [:]; logs = [:]; expanded = []
        deployJobs = [:]; deployFailures = [:]; listTags = [:]; listPages = [:]
        memory = AlertMemory()
        trouble = nil; lastContact = nil; login = ""; usage = .init()
        ssoPartial = false; listLoaded = false; tokenRetried = false
        listTriedAt = .distantPast; waitUntil = .distantPast; networkFailures = 0
    }

    /// 토큰을 새로 붙여 넣었을 때처럼 설정값은 같아도 처음부터 다시 연결한다.
    func reconnect() { reset(); start() }

    private func prefsChanged(from old: Prefs) {
        guard !isDemo else { return }
        prefs.save(defaults)
        if (old.method, old.account, old.ghPath, old.owner) != (prefs.method, prefs.account, prefs.ghPath, prefs.owner) {
            reconnect()
        } else if old.repos != prefs.repos {
            for (name, state) in watched where !isPicked(state) {
                watched[name] = Watched(repo: state.repo)
                memory.forget(repo: name)
            }
            start()
        }
    }

    func cycle() async {
        let generation = generation
        guard prefs.isConfigured, now() >= waitUntil else { isChecking = false; return }
        // 취소된 순환은 새 순환이 켠 표시를 끄면 안 된다.
        defer { if !Task.isCancelled, generation == self.generation { isChecking = false } }
        do {
            let client = try await connected()
            try await refreshList(client)
            try await refreshRuns(client)
            try await refreshDeploys(client)
            await refreshDetails(client)
            networkFailures = 0
            if trouble != nil { trouble = nil }
        } catch {
            guard generation == self.generation, !Task.isCancelled else { return }
            handle(error)
        }
        if let client, generation == self.generation {
            let fresh = await client.usage(now: now())
            if fresh != usage { usage = fresh }
        }
    }

    private func connected() async throws -> GitHubClient {
        if let client { return client }
        let generation = generation
        let fresh = makeClient(try await token(prefs))
        // 이름을 바꾼 계정이 있으므로 로그인은 GitHub에 묻는다.
        let name = try await fresh.login()
        try stillCurrent(generation)
        client = fresh
        login = name
        contact()
        return fresh
    }

    private func stillCurrent(_ generation: Int) throws {
        if Task.isCancelled || generation != self.generation { throw APIError.cancelled }
    }

    private func contact() { lastContact = now(); tokenRetried = false }

    private func handle(_ error: Error) {
        let time = now()
        // 다음 순환이 GitHub의 답을 실제로 받아야 문제가 풀린 것으로 본다.
        listTriedAt = .distantPast
        switch error {
        case let error as TokenError:
            trouble = .token(error)
            waitUntil = time.addingTimeInterval(60)
        case APIError.unauthorized:
            client = nil
            if tokenRetried {
                trouble = .unauthorized
                waitUntil = time.addingTimeInterval(300)
            } else {
                // `gh`가 토큰을 새로 받았을 수 있다. 다음 차례에 한 번 다시 읽는다.
                tokenRetried = true
            }
        case let APIError.sso(url):
            trouble = .sso(url)
            waitUntil = time.addingTimeInterval(300)
        case let APIError.limited(until):
            trouble = .limited(until: until)
            waitUntil = until
        case let APIError.server(code):
            networkFailures += 1
            trouble = .server(code)
            waitUntil = time.addingTimeInterval(Schedule.backoff(failures: networkFailures))
        case APIError.denied:
            trouble = .ownerDenied
            waitUntil = time.addingTimeInterval(300)
        case APIError.cancelled:
            break
        default:
            networkFailures += 1
            trouble = .offline
            waitUntil = time.addingTimeInterval(Schedule.backoff(failures: networkFailures))
        }
    }

    /// 한도가 거의 찼으면 응답 머리말이 풀린다고 한 때까지 멈춘다.
    private func slowdown(_ client: GitHubClient) async throws -> Double {
        let rate = await client.usage(now: now()).rate
        guard let factor = Schedule.slowdown(rate, now: now()) else {
            throw APIError.limited(until: rate?.reset ?? now().addingTimeInterval(60))
        }
        return factor
    }

    // MARK: - 레포 목록

    private func refreshList(_ client: GitHubClient) async throws {
        let generation = generation
        let factor = try await slowdown(client)
        guard now().timeIntervalSince(listTriedAt) >= Schedule.repoListInterval * factor else { return }
        listTriedAt = now()
        let isUser = prefs.owner.caseInsensitiveCompare(login) == .orderedSame
        var number = 1
        var partial = false
        while true {
            let page = try await client.repos(owner: prefs.owner, isUser: isUser, page: number, etag: listTags[number])
            try stillCurrent(generation)
            contact()
            if let page {
                listPages[number] = page.value
                listTags[number] = page.etag
                partial = partial || page.partial
                ssoPartial = partial
            }
            if (listPages[number]?.count ?? 0) < 100 { break }
            number += 1
        }
        listPages = listPages.filter { $0.key <= number }
        let repos = listPages.values.flatMap { $0 }.filter { $0.archived != true && $0.disabled != true }
        let names = Set(repos.map(\.name))
        for name in watched.keys where !names.contains(name) {
            watched[name] = nil
            memory.forget(repo: name)
        }
        for repo in repos where watched[repo.name]?.repo != repo {
            watched[repo.name, default: Watched(repo: repo)].repo = repo
        }
        listLoaded = true
    }

    // MARK: - 실행

    private func isDue(_ state: Watched, factor: Double) -> Bool {
        guard isPicked(state) else { return false }
        guard let tried = state.triedAt else { return true }
        let interval: TimeInterval
        if state.denied {
            interval = 3600
        } else if state.failures > 0 {
            interval = Schedule.backoff(failures: state.failures)
        } else {
            interval = Schedule.tier(pushedAt: state.repo.pushedAt, runs: state.runs, now: now()).rawValue
        }
        return now().timeIntervalSince(tried) >= interval * factor
    }

    private func refreshRuns(_ client: GitHubClient) async throws {
        let generation = generation
        let owner = prefs.owner
        let factor = try await slowdown(client)
        // 최근에 push된 레포를 먼저 본다.
        var queue = watched.values.filter { isDue($0, factor: factor) }
            .sorted { ($0.repo.pushedAt ?? .distantPast) > ($1.repo.pushedAt ?? .distantPast) }[...]
        try await withThrowingTaskGroup(of: (String, Result<GitHubClient.Page<[Run]>?, Error>).self) { group in
            func fetch(_ name: String, _ etag: String?) -> @Sendable () async -> (String, Result<GitHubClient.Page<[Run]>?, Error>) {
                {
                    do { return (name, .success(try await client.runs(owner: owner, repo: name, etag: etag))) }
                    catch { return (name, .failure(error)) }
                }
            }
            for state in queue.prefix(6) { group.addTask(operation: fetch(state.repo.name, state.etag)) }
            queue = queue.dropFirst(6)
            while let (name, result) = try await group.next() {
                try stillCurrent(generation)
                try apply(result, to: name)
                if let state = queue.popFirst() { group.addTask(operation: fetch(state.repo.name, state.etag)) }
            }
        }
    }

    private func apply(_ result: Result<GitHubClient.Page<[Run]>?, Error>, to name: String) throws {
        guard var state = watched[name] else { return }
        state.triedAt = now()
        switch result {
        case let .success(page):
            contact()
            state.checkedAt = now()
            state.failures = 0
            state.denied = false
            if let page {
                state.runs = page.value
                state.etag = page.etag
            }
            watched[name] = state
            if page != nil { announce(memory.observe(repo: name, runs: state.runs)) }
        case let .failure(error):
            switch error {
            case APIError.denied:
                // 이 레포만 볼 수 없다. 나머지는 계속 본다.
                contact()
                state.denied = true
                state.runs = []
                state.etag = nil
                watched[name] = state
                memory.forget(repo: name)
            case APIError.server, APIError.badData:
                state.failures += 1
                watched[name] = state
            default:
                // 답을 받지 못한 레포의 `triedAt`은 두어서 연결이 돌아오면 바로 다시 본다.
                throw error
            }
        }
    }

    private func announce(_ alerts: [RunAlert]) {
        let filter = RunFilter(branches: prefs.branches, mineOnly: prefs.mineOnly, login: login)
        let wanted = alerts.filter { filter.accepts($0.run) }
        guard prefs.notify, !wanted.isEmpty, !prefs.quiet.contains(now()) else { return }
        onAlert(wanted)
    }

    // MARK: - 배포 잡

    private func refreshDeploys(_ client: GitHubClient) async throws {
        let generation = generation
        let owner = prefs.owner
        let live = Set(watched.values.flatMap(\.runs).map(\.id))
        deployJobs = deployJobs.filter { live.contains($0.key) }
        let wanted = items.filter { item in
            item.run.conclusion == "success" && !item.run.isPullRequest
                && deployJobs[item.id]?.attempt != item.run.attempt
                && (deployFailures[item.id].map { now().timeIntervalSince($0) > 300 } ?? true)
        }
        .sorted { ($0.isCurrent ? 1 : 0, $0.run.startedAt) > ($1.isCurrent ? 1 : 0, $1.run.startedAt) }
        .prefix(30).map(\.run)
        guard !wanted.isEmpty, try await slowdown(client) <= 2 else { return }
        for start in stride(from: 0, to: wanted.count, by: 6) {
            try await withThrowingTaskGroup(of: (Run, Result<[Job], Error>).self) { group in
                for run in wanted[start..<min(start + 6, wanted.count)] {
                    group.addTask {
                        do { return (run, .success(try await client.jobs(owner: owner, repo: run.repo, run: run.id))) }
                        catch { return (run, .failure(error)) }
                    }
                }
                for try await (run, result) in group {
                    try stillCurrent(generation)
                    switch result {
                    case let .success(jobs):
                        contact()
                        deployJobs[run.id] = (run.attempt, jobs)
                        deployFailures[run.id] = nil
                    case .failure(APIError.denied), .failure(APIError.server), .failure(APIError.badData):
                        deployFailures[run.id] = now()
                    case let .failure(error):
                        throw error
                    }
                }
            }
            objectWillChange.send()
        }
    }

    // MARK: - 펼친 실행

    func toggle(_ run: Run) {
        if expanded.remove(run.id) != nil { return }
        expanded.insert(run.id)
        guard !isDemo else { return }
        if let known = deployJobs[run.id], known.attempt == run.attempt { details[run.id] = .loaded(known.jobs) }
        Task { if let client { await loadJobs(run, client) } else { details[run.id] = .failed } }
    }

    private func loadJobs(_ run: Run, _ client: GitHubClient) async {
        let generation = generation
        if details[run.id] == nil || details[run.id] == .failed { details[run.id] = .loading }
        let jobs = try? await client.jobs(owner: prefs.owner, repo: run.repo, run: run.id)
        guard generation == self.generation else { return }
        if let jobs { details[run.id] = .loaded(jobs) } else if details[run.id] == .loading { details[run.id] = .failed }
    }

    private var detailsTriedAt = Date.distantPast
    private func refreshDetails(_ client: GitHubClient) async {
        guard isListVisible, now().timeIntervalSince(detailsTriedAt) >= 15 else { return }
        detailsTriedAt = now()
        for run in watched.values.flatMap(\.runs) where expanded.contains(run.id) {
            guard case let .loaded(jobs) = details[run.id] else { continue }
            if !run.isCompleted || jobs.contains(where: { $0.status != "completed" }) { await loadJobs(run, client) }
        }
    }

    func toggleLog(_ run: Run, job: Job) {
        if logs[job.id] != nil { logs[job.id] = nil; return }
        guard !isDemo else { logs[job.id] = .text(Demo.log); return }
        logs[job.id] = .loading
        let generation = generation, owner = prefs.owner
        Task {
            let state: LogState
            do {
                guard let client else { throw APIError.offline }
                let text = try await client.log(owner: owner, repo: run.repo, job: job, step: job.failedSteps.first)
                state = text.isEmpty ? .failed("로그가 비어 있습니다.") : .text(text)
            } catch APIError.denied {
                state = .failed("로그가 없습니다. 보관 기간이 지났거나 아직 만들어지지 않았습니다.")
            } catch {
                state = .failed("로그를 받지 못했습니다. 잠시 뒤에 다시 열어 주세요.")
            }
            if generation == self.generation, logs[job.id] != nil { logs[job.id] = state }
        }
    }

    // MARK: - 설정 화면

    /// 고를 수 있는 조직. 첫 값은 로그인한 계정이다.
    func owners(_ prefs: Prefs) async throws -> (names: [String], partial: Bool) {
        let client = makeClient(try await token(prefs))
        let name = try await client.login()
        let orgs = try await client.orgs()
        return ([name] + orgs.value.sorted(), orgs.partial)
    }

    // MARK: - 지어낸 자료

    func show(_ demo: Demo) {
        watched = demo.watched
        deployJobs = demo.jobs.mapValues { (1, $0) }
        details = demo.jobs.mapValues { .loaded($0) }
        prefs = demo.prefs
        login = Demo.login
        lastContact = demo.lastContact
        trouble = demo.trouble
        usage = demo.usage
        listLoaded = true
        // 잡 보기도 한 화면에 보이게 실패한 실행을 펼쳐 둔다.
        guard demo.trouble == nil, let run = items.first(where: { $0.state == .failed })?.run else { return }
        expanded = [run.id]
        demo.jobs[run.id]?.filter { !$0.failedSteps.isEmpty }.forEach { logs[$0.id] = .text(Demo.log) }
    }
}
