import Foundation

/// 모든 시험의 시작점. `scripts/run-tests.sh`가 빌드해 돌린다.
@main
struct TestMain {
    static func main() async {
        setvbuf(stdout, nil, _IOLBF, 0)  // 시험이 멈춰도 어디까지 갔는지 보인다
        Language.isKorean = true  // 언어를 보는 시험만 바꾼다
        statusTests()
        runListTests()
        titleTests()
        boardTests()
        orderTests()
        priorityTests()
        reviewTests()
        hiddenTests()
        alertTests()
        scheduleTests()
        parsingTests()
        await clientTests()
        await monitorTests()
        gapTests()
        await releaseTests()
        await partialTests()
        await environmentTests()
        await noticeTests()
        languageTests()
        await cadenceTests()
        await updateTests()
        await updateEdgeTests()
        await updateNoticeTests()
        print(failures == 0 ? "✓ 시험 \(passed)개가 모두 통과했다" : "✗ 시험 \(failures)개가 실패했다(통과 \(passed)개)")
        exit(failures == 0 ? 0 : 1)
    }
}

nonisolated(unsafe) var failures = 0
nonisolated(unsafe) var passed = 0

func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
    if condition { passed += 1; print("  ✓ \(name)") } else { failures += 1; print("  ✗ \(name) \(detail())") }
}

func equal<T: Equatable>(_ name: String, _ actual: T, _ expected: T) {
    check(name, actual == expected, "\n      나온 값: \(actual)\n      바란 값: \(expected)")
}

// MARK: - 지어낸 자료

let t0 = Date(timeIntervalSince1970: 1_800_000_000)

func makeRun(_ number: Int, _ conclusion: String?, status: String? = nil, repo: String = "orchard-api", branch: String = "main",
             workflow: Int = 1, attempt: Int = 1, event: String = "push", actor: String = "dana", at date: Date = t0) -> Run {
    Run(id: workflow * 1_000_000 + number, attempt: attempt, number: number, workflowID: workflow, workflow: "배포", title: "제목 \(number)",
        repo: repo, branch: branch, event: event, status: status ?? (conclusion == nil ? "in_progress" : "completed"),
        conclusion: conclusion, startedAt: date, updatedAt: date + 60, actor: actor, triggeredBy: actor,
        url: GitHubLink.url("https://github.com/maple-works/\(repo)/actions/runs/\(number)"))
}

func makeJob(_ name: String, _ conclusion: String?) -> Job {
    Job(id: name.hashValue, name: name, status: conclusion == nil ? "in_progress" : "completed", conclusion: conclusion)
}

func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }

/// 시험에만 쓰는 빈 설정. 시험이 끝나면 `clean`으로 지운다.
func scratchDefaults(_ name: String) -> (defaults: UserDefaults, clean: () -> Void) {
    let suite = "ci-glance-\(name)-tests", defaults = UserDefaults(suiteName: suite)!
    let clean = { defaults.removePersistentDomain(forName: suite) }
    clean()
    return (defaults, clean)
}

/// 가짜 GitHub에 붙은 모니터. 상태 페이지도 부르지 않는다.
@MainActor
func fakeMonitor(_ defaults: UserDefaults, now: @escaping () -> Date, token: @escaping () -> String = { "secret-token" }) -> Monitor {
    let monitor = Monitor(defaults: defaults, now: now, token: { _ in token() }, makeClient: FakeGitHub.client)
    monitor.fetchIncidents = { [] }
    return monitor
}
