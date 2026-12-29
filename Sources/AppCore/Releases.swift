import Foundation

/// 한 레포의 운영 배포. 운영에 나간 커밋과 배포하는 브랜치의 차이를 기억한다.
struct ReleaseState {
    struct Track: Equatable {
        var list: [Deployment] = []
        var listTag: String?
        /// 끝난 배포의 상태. 열쇠는 `Deployment.key`다.
        var states: [String: DeploymentStatus] = [:]
        /// 배포한 잡의 이름. 열쇠는 잡의 번호다.
        var jobNames: [Int: String] = [:]
        var partial: PartialDeploy?
        /// 배포한 실행이 아직 끝나지 않아 `partial`을 다시 봐야 하는가.
        var partialPending = false
        /// 마지막으로 성공한 배포.
        var deployed: Deployment?
        var branch = ""
        var comparison: Comparison?
        var compareTag: String?
        /// 비교했을 때 레포의 `pushed_at`. 그대로면 브랜치도 그대로다.
        var comparedPush: Date?

        /// 배포 도구를 바꾸면 옛 환경이 GitHub에 그대로 남는다. 마지막 배포 뒤 90일이 넘게 커밋이 쌓였고
        /// GitHub이 한 번에 주는 수(250개)도 넘었으면 더는 쓰지 않는 환경으로 본다.
        var isAbandoned: Bool {
            guard let deployed, let comparison, let last = comparison.commits.last else { return false }
            return comparison.ahead > comparison.commits.count && last.date.timeIntervalSince(deployed.createdAt) > 90 * 86_400
        }
        var isJudged: Bool { comparison != nil && !isAbandoned }
    }

    struct Rule {
        var environments: [String]
        /// 이 브랜치에서 나간 배포는 그 브랜치와 비교한다.
        var branches: [String]
    }

    /// 레포의 모든 환경 이름. nil이면 아직 읽지 않았다.
    var environments: [String]?
    var environmentsTag: String?
    var environmentsAt = Date.distantPast
    /// 브랜치마다 배포한 환경의 이름. 배포 기록에서 배운다.
    var routes: [String: [String]] = [:]
    var routesTag: String?
    var tracks: [String: Track] = [:]
    var triedAt: Date?
    var failures = 0
    /// 마지막으로 볼 때 레포의 `pushed_at`. 달라졌으면 병합했을 수 있어 바로 다시 본다.
    var checkedPush: Date?

    /// 운영 배포를 판정했는가.
    var isJudged: Bool { failures == 0 && tracks.values.contains(where: \.isJudged) }

    func refreshed(_ client: GitHubClient, owner: String, repo: Repo, rule: Rule, now: Date) async throws -> ReleaseState {
        var next = self
        if now.timeIntervalSince(environmentsAt) >= 3600 {
            if let page = try await client.environments(owner: owner, repo: repo.name, etag: environmentsTag) {
                next.environments = page.value
                next.environmentsTag = page.etag
            }
            // 브랜치와 환경의 짝은 거의 바뀌지 않으므로 환경과 함께 한 시간마다 본다.
            let existing = next.environments ?? []
            if !existing.isEmpty, let page = try await client.deployments(owner: owner, repo: repo.name, etag: routesTag) {
                next.routes = DeployEnvironment.routes(page.value, existing: existing)
                next.routesTag = page.etag
            }
            next.environmentsAt = now
        }
        let wanted = (next.environments ?? []).filter { Glob.matches($0, rule.environments) }
        next.tracks = next.tracks.filter { wanted.contains($0.key) }
        for name in wanted {
            next.tracks[name] = try await Self.refresh(next.tracks[name] ?? Track(), client, owner: owner, repo: repo,
                                                       environment: name, branches: rule.branches)
        }
        next.checkedPush = repo.pushedAt
        return next
    }

    private static func refresh(_ old: Track, _ client: GitHubClient, owner: String, repo: Repo, environment: String,
                                branches: [String]) async throws -> Track {
        var track = old
        if let page = try await client.deployments(owner: owner, repo: repo.name, environment: environment, etag: old.listTag) {
            track.list = page.value
            track.listTag = page.etag
        }
        // 승인을 기다리거나 실패한 배포는 나간 것이 아니다. 성공한 것 중 가장 새것을 찾는다.
        let live = Set(track.list.map(\.key))
        track.states = track.states.filter { live.contains($0.key) }
        for deployment in track.list where try await track.status(deployment, client, owner: owner, repo: repo.name)?.state == "success" {
            track.deployed = deployment
            break
        }
        guard let deployed = track.deployed else { return track }
        if track.list != old.list || track.partialPending {
            // 오래된 실행은 GitHub이 지운다. 읽을 수 없으면 일부만 나갔다고 하지 않는다.
            do { try await track.findPartial(client, owner: owner, repo: repo.name) } catch APIError.denied { track.partialPending = false }
        }
        // 태그나 임시 브랜치로 배포했으면 그 이름끼리 비교해 봐야 늘 같다. 그때는 기본 브랜치와 비교한다.
        let isBranch = branches.contains(deployed.ref) || deployed.ref == repo.defaultBranch
        track.branch = isBranch ? deployed.ref : repo.defaultBranch ?? deployed.ref
        let same = old.deployed?.sha == deployed.sha && old.branch == track.branch && old.comparison != nil
        guard !same || old.comparedPush != repo.pushedAt else { return track }
        if let page = try await client.compare(owner: owner, repo: repo.name, base: deployed.sha, head: track.branch,
                                               etag: same ? old.compareTag : nil) {
            track.comparison = page.value
            track.compareTag = page.etag
        }
        track.comparedPush = repo.pushedAt
        return track
    }

