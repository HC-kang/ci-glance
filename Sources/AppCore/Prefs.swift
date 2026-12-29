import Foundation

struct Prefs: Codable, Equatable {
    enum Method: String, Codable { case gh, pasted }

    var method = Method.gh
    /// `gh`에 저장된 계정 이름. GitHub에서 이름을 바꾸면 실제 로그인과 다를 수 있다.
    var account = ""
    var ghPath = ""
    var owner = ""
    /// 비어 있으면 모든 레포를 본다.
    var repos: Set<String> = []
    var branches: Set<String> = []
    var mineOnly = false
    var windowDays = 3
    /// 목록 대신 환경별 표를 보일지. 창을 닫아도 남는다.
    var showsBoard = false
    /// 표에 보일 환경을 순서대로 적은 것. 비어 있으면 모두 자동으로 놓는다.
    var boardEnvironments = ""
    var deployKeywords = "deploy"
    var manualBranches = "main, master"
    /// 병합했지만 운영에 배포하지 않은 변경을 레포마다 보일지.
    var watchReleases = true
    var releaseEnvironments = "prod, prod-*, production*"
    var releaseIgnore = ".github/**, docs/**, *.md"
    /// 병합 뒤 며칠이 지나면 세고 알릴지.
    var releaseDays = 1
    var notify = true
    var quiet = QuietHours()
    /// 알림을 보냈거나 사용자가 직접 찾은 새 판의 태그. 같은 판은 다시 알리지 않는다.
    var announcedUpdate = ""
    var reviews: [String: Date] = [:]

    struct HiddenLine: Codable, Equatable, Identifiable {
        let line: Status.Line
        let workflow: String
        var id: Status.Line { line }
        var title: String { "\(line.repo) / \(line.branch)" }
        var subtitle: String { "\(workflow) (\(line.isPullRequest ? "PR" : L("PR 외", "not PR")))" }
    }
    private(set) var hiddenByOwner: [String: [HiddenLine]] = [:]
    private(set) var hidden: [HiddenLine] {
        get { hiddenByOwner[owner.lowercased()] ?? [] }
        set { hiddenByOwner[owner.lowercased()] = newValue.isEmpty ? nil : newValue }
    }
    var hiddenKeys: Set<Status.Line> { Set(hidden.map(\.line)) }

    mutating func hide(_ run: Run) {
        let line = Status.Line(run)
        guard !owner.isEmpty, !hiddenKeys.contains(line) else { return }
        hidden.insert(.init(line: line, workflow: run.workflow), at: 0)
    }

    mutating func restore(_ line: Status.Line) {
        hidden.removeAll { $0.line == line }
    }

    mutating func pruneReviews(at now: Date) {
        let cutoff = now.addingTimeInterval(-31 * 86_400)
        reviews = reviews.filter { $0.value > cutoff }
    }

    func suggestedAccount(_ accounts: [String]) -> String? {
        guard method == .gh, account.isEmpty, owner.isEmpty, accounts.count == 1 else { return nil }
        return accounts.first
    }

    func connecting(account: String, owner: String) -> Prefs {
        var next = self
        next.account = account
        next.owner = owner
        if self.owner != owner {
            next.repos = []
            next.branches = []
        }
        return next
    }

    var hasFilters: Bool { !repos.isEmpty || !branches.isEmpty || mineOnly }

    mutating func clearFilters() {
        repos = []
        branches = []
        mineOnly = false
    }

    var isConfigured: Bool { !owner.isEmpty && (method == .pasted || !account.isEmpty) }
    var deployRule: DeployRule {
        DeployRule(keywords: Self.list(deployKeywords), manualBranches: Self.list(manualBranches))
    }

    /// 운영 배포의 판정에 쓰는 값. 바뀌면 처음 본 것으로 치고 알리지 않는다.
    var releaseRule: [String] {
        ["\(watchReleases)", releaseEnvironments, releaseIgnore, "\(releaseDays)", manualBranches]
    }

    static func list(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func isOwner(_ text: String) -> Bool {
        !text.isEmpty && !text.hasPrefix("-") && text.isASCIIName(allowing: "-_")
    }

    // MARK: - 저장

    private static let key = "prefs"

    /// 저장된 값에 없는 항목은 기본값으로 채운다. 그래서 새 판에서 항목을 늘려도 설정이 지워지지 않는다.
    static func decode(_ data: Data) -> Prefs? {
        guard let stored = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let base = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(Prefs())) as? [String: Any],
              let merged = try? JSONSerialization.data(withJSONObject: base.merging(stored) { $1 }) else { return nil }
        return try? JSONDecoder().decode(Prefs.self, from: merged)
    }

    static func load(_ defaults: UserDefaults) -> Prefs { defaults.data(forKey: key).flatMap(decode) ?? Prefs() }
    func save(_ defaults: UserDefaults) { defaults.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}
