import Foundation

/// 환경에 한 배포 하나.
struct Deployment: Decodable, Equatable {
    private enum CodingKeys: String, CodingKey { case id, sha, ref, environment, createdAt = "created_at", updatedAt = "updated_at" }
    var id: Int
    var sha: String
    var ref: String
    var environment: String?
    var createdAt: Date
    var updatedAt: Date
    /// 상태가 바뀌면 `updated_at`도 바뀐다.
    var key: String { "\(id):\(updatedAt.timeIntervalSince1970)" }
}

/// 배포의 지금 상태. GitHub Actions가 한 배포는 `log_url`이 그 배포를 한 잡의 주소다.
struct DeploymentStatus: Decodable, Equatable {
    private enum CodingKeys: String, CodingKey { case state, log = "log_url" }
    var state: String
    var log: String?

    /// 주소가 `https://github.com/<조직>/<레포>/actions/runs/<실행>/job/<잡>`일 때만 있다. Vercel 같은 다른 도구의 배포에는 없다.
    var source: (run: Int, job: Int, url: URL)? {
        guard let url = log.flatMap(GitHubLink.url) else { return nil }
        let parts = url.pathComponents
        guard parts.count == 8, parts[3] == "actions", parts[4] == "runs", parts[6] == "job",
              let run = Int(parts[5]), let job = Int(parts[7]) else { return nil }
        return (run, job, url.deletingLastPathComponent().deletingLastPathComponent())
    }
}

/// 서버나 대상마다 배포 잡을 나눈 실행에서, 일부 잡만 운영에 나간 것.
struct PartialDeploy: Equatable {
    /// 앞 배포에서는 같이 나갔지만 이번에는 나가지 않은 잡.
    var jobs: [Job]
    var run: Int
    var url: URL
}

struct EnvironmentPage: Decodable {
    struct Environment: Decodable { var name: String }
    var environments: [Environment]
}

/// 두 커밋의 차이. 응답에 든 파일 내용은 읽지 않고 버린다.
struct Comparison: Decodable, Equatable {
    struct Commit: Equatable {
        var sha: String
        var parents: [String]
        var message: String
        var date: Date
        var login: String?
        var avatar: URL?
    }

    /// GitHub이 파일을 300개까지만 준다. 꽉 찼으면 나머지를 모른다.
    static let fileLimit = 300

    var status: String
    var ahead: Int
    /// 오래된 것부터 온다.
    var commits: [Commit]
    /// 바뀐 경로. 이름을 바꾼 파일은 옛 경로도 넣는다. nil이면 모른다.
    var paths: [String]?
    var url: URL?
}

extension Comparison.Commit: Decodable {
    private enum Key: String, CodingKey { case sha, parents, commit, author }
    private struct Parent: Decodable { var sha: String }
    private struct Detail: Decodable {
        struct Person: Decodable { var name: String?; var date: Date? }
        var message: String
        var author: Person?
        var committer: Person?
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        sha = try c.decode(String.self, forKey: .sha)
        parents = try c.decodeIfPresent([Parent].self, forKey: .parents)?.map(\.sha) ?? []
        let detail = try c.decode(Detail.self, forKey: .commit)
        message = detail.message
        guard let when = detail.committer?.date ?? detail.author?.date else { throw APIError.badData }
        date = when
        // GitHub 계정과 이어지지 않은 커밋은 null이나 빈 객체로 온다.
        let account = try? c.decodeIfPresent(Account.self, forKey: .author)
        login = account?.login ?? detail.author?.name
        avatar = account?.avatar.flatMap(AvatarFeed.url)
    }
}

extension Comparison {
    private enum Key: String, CodingKey { case status, commits, files, ahead = "ahead_by", url = "html_url" }
    private struct File: Decodable {
        private enum CodingKeys: String, CodingKey { case filename, previous = "previous_filename" }
        var filename: String
        var previous: String?
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        status = try c.decode(String.self, forKey: .status)
        ahead = try c.decode(Int.self, forKey: .ahead)
        commits = try c.decodeIfPresent([Commit].self, forKey: .commits) ?? []
        let files = try c.decodeIfPresent([File].self, forKey: .files)
        paths = files.flatMap { $0.count < Self.fileLimit ? $0.flatMap { [$0.filename, $0.previous].compactMap { $0 } } : nil }
        url = try c.decodeIfPresent(String.self, forKey: .url).flatMap(GitHubLink.url)
    }
}

/// 배포하는 브랜치에는 들어갔지만 운영에는 아직 나가지 않은 변경. 레포와 운영 환경마다 하나다.
struct Gap: Equatable, Identifiable {
    /// 배포하는 브랜치에 한 번에 들어간 것. PR 하나이거나, PR 없이 올린 커밋 하나다.
    struct Landing: Equatable, Identifiable {
        var sha: String
        var number: Int?
        var title: String
        var date: Date
        var login: String?
        var avatar: URL?
        var url: URL?
        var id: String { sha }
        var label: String { number.map { "#\($0)" } ?? String(sha.prefix(7)) }
    }

