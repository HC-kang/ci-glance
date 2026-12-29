import Combine
import Foundation

/// 레포를 돌아가며 보고 화면과 알림에 쓸 상태를 모은다.
@MainActor
final class Monitor: ObservableObject {
    /// 사용자가 무엇을 해야 하는지가 서로 다른 연결 문제.
    enum Trouble: Equatable {
        case token(TokenError), unauthorized, sso(URL?), offline, limited(until: Date), server(Int), ownerDenied

        init(_ error: Error) {
            switch error {
            case let error as TokenError: self = .token(error)
            case APIError.unauthorized: self = .unauthorized
            case let APIError.sso(url): self = .sso(url)
            case let APIError.limited(until): self = .limited(until: until)
            case let APIError.server(code): self = .server(code)
            case APIError.denied: self = .ownerDenied
            default: self = .offline
            }
        }
    }

    struct Watched {
        var repo: Repo
        private(set) var activity = Schedule.Activity([])
        var runs: [Run] = [] { didSet { activity = Schedule.Activity(runs) } }
        var etag: String?
        /// 마지막으로 시도한 시각과 성공한 시각.
        var triedAt: Date?
        var checkedAt: Date?
        /// 마지막으로 성공했을 때 정한 다음 확인까지의 초.
        var interval: TimeInterval = 0
        /// 이어진 5xx와, 이어진 403이나 404의 수.
        var failures = 0
        var denials = 0
        var denied: Bool { denials >= 3 }
    }

    enum JobsState: Equatable { case loading, loaded([Job]), failed }
    /// 다시 돌린 실행은 `id`가 같으므로 시도까지 함께 본다.
    /// 도는 중에 읽은 잡에는 나중에 생긴 잡이 없으므로, 끝난 뒤에 다시 읽게 끝났는지도 넣는다.
    struct RunKey: Hashable {
        var id: Int
        var attempt: Int
        var isCompleted: Bool
        init(_ run: Run) { (id, attempt, isCompleted) = (run.id, run.attempt, run.isCompleted) }
    }
    enum LogState: Equatable { case loading, text(String), failed(String) }

    @Published private(set) var watched: [String: Watched] = [:]
    @Published private(set) var trouble: Trouble?
    @Published private(set) var lastContact: Date?
    @Published private(set) var login = ""
    @Published private(set) var usage = GitHubClient.Usage()
    @Published private(set) var ssoPartial = false
    /// GitHub이 공지한, 아직 끝나지 않은 Actions 장애.
    @Published private(set) var incident: Incident?
    @Published private(set) var listLoaded = false
    @Published private(set) var details: [RunKey: JobsState] = [:]
    @Published private(set) var logs: [Int: LogState] = [:]
    @Published private(set) var expanded: Set<Int> = []
    /// 펼친 레포의 `Gap.id`.
    @Published var expandedGaps: Set<String> = []
    /// 사용자가 누른 확인이 끝나지 않았는가.
    @Published private(set) var isChecking = false
    @Published var prefs: Prefs { didSet { if prefs != oldValue { prefsChanged(from: oldValue) } } }

    var onAlert: ([RunAlert]) -> Void = { _ in }
    var onOverdue: ([Gap]) -> Void = { _ in }
    var onUpdate: (ReleaseFeed.Release) -> Void = { _ in }
    /// 지난 실행을 몇 개까지 보이는가. 목록을 닫으면 처음 값으로 돌아간다.
    @Published var historyLimit = RunList.historyLimit
    /// 앱의 새 판. `Updates.swift`가 다룬다.
    @Published var update: Update = .none
    var reviewedItems: [Status.Item] { items.filter(\.reviewed) }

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
    private var itemCache: (made: Date, expires: Date, items: [Status.Item])?
    private var needsJobCleanup = false
    private func runsChanged() {
        itemCache = nil
        needsJobCleanup = true
    }

    private var releases: [String: ReleaseState] = [:]
    private var gapCache: (gaps: [Gap], covered: Set<String>)?
    private var overdueMemory = OverdueMemory()

