import Foundation

extension Run {
    var shortTitle: String {
        let prefix = "Merge pull request #"
        guard title.hasPrefix(prefix) else { return title }
        let parts = title.dropFirst(prefix.count).components(separatedBy: " from ")
        guard parts.count == 2, Int(parts[0]) != nil, !parts[1].isEmpty else { return title }
        // 같은 조직의 브랜치면 줄마다 같은 조직 이름을 뺀다. 포크는 남긴다.
        let owner = (url?.pathComponents.dropFirst().first ?? "") + "/"
        return "#\(parts[0])  \(parts[1].hasPrefix(owner) ? String(parts[1].dropFirst(owner.count)) : parts[1])"
    }
}

/// 화면에서만 묶는다. 상태 판정과 지난 실행의 잡을 읽는 범위는 그대로 둔다.
struct RunList {
    static let historyLimit = 100
    enum Group: Hashable {
        case more, active, pending, moreGaps, ignored
    }
    enum Key: Hashable { case group(Group), run(Int), gap(String) }
    enum Row: Identifiable {
        case group(Group, Int)
        case gap(Gap)
        case run(Status.Item)

        var id: Key {
            switch self {
            case let .group(group, _): return .group(group)
            case let .run(item): return .run(item.id)
            case let .gap(gap): return .gap(gap.id)
            }
        }
    }
    var rows: [Row] = []
    private(set) var moreStates: [RunState] = []

    func title(_ group: Group, open: Bool) -> String {
        switch group {
        case .more:
            let states = moreStates.map(\.label).joined(separator: ", ")
            return open ? L("\(states) 접기", "Hide more: \(states)") : L("\(states) 더 보기", "Show more: \(states)")
        case .active: return open ? L("도는 중과 차례 대기 접기", "Hide more running and queued") : L("도는 중과 차례 대기 더 보기", "Show more running and queued")
        case .pending: return L("배포 대기", "Ready to deploy")
        case .moreGaps: return open ? L("운영에 안 나간 변경 접기", "Hide more not in production") : L("운영에 안 나간 변경 더 보기", "Show more not in production")
        case .ignored: return L("배포와 상관없는 경로만 바뀐 레포", "Only changes that need no deploy")
        }
    }

    var activeStart: Key?
    var attentionStart: Key?
    var recentStart: Key?
    var gapStart: Key?
    let omitted: Int

    // 확인한 실행은 최근 100개 밖에 있어도 시간순으로 남겨 두어야 되돌릴 수 있다.
    static func visible(_ items: [Status.Item], limit: Int = historyLimit) -> [Status.Item] {
        var remaining = limit
        return items.filter { item in
            if item.needsAttention || item.reviewed { return true }
            guard remaining > 0 else { return false }
            remaining -= 1
            return true
        }
    }

    /// 「배포 대기」 실행 중 레포 묶음이 대신 알리는 것을 뺀다. 운영 배포를 판정하지 못하는 레포의 것은 남긴다.
    static func listed(_ items: [Status.Item], covered: Set<String>) -> [Status.Item] {
        covered.isEmpty ? items : items.filter { $0.state != .deployPending || !covered.contains("\($0.run.repo)/\($0.run.branch)") }
    }

    /// `covered`는 운영 배포를 판정한 「레포/브랜치」다.
    init(_ all: [Status.Item], gaps: [Gap] = [], covered: Set<String> = [], expanded: Set<Group>, query: String = "",
         limit: Int = historyLimit) {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        if !terms.isEmpty {
            // 검색에서는 접힌 실행과 최근 100개 밖의 실행도 찾아 바로 연다.
            func matches(_ fields: [String]) -> Bool {
                terms.allSatisfy { term in fields.contains { $0.localizedCaseInsensitiveContains(term) } }
            }
            rows = gaps.filter { gap in
                matches([gap.repo, gap.branch, gap.environment, L("운영 대기", "Overdue"), gap.reviewed ? L("확인함", "Reviewed") : ""]
                    + gap.landings.flatMap { [$0.label, $0.title] })
            }.map(Row.gap)
            rows += all.filter { item in
                let run = item.run
                return matches([run.repo, run.branch, run.workflow, run.title, run.merge?.title ?? "", run.source ?? "", item.state.label, item.reviewed ? L("확인함", "Reviewed") : ""])
            }.map(Row.run)
            omitted = 0
            return
        }
        let items = Self.listed(all, covered: covered)
        let attention = items.prefix(while: \.needsAttention)
        let history = Self.visible(items, limit: limit).dropFirst(attention.count)
        omitted = items.count - attention.count - history.count
        // 도는 것은 끝나기 전에만 쓸모가 있어 맨 위에 펼쳐 둔다. 많으면 다섯 개만 보여 실패가 밀려나지 않게 한다.
        let active = Self.running(attention.filter(\.isActive))
        rows = active.prefix(5).map(Row.run)
        append(Array(active.dropFirst(5)), group: .active, expanded: expanded)
        activeStart = rows.first?.id
        let firstPriority = rows.count
        let priority = attention.filter { !$0.isActive }
        rows += priority.prefix(5).map(Row.run)
        let rest = Array(priority.dropFirst(5))
        moreStates = [RunState.failed, .undeployed, .waiting].filter { state in
            rest.contains { $0.state == state }
        }
        append(rest, group: .more, expanded: expanded)
        if rows.count > firstPriority { attentionStart = rows[firstPriority].id }
        let firstGap = rows.count
        let open = gaps.filter { !$0.reviewed }
        let needed = open.filter { !$0.ignorable }
        rows += needed.prefix(5).map(Row.gap)
        append(needed.dropFirst(5).map(Row.gap), group: .moreGaps, expanded: expanded)
        append(open.filter(\.ignorable).map(Row.gap), group: .ignored, expanded: expanded)
        if rows.count > firstGap { gapStart = rows[firstGap].id }
        let firstRecent = rows.count
        let pending = history.filter { $0.state == .deployPending }
        if pending.count > 1 {
            append(pending, group: .pending, expanded: expanded)
            rows += history.filter { $0.state != .deployPending }.map(Row.run)
        } else {
            rows += history.map(Row.run)
        }
        if !history.isEmpty { recentStart = rows[firstRecent].id }
    }

    /// 도는 것, 차례를 기다리는 것 순으로 놓고, 그 안에서는 운영에 나가는 것이 먼저 온다.
    private static func running(_ items: [Status.Item]) -> [Status.Item] {
        func order(_ item: Status.Item) -> Int {
            (item.state == .running ? 0 : 10) - (item.environments.last?.kind.rawValue ?? -1)
        }
        return items.enumerated().sorted { (order($0.element), $0.offset) < (order($1.element), $1.offset) }.map(\.element)
    }

    private mutating func append(_ items: [Status.Item], group: Group, expanded: Set<Group>) {
        append(items.map(Row.run), group: group, expanded: expanded)
    }

    private mutating func append(_ items: [Row], group: Group, expanded: Set<Group>) {
        if items.count > 1 {
            rows.append(.group(group, items.count))
            guard expanded.contains(group) else { return }
        }
        rows += items
    }

    func move(from key: Key?, by step: Int) -> Key? {
        guard let index = rows.firstIndex(where: { $0.id == key }) else {
            return step > 0 ? rows.first?.id : rows.last?.id
        }
        return rows[min(rows.count - 1, max(0, index + step))].id
    }
}
