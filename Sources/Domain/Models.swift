import Foundation

/// GitHub 실행 하나. 다시 돌린 실행은 `id`가 같고 `attempt`가 다르다.
struct Run: Equatable, Identifiable {
    var id: Int
    var attempt: Int
    var number: Int
    var workflowID: Int
    var workflow: String
    var title: String
    var repo: String
    var branch: String
    var event: String
    var status: String
    var conclusion: String?
    var startedAt: Date
    var updatedAt: Date
    var actor: String?
    var triggeredBy: String?
    var url: URL?
    /// 이 시도를 시작한 사람의 프로필 사진. avatars.githubusercontent.com의 https 주소만 둔다.
    var avatar: URL?
    /// 이 실행이 돈 커밋.
    var sha: String?
    /// 이 실행이 돈 커밋이 병합 커밋이면 그 내용.
    var merge: MergeNote?

    /// 이 시도를 시작한 사람. 다시 돌린 실행은 처음 실행한 사람과 다를 수 있다.
    var starter: String? { triggeredBy ?? actor }
    var starterNote: String? {
        guard let starter else { return nil }
        guard let actor, actor.caseInsensitiveCompare(starter) != .orderedSame else { return L("실행: \(starter)", "Started by \(starter)") }
        return L("실행: \(actor), 다시 실행: \(starter)", "Started by \(actor), re-run by \(starter)")
    }

    var reviewKey: String { "\(id):\(attempt)" }
    var isCompleted: Bool { status == "completed" }
    var isPullRequest: Bool { ["pull_request", "pull_request_target", "merge_group"].contains(event) }

    // ponytail: updated_at이 끝난 시각이다(GitHub 화면과 같다). 나중에 로그를 지우면 늘어날 수 있다.
    var duration: TimeInterval? { isCompleted ? max(0, updatedAt.timeIntervalSince(startedAt)) : nil }

    func isMine(_ login: String) -> Bool {
        [actor, triggeredBy].contains { $0?.caseInsensitiveCompare(login) == .orderedSame }
    }
}

struct Job: Decodable, Equatable, Identifiable {
    struct Step: Decodable, Equatable {
        private enum CodingKeys: String, CodingKey {
            case name, number, conclusion, startedAt = "started_at", completedAt = "completed_at"
        }
        var name: String
        var number: Int
        var conclusion: String?
        var startedAt: Date?
        var completedAt: Date?
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, status, conclusion, steps, startedAt = "started_at", completedAt = "completed_at"
    }

    var id: Int
    var name: String
    var status: String
    var conclusion: String?
    var startedAt: Date?
    var completedAt: Date?
    var steps: [Step]?

    var isCompleted: Bool { status == "completed" }
    var state: RunState { RunState(status: status, conclusion: conclusion) }
    var label: String { conclusion == "skipped" ? L("건너뜀", "Skipped") : state.label }
    var failedSteps: [Step] { (steps ?? []).filter { RunState.isFailure($0.conclusion) } }
    var duration: TimeInterval? {
        guard let startedAt, let completedAt, conclusion != "skipped" else { return nil }
        return max(0, completedAt.timeIntervalSince(startedAt))
    }
}

struct Repo: Decodable, Equatable {
    private enum CodingKeys: String, CodingKey { case name, pushedAt = "pushed_at", archived, disabled, defaultBranch = "default_branch" }
    var name: String
    var pushedAt: Date?
    var archived: Bool?
    var disabled: Bool?
    var defaultBranch: String?
}

struct RunPage: Decodable {
    private enum CodingKeys: String, CodingKey { case workflowRuns = "workflow_runs" }
    var workflowRuns: [Run]
}
struct JobPage: Decodable {
    var jobs: [Job]
    var total: Int?
    private enum CodingKeys: String, CodingKey { case jobs, total = "total_count" }
}
struct Account: Decodable {
    private enum CodingKeys: String, CodingKey { case login, avatar = "avatar_url" }
    var login: String
    var avatar: String?
}