    private var deployJobs: [RunKey: [Job]] = [:]
    private var deployFailures: [RunKey: Date] = [:]
    private var listTags: [Int: String] = [:]
    private var listPages: [Int: [Repo]] = [:]
    private var listPartial: [Int: Bool] = [:]
    private var listTriedAt = Date.distantPast
    private var waitUntil = Date.distantPast
    private var networkFailures = 0
    private var tokenRetried = false
    private var incidentTriedAt = Date.distantPast
    /// 시험은 네트워크를 쓰지 않게 바꾼다.
    var fetchIncidents: () async throws -> [Incident] = { try await StatusFeed.unresolved() }
    /// 실패한 잡을 읽고 보내는 중인 알림. 시험이 기다린다.
    private(set) var delivery: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init, demo: Bool = false,
         token: @escaping (Prefs) async throws -> String = Monitor.readToken,
         makeClient: @escaping (String) -> GitHubClient = { GitHubClient(token: $0) }) {
        self.defaults = defaults
        self.now = now
        self.token = token
        self.makeClient = makeClient
        isDemo = demo
        prefs = demo ? Prefs() : .load(defaults)
        pruneReviews()
    }

    private func pruneReviews() {
        guard !prefs.reviews.isEmpty else { return }
        var updated = prefs
        updated.pruneReviews(at: now())
        if updated != prefs { prefs = updated }
    }

    func toggleReview(_ item: Status.Item) {
        // 화면을 그린 뒤 새 실행이 도착했으면 이전 줄의 동작을 새 시도에 적용하지 않는다.
        guard item.canReview, items.contains(item) else { return }
        prefs.reviews[item.run.reviewKey] = item.reviewed ? nil : now()
    }

    func toggleReview(_ gap: Gap) {
        guard gaps.contains(gap) else { return }
        prefs.reviews[gap.reviewKey] = gap.reviewed ? nil : now()
    }

    nonisolated static func readToken(_ prefs: Prefs) async throws -> String {
        switch prefs.method {
        case .gh: return try await GH.token(account: prefs.account, path: prefs.ghPath)
        case .pasted: return try Keychain.load()
        }
    }

    // MARK: - 화면이 읽는 값

    private var picked: [Watched] { watched.values.filter(isPicked) }

    /// 화면에서 고른 범위. 목록과 알림이 같이 쓴다.
    private func filter(since: Date = .distantPast) -> RunFilter {
        RunFilter(branches: prefs.branches, mineOnly: prefs.mineOnly, login: login, hidden: prefs.hiddenKeys, since: since)
    }

    private func judge(_ runs: [Run], reviews: [String: Date] = [:]) -> [Status.Item] {
        var jobs: [Int: [Job]] = [:]
        for run in runs { jobs[run.id] = deployJobs[RunKey(run)] }
        return Status.items(runs, jobs: jobs, rule: prefs.deployRule, reviews: reviews)
    }

    /// 지켜보는 레포의 실행. 거르기는 상태를 정한 뒤에 한다. 먼저 거르면 남이 고친 브랜치가 실패로 남는다.
    var items: [Status.Item] {
        let date = now()
        if let cache = itemCache, cache.made <= date, date <= cache.expires { return cache.items }
        let window = Double(prefs.windowDays) * 86_400
        let filter = filter(since: date.addingTimeInterval(-window))
        let runs = picked.flatMap(\.runs)
        let result = judge(runs, reviews: prefs.reviews).filter { filter.accepts($0.run) }.map(withEnvironments(runs))
        // 서버가 304를 돌려줘도 기간을 벗어난 실행은 다음 조회에서 빠져야 한다.
        let first = result.lazy.filter { $0.run.isCompleted }.map { $0.run.updatedAt }.min()
        itemCache = (date, first?.addingTimeInterval(window) ?? .distantFuture, result)
        return result
    }

    private struct Workflow: Hashable { var repo: String, id: Int }

    /// 배포 기록에서 찾은 환경의 이름. 자동으로 놓는 순서다.
    var environmentNames: [String] {
        guard prefs.watchReleases else { return [] }
        let production = Prefs.list(prefs.releaseEnvironments)
        return Set(picked.flatMap { releases[$0.repo.name]?.routes.values.flatMap { $0 } ?? [] })
            .map { DeployEnvironment($0, production: production) }.sorted().map(\.name)
    }

    var board: EnvironmentBoard { EnvironmentBoard(items, shown: Prefs.list(prefs.boardEnvironments)) }

    /// 브랜치와 짝지은 환경을 실행에 붙인다. 같은 레포에 배포 잡이 있는 워크플로가 따로 있으면, 없는 워크플로(검사, 분석)에는 붙이지 않는다.
    /// 배포 잡의 이름을 알 수 없는 레포에서는 브랜치만 보고 모두 붙인다.
    private func withEnvironments(_ runs: [Run]) -> (Status.Item) -> Status.Item {
        guard prefs.watchReleases else { return { $0 } }
        let rule = prefs.deployRule, production = Prefs.list(prefs.releaseEnvironments), releases = releases
        var deploys: [Workflow: Bool] = [:]
        if !rule.keywords.isEmpty {
            for run in runs where !run.isPullRequest {
                guard let jobs = deployJobs[RunKey(run)] else { continue }
                let workflow = Workflow(repo: run.repo, id: run.workflowID)
                deploys[workflow] = deploys[workflow] == true || !rule.deployJobs(jobs).isEmpty
            }
        }
        let named = Set(deploys.filter(\.value).keys.map(\.repo))
        return { item in
            var item = item
            let run = item.run
            guard !run.isPullRequest, !named.contains(run.repo) || deploys[Workflow(repo: run.repo, id: run.workflowID)] != false,
                  let names = releases[run.repo]?.routes[run.branch] else { return item }
            item.environments = names.map { DeployEnvironment($0, production: production) }.sorted()
            return item
        }
    }

    /// 확인한 실행도 남겨서 지난 실행의 잡을 읽는 범위가 바뀌지 않게 한다.
    var shownItems: [Status.Item] {
        RunList.visible(RunList.listed(items, covered: coveredBranches), limit: historyLimit)
    }

    // MARK: - 운영에 안 나간 변경

    /// 거르기 전의 것. 알림의 기억은 화면의 필터와 상관없이 이어져야 한다.
    private var allGaps: (gaps: [Gap], covered: Set<String>) {
        guard prefs.watchReleases else { return ([], []) }
        if let gapCache { return gapCache }
        let names = Prefs.list(prefs.releaseEnvironments), ignore = Prefs.list(prefs.releaseIgnore)
        var gaps: [Gap] = [], covered = Set<String>()
        for state in picked {
            let name = state.repo.name
            guard let release = releases[name] else { continue }
            gaps += release.gaps(repo: name, environments: names, ignore: ignore)
            if release.isJudged { for track in release.tracks.values where track.isJudged { covered.insert(RunList.coverKey(repo: name, branch: track.branch)) } }
        }
        for index in gaps.indices { gaps[index].reviewed = prefs.reviews[gaps[index].reviewKey] != nil }
        // 오래 기다린 것부터. 셀 수 없는 것은 끝에 둔다.
        func order(_ gap: Gap) -> Date { gap.diverged ? .distantFuture : gap.since ?? .distantFuture }
        gaps.sort { (order($0), $0.id) < (order($1), $1.id) }
        gapCache = (gaps, covered)
        return (gaps, covered)
    }

    var gaps: [Gap] {
        allGaps.gaps.filter(filter().accepts)
    }
    /// 운영 배포를 판정한 브랜치의 `RunList.coverKey`. 이 브랜치의 「배포 대기」는 레포 묶음이 대신한다.
    var coveredBranches: Set<String> { allGaps.covered }
    var reviewedGaps: [Gap] { gaps.filter(\.reviewed) }

    /// 브랜치의 끝 커밋이 운영에 안 나간 까닭이 되는 실행. 승인 대기, 도는 중, 실패, 배포를 건너뜀 순으로 하나만 고른다.
    /// 운영에 배포하던 워크플로를 알면 그 워크플로만 본다. 모르면 배포를 건너뛴 실행만 까닭으로 본다.
    /// 배포와 상관없는 워크플로의 실패를 까닭으로 잘못 보이지 않게 한다.
    func reason(_ gap: Gap) -> Status.Item? {
        let items = headItems(gap), skipped: [RunState] = [.deployPending, .undeployed]
        let source = releases[gap.repo]?.tracks[gap.environment].flatMap { track in track.deployed.flatMap { track.states[$0.key]?.source?.run } }
        let workflow = source.flatMap { id in watched[gap.repo]?.runs.first { $0.id == id }?.workflowID }
        let own = items.filter { $0.run.workflowID == workflow }
        for states in [[.waiting], [.running, .queued], [.failed], skipped] {
            if let item = own.first(where: { states.contains($0.state) }) { return item }
        }
        return items.first { skipped.contains($0.state) }
    }

    /// 목록의 기간과 필터에 걸리지 않게 레포의 실행에서 바로 찾는다. 같은 커밋을 다시 배포했으면 그 실행만 남는다.
    private func headItems(_ gap: Gap) -> [Status.Item] {
        judge((watched[gap.repo]?.runs ?? []).filter { $0.branch == gap.branch && !$0.isPullRequest }).filter { $0.isCurrent && $0.run.sha == gap.head }
    }

    func isOverdue(_ gap: Gap) -> Bool { gap.isOverdue(days: prefs.releaseDays, now: now()) }
    var overdueCount: Int { gaps.filter { !$0.reviewed && isOverdue($0) }.count }
    /// 배포해야 하지만 아직 정한 날이 지나지 않은 레포의 수.
    var freshCount: Int { fresh.count }
    /// 그중 새로 병합한 것이 있는 레포의 수. 일부에만 배포한 것은 병합이 아니다.
    var mergedCount: Int { fresh.filter { !$0.landings.isEmpty }.count }
    private var fresh: [Gap] { gaps.filter { !$0.reviewed && !$0.ignorable && !$0.diverged && !isOverdue($0) } }

    /// 운영 배포를 읽지 못한 레포. 앞서 읽은 것이 있으면 목록에는 남아 있다.
    var unsureReleases: [String] {
        guard prefs.watchReleases else { return [] }
        return picked.filter { !$0.denied && releases[$0.repo.name]?.failures ?? 0 >= 2 }.map(\.repo.name).sorted()
    }
    /// 운영 배포를 판정한 레포와, 운영 배포 기록이 없는 레포의 수.
    var releaseCounts: (judged: Int, none: Int) {
        let states = picked.compactMap { releases[$0.repo.name] }.filter { $0.environments != nil && $0.failures == 0 }
        let judged = states.filter(\.isJudged).count
        return (judged, states.count - judged)
    }

    // MARK: - 상태

    var repoNames: [String] { watched.keys.sorted() }
    /// 여러 레포에서 쓰는 브랜치가 먼저 온다.
    var branchNames: [String] {
        var count: [String: Set<String>] = [:]
        for run in watched.values.flatMap(\.runs) { count[run.branch, default: []].insert(run.repo) }
        for branch in prefs.branches where count[branch] == nil { count[branch] = [] }
        return count.sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.map(\.key)
    }
    var deniedRepos: [String] { picked.filter(\.denied).map(\.repo.name).sorted() }
    var pickedCount: Int { picked.count }

    /// 지금 보이는 것을 새 정보로 믿으면 안 되는가.
    var isLost: Bool {
        let picked = picked
        if !picked.isEmpty, picked.allSatisfy({ $0.denied || isUnsure($0) }) { return true }
        switch trouble {
        case .token, .unauthorized, .sso, .ownerDenied: return true
        case .offline, .server, .limited: return lastContact.map { now().timeIntervalSince($0) > 60 } ?? true
        case nil: return lastContact.map { now().timeIntervalSince($0) > 300 } ?? false
        }
    }

    var isLoading: Bool {
        !listLoaded || picked.contains { $0.checkedAt == nil && $0.failures + $0.denials == 0 }
    }

    /// 다시 볼 때가 한참 지났는데 새로 확인하지 못한 레포. 다른 레포의 답이 와도 이 레포의 정보는 낡았다.
    var unsureRepos: [String] { watched.filter { isUnsure($0.value) }.keys.sorted() }

    func isUnsure(_ state: Watched) -> Bool {
        guard isPicked(state) else { return false }
        guard let checked = state.checkedAt else { return state.failures + state.denials > 0 && !state.denied }
        // 한 번 거부된 레포도 앞 결과가 지금도 맞는지 모른다.
        if state.denials > 0 { return true }
        let factor = Schedule.slowdown(usage.rate, now: now()) ?? 4
        // 레포가 바빠지거나 조용해지면 간격이 바뀐다. 긴 쪽으로 보아야 다음 확인 전에 낡았다고 하지 않는다.
        let limit = state.failures >= 3 ? 150 : max(state.interval, interval(state)) * factor * 1.5 + 120
        return now().timeIntervalSince(checked) > limit
    }

    /// 지금 보이는 실행이 언제의 정보인가.
    var infoTime: Date? { isLost ? watched.values.compactMap(\.checkedAt).max() : lastContact }

    private func interval(_ state: Watched) -> TimeInterval {
        state.activity.tier(pushedAt: state.repo.pushedAt, now: now()).rawValue
    }

    var glance: Glance {
        var summary = Status.Summary(items)
        summary.overdue = overdueCount
        summary.reviewed += reviewedGaps.count
        return Glance(summary: summary, configured: prefs.isConfigured, lost: isLost, loading: isLoading,
               unsureRepos: unsureRepos.count, partial: ssoPartial).withHidden(prefs.hidden.count)
    }

    private func isPicked(_ state: Watched) -> Bool { prefs.repos.isEmpty || prefs.repos.contains(state.repo.name) }

    // MARK: - 돌리기

    func start() {
        guard !isDemo else { return }
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                // GitHub API가 답하지 않을 때도 보이도록, 순환과 따로 확인한다.
                Task { await self?.checkIncident() }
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
        incidentTriedAt = .distantPast
        networkFailures = 0
        tokenRetried = false
        isChecking = true
        for name in watched.keys { watched[name]?.triedAt = nil }
        recheckReleases()
        start()
    }

    private func recheckReleases() {
        for name in releases.keys { releases[name]?.triedAt = nil }
    }

    private func forget(repo: String) {
        memory.forget(repo: repo)
        overdueMemory.forget(repo: repo)
    }

    private func reset() {
        generation += 1
        loop?.cancel()
        client = nil
        runsChanged()
        watched = [:]; details = [:]; logs = [:]; expanded = []; expandedGaps = []
        deployJobs = [:]; deployFailures = [:]; listTags = [:]; listPages = [:]; listPartial = [:]
        releases = [:]; gapCache = nil; overdueMemory = OverdueMemory()
        memory = AlertMemory()
        trouble = nil; lastContact = nil; login = ""; usage = .init()
        ssoPartial = false; listLoaded = false; tokenRetried = false
        listTriedAt = .distantPast; waitUntil = .distantPast; networkFailures = 0
    }

    /// 토큰을 새로 붙여 넣었을 때처럼 설정값은 같아도 처음부터 다시 연결한다.
    func reconnect() { reset(); start() }

    private func prefsChanged(from old: Prefs) {
        itemCache = nil
        gapCache = nil
        if old.repos != prefs.repos { needsJobCleanup = true }
        if old.releaseRule != prefs.releaseRule {
            overdueMemory = OverdueMemory()
            recheckReleases()
        }
        guard !isDemo else { return }
        prefs.save(defaults)
        if (old.method, old.account, old.ghPath, old.owner) != (prefs.method, prefs.account, prefs.ghPath, prefs.owner) {
            reconnect()
        } else if old.repos != prefs.repos {
            for (name, state) in watched where !isPicked(state) {
                watched[name] = Watched(repo: state.repo)
                forget(repo: name)
            }
            start()
        }
    }

    func cycle() async {
        pruneReviews()
        announceUpdate()
        let generation = generation
        guard prefs.isConfigured, now() >= waitUntil else {
            if isChecking { isChecking = false }
            return
        }
        // 취소된 순환은 새 순환이 켠 표시를 끄면 안 된다.
        defer { if isChecking, !Task.isCancelled, generation == self.generation { isChecking = false } }
        do {
            let client = try await connected()
            try await refreshList(client)
            try await refreshRuns(client)
            try await refreshDeploys(client)
            await refreshDetails(client)
            // 요청이 많아 실행과 알림보다 뒤에 둔다.
            try await refreshReleases(client)
            try stillCurrent(generation)
            announceOverdue()
            networkFailures = 0
            tokenRetried = false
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
        itemCache = nil
        login = name
        contact()
        return fresh
    }

    private func stillCurrent(_ generation: Int) throws {
        if Task.isCancelled || generation != self.generation { throw APIError.cancelled }
    }

    private func contact() { lastContact = now() }

    private func handle(_ error: Error) {
        func pause(_ seconds: TimeInterval) {
            trouble = Trouble(error)
            waitUntil = now().addingTimeInterval(seconds)
        }
        // 다음 순환이 GitHub의 답을 실제로 받아야 문제가 풀린 것으로 본다.
        listTriedAt = .distantPast
        switch error {
        case APIError.cancelled: break
        case is TokenError: pause(60)
        case APIError.unauthorized:
            client = nil
            // `gh`가 토큰을 새로 받았을 수 있다. 다음 차례에 한 번 다시 읽는다.
            if tokenRetried { pause(300) } else { tokenRetried = true }
        case APIError.sso, APIError.denied: pause(300)
        case let APIError.limited(until):
            trouble = Trouble(error)
            waitUntil = until
        default:
            networkFailures += 1
            pause(Schedule.backoff(failures: networkFailures))
        }
    }

    /// 한도가 거의 찼으면 응답 머리말이 풀린다고 한 때까지 멈춘다.
    private func slowdown(_ client: GitHubClient) async throws -> Double {
        let rate = await client.rate(now: now())
        guard let factor = Schedule.slowdown(rate, now: now()) else {
            throw APIError.limited(until: rate?.reset ?? now().addingTimeInterval(60))
        }
        return factor
    }

    /// 여섯 개씩 함께 읽고 하나 끝날 때마다 `done`을 부른다. 그것 하나만 읽지 못했으면 값이 nil이고, 연결 문제면 던진다.
    private func inBatches<Item: Sendable, Value: Sendable>(
        _ items: [Item], _ client: GitHubClient, generation: Int, read: @escaping @Sendable (Item) async throws -> Value,
        done: (Item, Value?) -> Void, afterBatch: () -> Void = {}
    ) async throws {
        for start in stride(from: 0, to: items.count, by: 6) {
            _ = try await slowdown(client)
            try await withThrowingTaskGroup(of: (Item, Result<Value, Error>).self) { group in
                for item in items[start..<min(start + 6, items.count)] {
                    group.addTask {
                        do { return (item, .success(try await read(item))) } catch { return (item, .failure(error)) }
                    }
                }
                for try await (item, result) in group {
                    try stillCurrent(generation)
                    switch result {
                    case let .success(value):
                        contact()
                        done(item, value)
                    case let .failure(error):
                        guard (error as? APIError)?.isLocal == true else { throw error }
                        done(item, nil)
                    }
                }
            }
            afterBatch()
        }
    }

    private func recentlyPushedFirst(_ a: Watched, _ b: Watched) -> Bool {
        (a.repo.pushedAt ?? .distantPast) > (b.repo.pushedAt ?? .distantPast)
    }

    // MARK: - 레포 목록

    private func refreshList(_ client: GitHubClient) async throws {
        let generation = generation
        let factor = try await slowdown(client)
        guard now().timeIntervalSince(listTriedAt) >= Schedule.repoListInterval * factor else { return }
        listTriedAt = now()
        let isUser = prefs.owner.caseInsensitiveCompare(login) == .orderedSame
        var number = 1
        while true {
            let page = try await client.repos(owner: prefs.owner, isUser: isUser, page: number, etag: listTags[number])
            try stillCurrent(generation)
            contact()
            if let page {
                listPages[number] = page.value
                listTags[number] = page.etag
                listPartial[number] = page.partial
            }
            if (listPages[number]?.count ?? 0) < GitHubClient.pageSize { break }
            number += 1
        }
        listPages = listPages.filter { $0.key <= number }
        listPartial = listPartial.filter { $0.key <= number }
        let partial = listPartial.values.contains(true)
        if partial != ssoPartial { ssoPartial = partial }
        let repos = listPages.values.flatMap { $0 }.filter { $0.archived != true && $0.disabled != true }
        let names = Set(repos.map(\.name))
        for name in watched.keys where !names.contains(name) {
            runsChanged()
            watched[name] = nil
            releases[name] = nil
            gapCache = nil
            forget(repo: name)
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
        if state.denials > 0 {
            interval = Schedule.denied(count: state.denials)
        } else if state.failures > 0 {
            interval = Schedule.backoff(failures: state.failures)
        } else {
            interval = self.interval(state)
        }
        return now().timeIntervalSince(tried) >= interval * factor
    }

    private func refreshRuns(_ client: GitHubClient) async throws {
        let generation = generation
        let owner = prefs.owner
        let factor = try await slowdown(client)
        // 최근에 push된 레포를 먼저 본다.
        var queue = watched.values.filter { isDue($0, factor: factor) }.sorted(by: recentlyPushedFirst)[...]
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
                if let state = queue.popFirst() {
                    _ = try await slowdown(client)
                    group.addTask(operation: fetch(state.repo.name, state.etag))
                }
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
            state.denials = 0
            if let page {
                runsChanged()
                state.runs = page.value
                state.etag = page.etag
            }
            state.interval = interval(state)
            watched[name] = state
            if page != nil { announce(memory.observe(repo: name, runs: state.runs, now: now())) }
        case let .failure(error):
            switch error {
            case APIError.denied:
                // 이 레포만 볼 수 없다. 나머지는 계속 본다. 잠깐의 오류일 수 있어 세 번까지는 앞 결과를 남긴다.
                // 알림 기억은 지우지 않는다. 다시 보일 때 그 사이의 실패를 알려야 한다.
                contact()
                state.denials += 1
                if state.denied {
                    runsChanged()
                    state.runs = []
                    state.etag = nil
                }
                watched[name] = state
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
        // observe는 숨긴 줄기도 갱신한다. 복원해도 예전 실패를 새로 알리지 않는다.
        let filter = filter()
        let wanted = alerts.filter { filter.accepts($0.run) }
        guard prefs.notify, !wanted.isEmpty, !prefs.quiet.contains(now()) else { return }
        let failed = wanted.filter(\.isFailure).map(\.run), rest = wanted.filter { !$0.isFailure }
        if !rest.isEmpty { onAlert(rest) }
        guard !failed.isEmpty else { return }
        // 실행을 확인하는 순환을 막지 않게 따로 읽고, 읽는 대로 하나씩 보낸다.
        let client = client, owner = prefs.owner, before = delivery
        delivery = Task {
            await withTaskGroup(of: RunAlert.self) { group in
                for run in failed { group.addTask { .failed(run, jobs: await Self.failedJobs(run, client, owner: owner)) } }
                for await alert in group { onAlert([alert]) }
            }
            await before?.value
        }
    }

    /// 시험은 짧게 바꾼다.
    nonisolated(unsafe) static var detailWait = 10.0

    /// 알림에 쓸 실패한 잡. 10초 안에 읽지 못하거나 호출 한도가 15% 아래면 비워서, 알림이 늦거나 빠지지 않게 한다.
    nonisolated private static func failedJobs(_ run: Run, _ client: GitHubClient?, owner: String) async -> [Job] {
        guard let client, let factor = Schedule.slowdown(await client.rate(now: Date()), now: Date()), factor <= 2 else { return [] }
        return await withTaskGroup(of: [Job].self) { group in
            group.addTask { (try? await client.jobs(owner: owner, repo: run.repo, run: run.id)) ?? [] }
            group.addTask { try? await Task.sleep(for: .seconds(detailWait)); return [] }
            defer { group.cancelAll() }
            return (await group.next() ?? []).filter { RunState.isFailure($0.conclusion) }
        }
    }

    // MARK: - GitHub 장애

    /// 5분마다 본다. 확인하지 못하면 앞의 장애도 지운다. 확인하지 못한 것을 장애라고 하지 않는다.
    func checkIncident() async {
        guard prefs.isConfigured, now().timeIntervalSince(incidentTriedAt) >= 300 else { return }
        incidentTriedAt = now()
        let found = (try? await fetchIncidents())?.first(where: \.hitsActions)
        if incident != found { incident = found }
    }

    // MARK: - 배포 잡

    private func refreshDeploys(_ client: GitHubClient) async throws {
        let generation = generation
        let owner = prefs.owner
        if needsJobCleanup {
            needsJobCleanup = false
            let live = Set(watched.values.lazy.flatMap(\.runs).map(RunKey.init))
            deployJobs = deployJobs.filter { live.contains($0.key) }
            deployFailures = deployFailures.filter { live.contains($0.key) }
            details = details.filter { live.contains($0.key) }
        }
        // 아이콘이 세는 지금 상태의 실행은 모두 읽는다. 지난 실행은 목록에 보일 때만 읽는다.
        // 한 순환에 30개만 읽어 실행 확인과 알림이 밀리지 않게 한다. 남은 것은 다음 순환에 읽는다.
        let history = try await slowdown(client) <= 2 && isListVisible
        let shown = history ? Set(shownItems.map(\.id)) : []
        // 펼친 레포 묶음은 목록의 기간 밖에 있는 실행도 이유로 보인다.
        let listed = items, known = Set(listed.map(\.id))
        let opened = expandedGaps.isEmpty ? [] : gaps.filter { expandedGaps.contains($0.id) }.flatMap(headItems).filter { !known.contains($0.id) }
        let wanted = (listed + opened).filter { item in
            item.deployUnknown && (item.isCurrent || shown.contains(item.id))
                && (deployFailures[RunKey(item.run)].map { now().timeIntervalSince($0) > 300 } ?? true)
        }
        .sorted { ($0.isCurrent ? 1 : 0, $0.run.startedAt) > ($1.isCurrent ? 1 : 0, $1.run.startedAt) }
        .prefix(30).map(\.run)
        try await inBatches(wanted, client, generation: generation) { run in
            try await client.jobs(owner: owner, repo: run.repo, run: run.id)
        } done: { run, jobs in
            deployFailures[RunKey(run)] = jobs == nil ? now() : nil
            guard let jobs else { return }
            itemCache = nil
            deployJobs[RunKey(run)] = jobs
        } afterBatch: {
            objectWillChange.send()
        }
    }

    // MARK: - 운영 배포

    private func releaseInterval(_ state: Watched) -> TimeInterval {
        guard let release = releases[state.repo.name] else { return 0 }
        if release.failures > 0 { return Schedule.denied(count: release.failures) }
        if release.tracks.isEmpty { return 3600 }
        if release.checkedPush != state.repo.pushedAt { return 0 }
        // 손으로 시작한 배포도 실행을 만들므로, 배포하는 동안에는 hot이 된다.
        switch state.activity.tier(pushedAt: state.repo.pushedAt, now: now()) {
        case .hot: return 60
        case .warm: return 300
        case .cold, .idle: return 1800
        }
    }

    private func refreshReleases(_ client: GitHubClient) async throws {
        guard prefs.watchReleases else { return }
        let generation = generation, owner = prefs.owner
        let factor = try await slowdown(client)
        // 한도가 15% 아래면 실행을 보는 데만 쓴다.
        guard factor <= 2 else { return }
        let rule = ReleaseState.Rule(environments: Prefs.list(prefs.releaseEnvironments), branches: Prefs.list(prefs.manualBranches))
        let date = now()
        // 한 순환에 12개만 읽어 실행 확인과 알림이 밀리지 않게 한다.
        let due = picked.filter { state in
            !state.denied
                && releases[state.repo.name]?.triedAt.map { date.timeIntervalSince($0) >= releaseInterval(state) * factor } ?? true
        }
        .sorted(by: recentlyPushedFirst).prefix(12).map(\.repo)
        guard !due.isEmpty else { return }
        let before = (gaps, unsureReleases, coveredBranches), routes = releases.mapValues(\.routes)
        let old = releases
        try await inBatches(due, client, generation: generation) { repo in
            try await (old[repo.name] ?? ReleaseState()).refreshed(client, owner: owner, repo: repo, rule: rule, now: date)
        } done: { repo, fresh in
            var state = fresh ?? releases[repo.name] ?? ReleaseState()
            state.triedAt = now()
            state.failures = fresh == nil ? state.failures + 1 : 0
            releases[repo.name] = state
        }
        gapCache = nil
        let moved = routes != releases.mapValues(\.routes)
        if moved { itemCache = nil }
        if moved || before != (gaps, unsureReleases, coveredBranches) { objectWillChange.send() }
    }

    /// 시간이 지나는 것만으로 넘기므로 새 응답이 없어도 순환마다 본다.
    private func announceOverdue() {
        guard prefs.watchReleases else { return }
        let overdue = Dictionary(grouping: allGaps.gaps.filter(isOverdue), by: \.repo)
        let filter = filter()
        var crossed: [Gap] = []
        for (name, release) in releases where release.isJudged {
            let gaps = overdue[name] ?? []
            let new = overdueMemory.observe(repo: name, overdue: Set(gaps.map(\.id)))
            crossed += gaps.filter { new.contains($0.id) && !$0.reviewed && filter.accepts($0) }
        }
        guard !crossed.isEmpty else { return }
        objectWillChange.send()
        guard prefs.notify, !prefs.quiet.contains(now()) else { return }
        onOverdue(crossed.sorted { $0.id < $1.id })
    }

    /// 새 판을 한 번만 알린다. 알림을 껐거나 끄는 시간대면 기억하지 않고, 다음 순환에 다시 본다.
    func announceUpdate() {
        guard case let .available(release) = update, release.tag != prefs.announcedUpdate,
              prefs.isConfigured, prefs.notify, !prefs.quiet.contains(now()) else { return }
        prefs.announcedUpdate = release.tag
        onUpdate(release)
    }

    // MARK: - 펼친 실행

    func toggle(_ run: Run) {
        if expanded.remove(run.id) != nil { return }
        expanded.insert(run.id)
        guard !isDemo else { return }
        if let jobs = deployJobs[RunKey(run)] { details[RunKey(run)] = .loaded(jobs) }
        Task { if let client { await loadJobs(run, client) } else { details[RunKey(run)] = .failed } }
    }

    private func loadJobs(_ run: Run, _ client: GitHubClient) async {
        let generation = generation, key = RunKey(run)
        if details[key] == nil || details[key] == .failed { details[key] = .loading }
        let state: JobsState?
        do {
            state = .loaded(try await client.jobs(owner: prefs.owner, repo: run.repo, run: run.id))
        } catch APIError.cancelled {
            state = nil  // 다음 순환이 다시 읽는다.
        } catch {
            state = .failed
        }
        guard generation == self.generation else { return }
        if case .loaded = state { details[key] = state } else if details[key] == .loading { details[key] = state }
    }

    private var detailsTriedAt = Date.distantPast
    private func refreshDetails(_ client: GitHubClient) async {
        guard isListVisible, !expanded.isEmpty else { return }
        let due = now().timeIntervalSince(detailsTriedAt) >= 15
        if due { detailsTriedAt = now() }
        let hidden = prefs.hiddenKeys
        for run in watched.values.lazy.flatMap(\.runs) where expanded.contains(run.id) && !hidden.contains(Status.Line(run)) {
            switch details[RunKey(run)] {
            case nil:
                // 펼쳐 둔 사이에 다시 돌린 실행이다.
                await loadJobs(run, client)
            case let .loaded(jobs) where due && (!run.isCompleted || jobs.contains { !$0.isCompleted }):
                await loadJobs(run, client)
            default: break
            }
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
                state = text.isEmpty ? .failed(L("로그가 비어 있습니다.", "The log is empty.")) : .text(text)
            } catch APIError.denied {
                state = .failed(L("로그가 없습니다. 보관 기간이 지났거나 아직 만들어지지 않았습니다.", "No log. It has expired or does not exist yet."))
            } catch {
                state = .failed(L("로그를 받지 못했습니다. 잠시 뒤에 다시 열어 주세요.", "Can't load the log. Try again shortly."))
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
        runsChanged()
        watched = demo.watched
        for run in demo.watched.values.flatMap(\.runs) {
            deployJobs[RunKey(run)] = demo.jobs[run.id]
            details[RunKey(run)] = demo.jobs[run.id].map { .loaded($0) }
        }
        releases = demo.releases
        expandedGaps = demo.releases["orchard-api"]?.tracks.isEmpty ?? true ? [] : ["orchard-api/prod"]
        gapCache = nil
        prefs = demo.prefs
        login = Demo.login
        lastContact = demo.lastContact
        trouble = demo.trouble
        incident = demo.incident
        usage = demo.usage
        update = demo.update
        listLoaded = true
        // 잡 보기도 한 화면에 보이게 실패한 실행을 펼쳐 둔다.
        guard demo.expandFailure, let run = items.first(where: { $0.state == .failed })?.run else { return }
        expanded = [run.id]
        demo.jobs[run.id]?.filter { !$0.failedSteps.isEmpty }.forEach { logs[$0.id] = .text(Demo.log) }
    }
}