    func gaps(repo: String, environments names: [String], ignore: [String]) -> [Gap] {
        tracks.compactMap { name, track in
            guard Glob.matches(name, names), track.isJudged, let deployed = track.deployed, let comparison = track.comparison else { return nil }
            return Gap(repo: repo, environment: name, branch: track.branch, deployment: deployed, comparison: comparison, ignore: ignore,
                       partial: track.partial)
        }
    }
}

extension ReleaseState.Track {
    fileprivate mutating func status(_ deployment: Deployment, _ client: GitHubClient, owner: String, repo: String) async throws -> DeploymentStatus? {
        if let known = states[deployment.key] { return known }
        let status = try await client.deploymentStatus(owner: owner, repo: repo, id: deployment.id)
        if let status, ["success", "failure", "error", "inactive"].contains(status.state) { states[deployment.key] = status }
        return status
    }

    /// 이 배포들이 어느 실행의 어느 잡에서 나갔는가. 실행마다 잡의 이름을 모은다.
    private mutating func deployedJobs(_ deployments: [Deployment], _ client: GitHubClient, owner: String, repo: String) async throws -> [Int: Set<String>] {
        var result: [Int: Set<String>] = [:]
        for deployment in deployments {
            guard let status = try await status(deployment, client, owner: owner, repo: repo), ["success", "inactive"].contains(status.state),
                  let source = status.source else { continue }
            if jobNames[source.job] == nil { jobNames[source.job] = try await client.job(owner: owner, repo: repo, id: source.job).name }
            if let name = jobNames[source.job] { result[source.run, default: []].insert(name) }
        }
        return result
    }

    /// 마지막 배포에서 빠진 잡을 찾는다. 잡 이름이나 레포별 설정으로 짐작하지 않고 앞 배포와 비교한다.
    /// 앞선 커밋 셋 안에서 이번에 나간 잡과 같은 실행에서 같이 나간 잡만 센다. 그래서 번갈아 배포하는 잡은 빠진 것이 아니다.
    fileprivate mutating func findPartial(_ client: GitHubClient, owner: String, repo: String) async throws {
        partial = nil
        partialPending = false
        guard let deployed else { return }
        var recent: [String] = []
        for deployment in list.drop(while: { $0 != deployed }) where deployment.sha != deployed.sha && !recent.contains(deployment.sha) {
            recent.append(deployment.sha)
        }
        // 한 커밋을 여러 번 배포한 적이 없으면 배포 잡이 하나뿐이다. 대부분의 레포는 여기서 요청 없이 끝난다.
        let earlier = recent.prefix(3).map { sha in list.filter { $0.sha == sha } }.filter { $0.count > 1 }
        guard !earlier.isEmpty, let source = states[deployed.key]?.source else { return }
        let jobs = try await client.jobs(owner: owner, repo: repo, run: source.run)
        partialPending = jobs.contains { $0.status != "completed" }
        // 도는 잡이 있으면 곧 나갈 수 있으므로 기다린다. 승인을 기다리는 잡은 나가지 않은 것이다.
        guard jobs.allSatisfy({ ["completed", "waiting"].contains($0.status) }) else { return }
        // 같은 커밋이 다른 실행에서 나갔으면 빠진 것이 아니다.
        let done = try await deployedJobs(list.filter { $0.sha == deployed.sha }, client, owner: owner, repo: repo).values.reduce(into: Set()) { $0.formUnion($1) }
        let left = jobs.filter { $0.conclusion != "success" && !done.contains($0.name) }
        guard !left.isEmpty else { return }
        var together = Set<String>()
        for group in earlier {
            for names in try await deployedJobs(group, client, owner: owner, repo: repo).values where !names.isDisjoint(with: done) { together.formUnion(names) }
        }
        let missing = left.filter { together.contains($0.name) }
        if !missing.isEmpty { partial = PartialDeploy(jobs: missing, run: source.run, url: source.url) }
    }
}

/// 정한 날을 넘긴 순간에만 알린다. 레포를 처음 본 때 이미 넘긴 것은 기억만 한다.
struct OverdueMemory {
    private var known: [String: Set<String>] = [:]

    /// 새로 넘긴 것의 `Gap.id`를 준다.
    mutating func observe(repo: String, overdue: Set<String>) -> Set<String> {
        defer { known[repo] = overdue }
        return known[repo].map(overdue.subtracting) ?? []
    }

    mutating func forget(repo: String) { known[repo] = nil }
}