extension Run: Decodable {
    private enum Key: String, CodingKey {
        case id, name, event, status, conclusion, actor, repository
        case runAttempt = "run_attempt", runNumber = "run_number", workflowId = "workflow_id"
        case displayTitle = "display_title", headBranch = "head_branch", headSha = "head_sha", htmlUrl = "html_url"
        case createdAt = "created_at", runStartedAt = "run_started_at", updatedAt = "updated_at"
        case triggeringActor = "triggering_actor", headRepository = "head_repository", headCommit = "head_commit"
    }
    private struct HeadCommit: Decodable { var message: String? }
    private struct RepoRef: Decodable {
        private enum CodingKeys: String, CodingKey { case name, fullName = "full_name" }
        var name: String
        var fullName: String
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = try c.decode(Int.self, forKey: .id)
        attempt = try c.decodeIfPresent(Int.self, forKey: .runAttempt) ?? 1
        number = try c.decode(Int.self, forKey: .runNumber)
        workflowID = try c.decode(Int.self, forKey: .workflowId)
        workflow = try c.decodeIfPresent(String.self, forKey: .name) ?? L("이름 없는 워크플로", "Unnamed workflow")
        title = try c.decodeIfPresent(String.self, forKey: .displayTitle) ?? ""
        event = try c.decode(String.self, forKey: .event)
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? ""
        conclusion = try c.decodeIfPresent(String.self, forKey: .conclusion)
        let created = try c.decode(Date.self, forKey: .createdAt)
        startedAt = try c.decodeIfPresent(Date.self, forKey: .runStartedAt) ?? created
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        let actorAccount = try c.decodeIfPresent(Account.self, forKey: .actor)
        let trigger = try c.decodeIfPresent(Account.self, forKey: .triggeringActor)
        actor = actorAccount?.login
        triggeredBy = trigger?.login
        sha = try c.decodeIfPresent(String.self, forKey: .headSha)
        // push 말고는 제목이 따로 있다. PR 실행의 커밋은 기본 브랜치를 당겨 온 병합일 수도 있다.
        merge = event != "push" ? nil : try c.decodeIfPresent(HeadCommit.self, forKey: .headCommit)?.message.flatMap(MergeNote.init)
        avatar = (trigger ?? actorAccount)?.avatar.flatMap(AvatarFeed.url)
        url = try c.decodeIfPresent(String.self, forKey: .htmlUrl).flatMap(GitHubLink.url)
        let base = try c.decode(RepoRef.self, forKey: .repository)
        repo = base.name
        // 포크의 main이 이 레포의 main과 섞이지 않게 이름을 나눈다.
        let head = try c.decodeIfPresent(RepoRef.self, forKey: .headRepository)
        let name = try c.decodeIfPresent(String.self, forKey: .headBranch) ?? L("브랜치 없음", "No branch")
        if let head, head.fullName != base.fullName {
            branch = "\(head.fullName.prefix { $0 != "/" }):\(name)"
        } else {
            branch = name
        }
    }
}

/// GitHub이 상태 페이지에 올린, 아직 끝나지 않은 장애.
struct Incident: Decodable, Equatable {
    private enum CodingKeys: String, CodingKey { case name, components, started = "started_at" }
    struct Component: Decodable, Equatable { var name: String }
    var name: String
    /// ISO 8601 시각.
    var started: String?
    /// 장애가 닿은 서비스.
    var components: [Component]?

    var hitsActions: Bool { components?.contains { $0.name == "Actions" } ?? false }
}

/// GitHub이 병합 커밋에 쓰는 첫 줄 「Merge pull request #1 from 조직/브랜치」.
struct MergeTitle {
    var number: Int
    /// 병합한 브랜치. 번호 뒤가 GitHub의 모양과 다르면 nil이다.
    var source: String?

    init?(_ text: String) {
        let prefix = "Merge pull request #"
        guard text.hasPrefix(prefix) else { return nil }
        let rest = text.dropFirst(prefix.count), digits = rest.prefix(while: \.isNumber)
        guard let number = Int(digits) else { return nil }
        self.number = number
        let parts = rest.dropFirst(digits.count).components(separatedBy: " from ")
        if parts.count == 2, parts[0].isEmpty, !parts[1].isEmpty { source = parts[1] }
    }
}

/// 앱이 여는 주소는 github.com의 https 주소뿐이다.
enum GitHubLink {
    static func url(_ text: String) -> URL? {
        guard let url = URL(string: text), url.scheme == "https", url.host == "github.com" else { return nil }
        return url
    }
}
