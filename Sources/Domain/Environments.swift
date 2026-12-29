import Foundation

/// 실행을 묶는 환경의 이름표. 그 브랜치에서 배포한 기록이 있는 환경일 뿐, 이 실행이 배포를 끝냈다는 뜻이 아니다.
struct DeployEnvironment: Hashable, Comparable {
    /// 자동으로 놓는 순서. 널리 쓰는 이름만 알아보고, 모르는 이름은 가운데에 둔다.
    enum Kind: Int { case development, other, staging, production }

    var name: String
    var kind: Kind

    /// `production`은 설정의 운영 환경 이름이다.
    init(_ name: String, production: [String]) {
        self.name = name
        // `latest`의 test, `delivery`의 live에 걸리지 않게 낱말의 앞부분만 본다.
        let lower = name.lowercased(), words = lower.split { !$0.isLetter && !$0.isNumber }, joined = words.joined()
        func has(_ prefixes: [String]) -> Bool { words.contains { word in prefixes.contains { word.hasPrefix($0) } } }
        if Glob.matches(name, production) {
            kind = .production
        } else if has(["stag", "stg", "uat", "beta", "canary"]) || ["preprod", "nonprod", "preprd", "nonprd"].contains(where: joined.contains) {
            kind = .staging
        } else if has(["dev", "test", "qa", "alpha", "sandbox", "integration"]) {
            kind = .development
        } else if has(["prod", "prd", "live"]) {
            kind = .production
        } else {
            kind = .other
        }
    }

    static func < (a: Self, b: Self) -> Bool {
        if a.kind != b.kind { return a.kind.rawValue < b.kind.rawValue }
        let order = a.name.localizedStandardCompare(b.name)
        return order == .orderedSame ? a.name < b.name : order == .orderedAscending
    }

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

/// 레포를 줄로, 환경을 칸으로 놓은 표. 칸에는 GitHub Actions가 알려 준 실행의 결과만 보인다.
struct EnvironmentBoard {
    /// 새 실행이 와도 고른 자리가 남도록 실행 번호가 아니라 줄기로 가리킨다.
    struct Key: Hashable { var repo: String, environment: String, line: Status.Line }
    struct Card: Identifiable, Equatable {
        var id: Key
        var item: Status.Item
        /// 이 실행 뒤에서 차례를 기다리는 같은 줄기의 실행 수.
        var queued: Int
        var state: RunState { item.result }
        /// 돌고 있거나, 아직 확인하지 않은 실패이거나, 승인을 기다리는가.
        var isOpen: Bool { !item.reviewed && (item.isActive || item.isCurrent && (state == .failed || state == .waiting)) }
        /// 배포 잡을 건너뛴 성공은 표에서 성공이므로 확인할 것이 없다.
        var canReview: Bool { item.canReview && state == .failed }
    }
    struct Cell: Equatable {
        /// 봐야 할 것은 워크플로와 브랜치마다 하나씩 모두 보인다. 없으면 마지막에 돈 것 하나만 보인다.
        var cards: [Card]
        /// 보이지 않은 나머지 줄기의 결과.
        var rest: [Card]

        var restText: String {
            // 거른 목록에는 뒤의 실행이 이미 덮은 실패나 승인 대기도 나머지에 남는다.
            let states: [RunState] = [.failed, .waiting, .success, .cancelled, .skipped]
            let seen = rest.filter { $0.item.reviewed && $0.state == .failed }.count
            var counts = states.map { state in (label: state.label, count: rest.filter { $0.state == state }.count) }
            counts[0].count -= seen
            counts.append((label: Term.reviewed, count: seen))
            return Term.counts(counts)
        }
    }
    struct Row: Identifiable {
        var repo: String
        var cells: [DeployEnvironment: Cell]
        var id: String { repo }
        fileprivate var cards: [Card] { cells.values.flatMap(\.cards) }
        /// 실패, 도는 중, 승인 대기, 나머지 순. 목록과 같다.
        fileprivate var rank: Int { cards.filter(\.isOpen).map(\.state.rank).min() ?? 3 }
        fileprivate var latest: Date { cards.map(\.item.run.startedAt).max() ?? .distantPast }
    }
    struct Column: Identifiable {
        var environment: DeployEnvironment
        var running: Int
        var queued: Int
        var id: DeployEnvironment { environment }
    }

