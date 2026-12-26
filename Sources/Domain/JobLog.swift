import Foundation

enum JobLog {
    /// 잡 로그에서 실패한 단계의 끝부분만 꺼낸다.
    /// 로그의 시각은 단계의 시각과 초까지만 맞는다. 그래서 같은 초에 끝난 뒷정리 로그는
    /// 마지막 `##[error]` 줄에서 잘라 낸다.
    static func tail(_ text: String, from start: Date?, to end: Date?, lines limit: Int = 40) -> String {
        let format = ISO8601DateFormatter()
        func second(_ date: Date) -> String { String(format.string(from: date).prefix(19)) }
        let from = start.map(second) ?? "", to = end.map(second) ?? "9"
        var all: [Substring] = [], step: [Substring] = [], inside = false
        for raw in text.split(whereSeparator: \.isNewline) {
            var line = raw.first == "\u{FEFF}" ? raw.dropFirst() : raw
            if let space = line.firstIndex(of: " "), isStamp(line[..<space]) {
                let stamp = String(line.prefix(19))
                inside = stamp >= from && stamp <= to
                line = line[line.index(after: space)...]
            }
            all.append(line)
            if inside { step.append(line) }
        }
        var picked = step.isEmpty ? all : step
        if let last = picked.lastIndex(where: { $0.hasPrefix("##[error]") }) { picked = Array(picked[...last]) }
        return picked.suffix(limit).map(clean).joined(separator: "\n")
    }

    private static func isStamp(_ word: Substring) -> Bool {
        word.count >= 20 && word.hasSuffix("Z") && word.first?.isNumber == true && word.dropFirst(10).first == "T"
    }

    private static func clean(_ line: Substring) -> String {
        line.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "##[error]", with: "error: ")
            .replacingOccurrences(of: "##\\[[a-z]+\\]", with: "", options: .regularExpression)
    }
}
