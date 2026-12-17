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

    static func tier(pushedAt: Date?, runs: [Run], now: Date) -> Tier {
        let pushed = pushedAt.map(now.timeIntervalSince) ?? .infinity
        // 승인을 기다리거나 며칠째 멈춘 실행이 레포를 계속 자주 보게 만들면 안 된다.
        let active = runs.contains {
            !$0.isCompleted && $0.status != "waiting" && now.timeIntervalSince($0.startedAt) < 2 * 3600
        }
        if active || pushed < 600 { return .hot }
        guard let last = runs.lazy.map(\.updatedAt).max() else { return pushed < 86_400 ? .cold : .idle }
        return min(pushed, now.timeIntervalSince(last)) < 86_400 ? .warm : .cold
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