    var columns: [Column]
    var rows: [Row]

    /// `shown`은 보일 환경의 이름을 순서대로 적은 것이다. 비어 있으면 모두 자동으로 놓는다.
    init(_ items: [Status.Item], shown: [String] = []) {
        func place(_ environment: DeployEnvironment) -> Int? {
            shown.isEmpty ? 0 : shown.firstIndex { Glob.matches(environment.name, [$0]) }
        }
        var byEnvironment: [DeployEnvironment: [Status.Item]] = [:]
        for item in items {
            for environment in item.environments where place(environment) != nil { byEnvironment[environment, default: []].append(item) }
        }
        columns = byEnvironment.keys.sorted { (place($0) ?? 0, $0) < (place($1) ?? 0, $1) }.map { environment in
            func count(_ state: RunState) -> Int { byEnvironment[environment, default: []].filter { $0.result == state }.count }
            return Column(environment: environment, running: count(.running), queued: count(.queued))
        }
        var cells: [String: [DeployEnvironment: Cell]] = [:]
        for (environment, items) in byEnvironment {
            for (repo, items) in Dictionary(grouping: items, by: \.run.repo) {
                cells[repo, default: [:]][environment] = Self.cell(items, environment.name)
            }
        }
        rows = cells.map { Row(repo: $0, cells: $1) }.sorted { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            return a.latest != b.latest ? a.latest > b.latest : a.repo < b.repo
        }
    }

    private static func cell(_ items: [Status.Item], _ environment: String) -> Cell {
        let all = Dictionary(grouping: items) { Status.Line($0.run) }.compactMap { line, items in
            card(items).map { Card(id: Key(repo: line.repo, environment: environment, line: line), item: $0.item, queued: $0.queued) }
        }
        .sorted { ($0.item.run.startedAt, $0.item.id) > ($1.item.run.startedAt, $1.item.id) }
        let open = all.enumerated().filter(\.element.isOpen)
            .sorted { ($0.element.state.rank, $0.offset) < ($1.element.state.rank, $1.offset) }.map(\.element)
        if !open.isEmpty { return Cell(cards: open, rest: all.filter { !$0.isOpen }) }
        // 취소한 실행은 다른 결과가 있으면 앞세우지 않는다.
        let shown = all.first { ![.cancelled, .skipped].contains($0.state) } ?? all.first
        return Cell(cards: shown.map { [$0] } ?? [], rest: all.filter { $0.id != shown?.id })
    }

    /// 같은 줄기에서 도는 실행, 다음 차례의 실행, 마지막 결과 순으로 고른다. 취소한 실행은 앞 결과를 덮지 않는다.
    private static func card(_ items: [Status.Item]) -> (item: Status.Item, queued: Int)? {
        let newest = items.sorted { Status.isNewer($0.run, than: $1.run) }
        let queued = newest.filter { $0.result == .queued }
        if let running = newest.first(where: { $0.result == .running }) { return (running, queued.count) }
        if let next = queued.last { return (next, queued.count - 1) }
        return (newest.first { ![.cancelled, .skipped].contains($0.result) } ?? newest.first).map { ($0, 0) }
    }

    // MARK: - 키보드

    enum Direction { case up, down, left, right }

    func card(_ key: Key?) -> Card? {
        guard let key else { return nil }
        return rows.first { $0.repo == key.repo }?.cards.first { $0.id == key }
    }

