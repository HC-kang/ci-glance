import Foundation

/// 실행이 배포하는 환경. 이름은 GitHub의 배포 기록에서 온다.
struct DeployEnvironment: Hashable, Comparable {
    /// 배포가 올라가는 순서대로 둔다. 모르는 이름은 개발과 스테이징 사이에 둔다.
    enum Kind: Int { case development, other, staging, production }

    var name: String
    var kind: Kind

    /// `production`은 설정의 운영 환경 이름이다.
    init(_ name: String, production: [String]) {
        self.name = name
        func has(_ words: [String]) -> Bool { words.contains { name.localizedCaseInsensitiveContains($0) } }
        if Glob.matches(name, production) {
            kind = .production
        } else if has(["stag", "stg", "uat", "preprod", "pre-prod"]) {
            kind = .staging
        } else if has(["dev", "test", "qa"]) {
            kind = .development
        } else {
            kind = .other
        }
    }

    static func < (a: Self, b: Self) -> Bool { (a.kind.rawValue, a.name) < (b.kind.rawValue, b.name) }

    /// 어느 브랜치에서 어느 환경으로 배포했는지 배포 기록에서 모은다. 지운 환경은 뺀다.
    static func routes(_ deployments: [Deployment], existing: [String]) -> [String: [String]] {
        var result: [String: [String]] = [:]
        for deployment in deployments {
            guard let name = deployment.environment, existing.contains(name),
                  !result[deployment.ref, default: []].contains(name) else { continue }
            result[deployment.ref, default: []].append(name)
        }
        return result
    }
}

/// 레포를 줄로, 환경을 칸으로 놓은 표. 칸마다 지금 상태를 나타내는 실행 하나를 보인다.
struct EnvironmentBoard {
    struct Cell: Equatable {
        var item: Status.Item
        /// 보이는 실행 뒤에서 차례를 기다리는 실행의 수.
        var queued: Int
    }
    struct Row: Identifiable {
        var repo: String
        var cells: [DeployEnvironment: Cell]
        var id: String { repo }
        var isActive: Bool { cells.values.contains { $0.item.isActive } }
        var latest: Date { cells.values.map(\.item.run.startedAt).max() ?? .distantPast }
    }
    struct Column: Identifiable {
        var environment: DeployEnvironment
        var running: Int
        var queued: Int
        var id: DeployEnvironment { environment }
    }

    var columns: [Column]
    /// 도는 실행이 있는 레포가 먼저 오고, 그다음은 최근에 돈 순서다.
    var rows: [Row]

    init(_ items: [Status.Item]) {
        var byEnvironment: [DeployEnvironment: [Status.Item]] = [:]
        for item in items { for environment in item.environments { byEnvironment[environment, default: []].append(item) } }
        columns = byEnvironment.keys.sorted().map { environment in
            func count(_ state: RunState) -> Int { byEnvironment[environment, default: []].filter { $0.state == state }.count }
            return Column(environment: environment, running: count(.running), queued: count(.queued))
        }
        var cells: [String: [DeployEnvironment: Cell]] = [:]
        for (environment, items) in byEnvironment {
            for (repo, items) in Dictionary(grouping: items, by: \.run.repo) { cells[repo, default: [:]][environment] = Self.cell(items) }
        }
        rows = cells.map { Row(repo: $0, cells: $1) }.sorted { a, b in
            if a.isActive != b.isActive { return a.isActive }
            return a.latest != b.latest ? a.latest > b.latest : a.repo < b.repo
        }
    }

    /// 도는 실행, 다음 차례의 실행, 마지막 결과 순으로 고른다. 취소한 실행은 앞 결과를 덮지 않는다.
    private static func cell(_ items: [Status.Item]) -> Cell? {
        let newest = items.sorted { ($0.run.startedAt, $0.id) > ($1.run.startedAt, $1.id) }
        let queued = newest.filter { $0.state == .queued }
        if let running = newest.first(where: { $0.state == .running }) { return Cell(item: running, queued: queued.count) }
        if let next = queued.last { return Cell(item: next, queued: queued.count - 1) }
        return (newest.first { ![.cancelled, .skipped].contains($0.state) } ?? newest.first).map { Cell(item: $0, queued: 0) }
    }
}
