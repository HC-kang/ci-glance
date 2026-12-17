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
    enum Group: String, Hashable {
        case more = "더 보기"
        case active = "도는 중과 차례 대기"
        case pending = "배포 대기"
    }
    enum Key: Hashable { case group(Group), run(Int) }
    enum Row: Identifiable {
        case group(Group, Int)
        case run(Status.Item)

        var id: Key {
            switch self {
            case let .group(group, _): return .group(group)
            case let .run(item): return .run(item.id)
            }
        }
    }
    var rows: [Row] = []
    private(set) var moreStates: [RunState] = []

    func title(_ group: Group, open: Bool) -> String {
        guard group == .more else { return group.rawValue }
        return moreStates.map(\.label).joined(separator: ", ") + (open ? " 접기" : " 더 보기")
    }

    var recentStart: Key?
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

    init(_ items: [Status.Item], expanded: Set<Group>, query: String = "", limit: Int = historyLimit) {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        if !terms.isEmpty {
            // 검색에서는 접힌 실행과 최근 100개 밖의 실행도 찾아 바로 연다.
            rows = items.compactMap { item in
                let run = item.run
                let fields = [run.repo, run.branch, run.workflow, run.title, item.state.label, item.reviewed ? "확인함" : ""]
                return terms.allSatisfy { term in
                    fields.contains { $0.localizedCaseInsensitiveContains(term) }
                } ? .run(item) : nil
            }
            omitted = 0
            return
        }
        let attention = items.prefix(while: \.needsAttention)
        let history = Self.visible(items, limit: limit).dropFirst(attention.count)
        omitted = items.count - attention.count - history.count
        let priority = attention.filter { !$0.isActive }
        rows = priority.prefix(5).map(Row.run)
        let rest = Array(priority.dropFirst(5))
        moreStates = [RunState.failed, .undeployed, .waiting].filter { state in
            rest.contains { $0.state == state }
        }
        append(rest, group: .more, expanded: expanded)
        append(attention.filter(\.isActive), group: .active, expanded: expanded)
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

    private mutating func append(_ items: [Status.Item], group: Group, expanded: Set<Group>) {
        if items.count > 1 {
            rows.append(.group(group, items.count))
            guard expanded.contains(group) else { return }
        }
        rows += items.map(Row.run)
    }

    func move(from key: Key?, by step: Int) -> Key? {
        guard let index = rows.firstIndex(where: { $0.id == key }) else {
            return step > 0 ? rows.first?.id : rows.last?.id
        }
        return rows[min(rows.count - 1, max(0, index + step))].id
    }
}
