import Foundation

/// 응답 머리말의 호출 한도.
struct RateReading: Equatable {
    var limit: Int
    var remaining: Int
    var reset: Date
}

enum Schedule {
    /// 레포를 다시 볼 때까지의 초.
    enum Tier: TimeInterval { case hot = 20, warm = 120, cold = 600, idle = 1800 }

    static let repoListInterval: TimeInterval = 60

    /// 실행이 바뀔 때만 시각을 모은다. 시간 경계와 push 시각은 조회할 때마다 판단한다.
    struct Activity {
        private let updated: Date?
        private let active: Date?

        init(_ runs: [Run]) {
            updated = runs.lazy.map(\.updatedAt).max()
            active = runs.lazy.filter { !$0.isCompleted && $0.status != "waiting" }.map(\.startedAt).max()
        }

        func tier(pushedAt: Date?, now: Date) -> Tier {
            let pushed = pushedAt.map(now.timeIntervalSince) ?? .infinity
            if pushed < 600 || active.map(now.timeIntervalSince) ?? .infinity < 7200 { return .hot }
            guard let updated else { return pushed < 86_400 ? .cold : .idle }
            return min(pushed, now.timeIntervalSince(updated)) < 86_400 ? .warm : .cold
        }
    }

    /// 남은 한도에 따라 간격에 곱할 수. nil이면 한도가 풀릴 때까지 멈춘다.
    /// 마지막 5%는 같은 계정을 쓰는 다른 도구의 몫으로 남긴다.
    static func slowdown(_ rate: RateReading?, now: Date) -> Double? {
        guard let rate, rate.limit > 0, rate.reset > now else { return 1 }
        switch Double(rate.remaining) / Double(rate.limit) {
        case ..<0.05: return nil
        case ..<0.15: return 4
        case ..<0.30: return 2
        default: return 1
        }
    }

    /// 403이나 404가 이어질 때. 세 번까지는 잠깐의 오류로 보고, 그 뒤로 차츰 드물게 본다.
    static func denied(count: Int) -> TimeInterval { count < 3 ? 60 : count < 6 ? 300 : 3600 }

    /// 실패가 이어지면 5초부터 두 배씩 늘려 2분까지 기다린다.
    static func backoff(failures: Int) -> TimeInterval { min(120, 5 * pow(2, Double(min(failures, 6) - 1))) }
}
