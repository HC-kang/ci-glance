import Foundation

/// 병합 커밋의 메시지에서 읽은 것. 실행 제목은 병합 커밋의 첫 줄뿐이고 길면 잘려 있어, 무엇을 바꿨는지 알 수 없다.
struct MergeNote: Equatable {
    var number: Int?
    /// PR 제목. PR 없이 병합했으면 없다.
    var title: String?
    /// 병합한 브랜치. PR이면 앞에 조직이나 포크의 이름이 붙는다.
    var source: String

    init?(message: String) {
        let lines = message.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let first = lines.first else { return nil }
        let prefix = "Merge pull request #"
        if first.hasPrefix(prefix) {
            let parts = first.dropFirst(prefix.count).components(separatedBy: " from ")
            guard parts.count == 2, let number = Int(parts[0]), !parts[1].isEmpty else { return nil }
            self.number = number
            title = lines.dropFirst().first
            source = parts[1]
            return
        }
        for prefix in ["Merge branch '", "Merge remote-tracking branch 'origin/"] where first.hasPrefix(prefix) {
            source = String(first.dropFirst(prefix.count).prefix { $0 != "'" })
            if !source.isEmpty { return }
        }
        return nil
    }
}

extension Run {
    /// 병합한 브랜치. 같은 조직의 브랜치면 조직 이름을 뺀다. 포크는 남긴다.
    var source: String? {
        guard let merge else { return nil }
        let owner = (url?.pathComponents.dropFirst().first ?? "") + "/"
        return merge.number != nil && merge.source.hasPrefix(owner) ? String(merge.source.dropFirst(owner.count)) : merge.source
    }

    /// 무엇을 바꾼 실행인가. `feat(api): `처럼 앞에 붙는 갈래는 좁은 줄에서 제목을 가리므로 뺀다.
    var headline: String {
        let text: String
        if let title = merge?.title {
            text = title
        } else if let source, merge?.number == nil {
            text = L("\(source) 병합", "Merge \(source)")
        } else {
            text = shortTitle
        }
        let bare = text.replacingOccurrences(of: #"^[a-z]+(\([^)]*\))?!?: +"#, with: "", options: .regularExpression)
        return bare.isEmpty ? workflow : bare
    }

    /// 왜 돌았는가.
    var cause: String {
        if let number = merge?.number { return L("PR #\(number) 병합", "PR #\(number) merged") }
        switch event {
        case "pull_request", "pull_request_target": return L("PR 검사", "PR check")
        case "merge_group": return L("병합 대기열", "Merge queue")
        case "workflow_dispatch": return L("손으로 시작", "Started manually")
        case "schedule": return L("예약", "Scheduled")
        case "push": return L("푸시", "Push")
        default: return event
        }
    }
}
