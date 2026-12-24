import Foundation

/// 한 레포의 운영 배포. 운영에 나간 커밋과 배포하는 브랜치의 차이를 기억한다.
struct ReleaseState {
    struct Track: Equatable {
        var list: [Deployment] = []
        var listTag: String?
        /// 끝난 배포의 상태. 열쇠는 `Deployment.key`다.
        var states: [String: String] = [:]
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
        var states: [String: String] = [:]
        for deployment in track.list {
            var state = track.states[deployment.key]
            if state == nil { state = try await client.deploymentState(owner: owner, repo: repo.name, id: deployment.id) }
            if let state, ["success", "failure", "error", "inactive"].contains(state) { states[deployment.key] = state }
            if state == "success" { track.deployed = deployment; break }
        }
        track.states = states
        guard let deployed = track.deployed else { return track }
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
            return Gap(repo: repo, environment: name, branch: track.branch, deployment: deployed, comparison: comparison, ignore: ignore)
        }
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