    /// 위아래는 같은 칸의 다음 실행, 그다음은 이웃한 줄에서 가장 가까운 칸으로 간다. 좌우는 실행이 있는 옆 칸으로 간다.
    func move(from key: Key?, _ direction: Direction) -> Key? {
        func stack(_ row: Int, _ column: Int) -> [Card] { rows[row].cells[columns[column].environment]?.cards ?? [] }
        func filled(_ row: Int) -> [Int] { columns.indices.filter { !stack(row, $0).isEmpty } }
        guard let key, let row = rows.firstIndex(where: { $0.repo == key.repo }),
              let column = columns.firstIndex(where: { $0.environment.name == key.environment }),
              let index = stack(row, column).firstIndex(where: { $0.id == key }) else {
            let row = direction == .up ? rows.count - 1 : 0
            return rows.isEmpty ? nil : filled(row).first.flatMap { stack(row, $0).first?.id }
        }
        switch direction {
        case .left, .right:
            let next = direction == .left ? filled(row).last { $0 < column } : filled(row).first { $0 > column }
            return next.map { stack(row, $0) }.map { $0[min(index, $0.count - 1)].id } ?? key
        case .up, .down:
            let step = direction == .up ? -1 : 1, cards = stack(row, column)
            if cards.indices.contains(index + step) { return cards[index + step].id }
            guard rows.indices.contains(row + step),
                  let near = filled(row + step).min(by: { abs($0 - column) < abs($1 - column) }) else { return key }
            let next = stack(row + step, near)
            return (step > 0 ? next.first : next.last)?.id
        }
    }
}

/// 설정의 「보일 환경과 순서」를 한 줄씩 켜고 끄고 옮긴다. 저장하는 값은 쉼표로 나눈 글 그대로다.
struct EnvironmentOrder: Equatable {
    struct Row: Identifiable, Equatable {
        /// 환경의 이름. `isFound`가 아니면 아직 어느 환경과도 맞지 않는 글이다.
        var name: String
        var isShown: Bool
        var isFound: Bool
        var id: String { (isFound ? "" : "?") + name.lowercased() }
    }

    /// 보이는 것이 순서대로 먼저 온다.
    private(set) var rows: [Row] = []
    private let automatic: [Row]
    var shownCount: Int { rows.filter(\.isShown).count }

    /// `found`는 자동으로 놓는 순서다.
    init(found: [String], patterns: [String]) {
        // 설정은 대소문자를 가리지 않으므로 `Prod`와 `prod`를 한 줄로 본다.
        var known: Set<String> = []
        automatic = found.filter { known.insert($0.lowercased()).inserted }.map { Row(name: $0, isShown: true, isFound: true) }
        guard !patterns.isEmpty else { rows = automatic; return }
        var left = automatic
        for pattern in patterns {
            let matched = automatic.filter { Glob.matches($0.name, [pattern]) }
            if matched.isEmpty {
                let row = Row(name: pattern, isShown: true, isFound: false)
                if !rows.contains(where: { $0.id == row.id }) { rows.append(row) }
            }
            rows += left.filter(matched.contains)
            left.removeAll(where: matched.contains)
        }
        rows += left.map { Row(name: $0.name, isShown: false, isFound: true) }
    }

    /// 모두 자동 순서로 보이면 빈 글이다. 그래야 나중에 생긴 환경도 보인다.
    var setting: String {
        let shown = rows.filter(\.isShown)
        return shown == automatic ? "" : shown.map { $0.isFound ? Self.literal($0.name) : $0.name }.joined(separator: ", ")
    }

    /// 이름에 든 `*` 같은 글자를 글자 그대로 찾게 한다. 쉼표는 나누는 글자라서 아무 글자로 바꾼다.
    private static func literal(_ name: String) -> String {
        name.map { ch in ch == "," ? "?" : "\\*?[".contains(ch) ? "\\\(ch)" : String(ch) }.joined()
    }

    /// 마지막 하나는 끄지 않는다. 빈 글은 「모두 보이기」라서 뜻이 반대로 바뀐다.
    func canToggle(_ id: String) -> Bool {
        guard let row = rows.first(where: { $0.id == id }) else { return false }
        return !row.isShown || shownCount > 1
    }

    mutating func toggle(_ id: String) {
        guard canToggle(id), let index = rows.firstIndex(where: { $0.id == id }) else { return }
        var row = rows.remove(at: index)
        row.isShown.toggle()
        // 켠 것은 보이는 것의 끝에, 끈 것은 숨긴 것의 처음에 온다.
        if row.isShown || row.isFound { rows.insert(row, at: shownCount) }
    }

    /// 보이는 것끼리만 자리를 바꾼다.
    mutating func move(_ id: String, to target: Int) {
        guard let index = rows.firstIndex(where: { $0.id == id }), rows[index].isShown else { return }
        let row = rows.remove(at: index)
        rows.insert(row, at: min(max(0, target), shownCount))
    }
}