    var repo: String
    var environment: String
    var branch: String
    var base: String
    var head: String
    var deployedAt: Date
    var ahead: Int
    /// 운영에 나간 커밋이 브랜치에 없다. 강제 push나 다른 브랜치의 배포 뒤에 생기고, 수를 믿을 수 없다.
    var diverged: Bool
    /// 새것부터.
    var landings: [Landing]
    /// 커밋이 많아 GitHub이 일부만 주었는가.
    var truncated: Bool
    var files: Int?
    /// 바뀐 파일이 모두 배포와 상관없는 경로인가.
    var ignorable: Bool
    var people: Set<String>
    /// 비교 화면. 브랜치와 같은 커밋이 일부에만 나갔으면 그 실행이다.
    var url: URL?
    var partial: PartialDeploy?
    var reviewed = false

    var id: String { "\(repo)/\(environment)" }
    /// 새 커밋이 들어오면 달라져서, 확인한 뒤의 변경은 다시 보인다.
    var reviewKey: String { "gap:\(id):\(head)" + (partial.map { ":\($0.run)" } ?? "") }
    /// 일부에만 나갔으면 나머지는 그 배포 때부터 기다린다.
    var since: Date? { partial == nil ? landings.last?.date : deployedAt }
    /// 판정할 수 있고 배포가 필요한가.
    private var counts: Bool { !ignorable && !diverged }

    func isOverdue(days: Int, now: Date) -> Bool {
        guard counts, let since else { return false }
        return now.timeIntervalSince(since) >= Double(days) * 86_400
    }

    init?(repo: String, environment: String, branch: String, deployment: Deployment, comparison: Comparison, ignore: [String],
          partial: PartialDeploy? = nil) {
        let last = comparison.ahead > 0 ? comparison.commits.last : nil
        guard last != nil || partial != nil else { return nil }
        self.partial = partial
        self.repo = repo
        self.environment = environment
        self.branch = branch
        base = deployment.sha
        head = last?.sha ?? deployment.sha
        deployedAt = deployment.createdAt
        ahead = comparison.ahead
        diverged = comparison.status == "diverged"
        truncated = comparison.commits.count < comparison.ahead
        files = comparison.paths.map { Set($0).count }
        ignorable = partial == nil && comparison.paths?.allSatisfy { Glob.matches($0, ignore) } ?? false
        people = Set(comparison.commits.compactMap(\.login).map { $0.lowercased() })
        url = last == nil ? partial?.url : comparison.url
        let web = comparison.url?.absoluteString.components(separatedBy: "/compare/").first
        landings = Self.landings(comparison.commits).map { commit in
            var landing = Self.landing(commit)
            landing.url = web.flatMap { web in
                GitHubLink.url(landing.number.map { "\(web)/pull/\($0)" } ?? "\(web)/commit/\(commit.sha)")
            }
            return landing
        }
    }

    /// 브랜치의 끝에서 첫 부모만 따라간다. PR 안의 커밋은 병합하기 훨씬 전에 만들어져서, 섞으면 기다린 시간이 부풀려진다.
    // ponytail: 병합 커밋 없이 앞으로 감은(fast-forward) 브랜치는 커밋을 만든 시각을 들어온 시각으로 본다.
    static func landings(_ commits: [Comparison.Commit]) -> [Comparison.Commit] {
        let known = Dictionary(commits.map { ($0.sha, $0) }) { a, _ in a }
        var result: [Comparison.Commit] = [], next = commits.last
        while let commit = next, result.count < commits.count {
            result.append(commit)
            next = commit.parents.first.flatMap { known[$0] }
        }
        return result
    }

    /// 병합 커밋은 「Merge pull request #1 from …」 다음 문단이 제목이고, 스쿼시는 「제목 (#1)」이다.
    static func landing(_ commit: Comparison.Commit) -> Landing {
        let lines = commit.message.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let first = lines.first ?? ""
        var result = Landing(sha: commit.sha, title: first, date: commit.date, login: commit.login, avatar: commit.avatar)
        let prefix = "Merge pull request #"
        if first.hasPrefix(prefix) {
            result.number = Int(first.dropFirst(prefix.count).prefix(while: \.isNumber))
            if result.number != nil, lines.count > 1 { result.title = lines[1] }
        } else if first.hasSuffix(")"), let open = first.range(of: " (#", options: .backwards),
                  let number = Int(first[open.upperBound...].dropLast()) {
            result.number = number
            result.title = String(first[..<open.lowerBound])
        }
        return result
    }
}

/// `prod*`, `.github/**`처럼 쓰는 이름 맞추기. `*`는 `/`도 넘는다.
enum Glob {
    static func matches(_ text: String, _ patterns: [String]) -> Bool {
        patterns.contains { fnmatch($0.hasSuffix("/") ? $0 + "*" : $0, text, FNM_CASEFOLD) == 0 }
    }
}
