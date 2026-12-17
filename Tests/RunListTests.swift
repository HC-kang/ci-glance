import Foundation

@MainActor
func runListTests() {
    let monitor = Monitor(demo: true)
    monitor.show(Demo("crowded"))
    let items = monitor.items
    equal("레포 수", monitor.repoNames.count, 124)
    let folded = RunList(items, expanded: [])
    equal("실패와 배포 안 됨을 먼저 보인다", folded.rows.prefix(2).compactMap { row -> RunState? in
        if case let .run(item) = row { return item.state }
        return nil
    }, [.failed, .undeployed])
    equal("묶음마다 수를 보인다", folded.rows.compactMap { row -> Int? in
        if case let .group(_, count) = row { return count }
        return nil
    }, [17, 14])
    equal("지난 실행 생략 수", folded.omitted, items.count - 19 - 100)
    let all = RunList(items, expanded: [.active, .pending])
    equal("펼치면 이전과 같은 실행을 보인다", Set(all.rows.map(\.id).filter {
        if case .run = $0 { return true }
        return false
    }), Set(monitor.shownItems.map { .run($0.id) }))
    equal("아래로 묶음까지 이동한다", folded.move(from: folded.rows[1].id, by: 1), .group(.active))
    equal("접은 실행은 건너뛴다", folded.move(from: .group(.pending), by: -1), .group(.active))
    equal("빈 목록에서 이동한다", RunList([], expanded: []).move(from: nil, by: 1), nil)
    equal("배포 대기 묶음은 최근 실행에 둔다", folded.recentStart, .group(.pending))
    let good = Monitor(demo: true)
    good.show(Demo("good"))
    let quiet = RunList(good.items, expanded: [])
    equal("배포 대기 한 건은 원래 순서에 둔다", quiet.rows.map(\.id), good.items.map { .run($0.id) })
    equal("모두 성공이면 최근 실행으로 시작한다", quiet.recentStart, quiet.rows.first?.id)
    var run = makeRun(1, "success")
    run.title = "Merge pull request #9 from demo/fix/a"
    equal("포크의 PR은 번호와 출처를 남긴다", run.shortTitle, "#9  demo/fix/a")
    run.title = "Merge pull request #9 from maple-works/fix/a"
    equal("같은 조직의 이름은 뺀다", run.shortTitle, "#9  fix/a")
    run.title = "Merge pull request #9"
    equal("다른 제목은 보존한다", run.shortTitle, run.title)
    var prefs = Prefs()
    equal("첫 계정 하나만 자동으로 고른다", prefs.suggestedAccount(["a"]), "a")
    equal("여럿이면 기다린다", prefs.suggestedAccount(["a", "b"]), nil)
    prefs.account = "b"
    equal("기존 계정을 바꾸지 않는다", prefs.suggestedAccount(["a"]), nil)
    prefs.account = ""
    prefs.repos = ["a"]
    prefs.branches = ["main"]
    prefs.mineOnly = true
    check("조건을 고르면 초기화를 보인다", prefs.hasFilters)
    prefs.clearFilters()
    equal("거르기만 지운다", prefs, Prefs())
    prefs.owner = "demo"
    equal("기존 조직에 임의로 연결하지 않는다", prefs.suggestedAccount(["a"]), nil)
}

@MainActor
func priorityTests() {
    let monitor = Monitor(demo: true)
    monitor.show(Demo("failures"))
    let items = monitor.items
    for n in [5, 6, 7] {
        let model = RunList(Array(items.prefix(n)), expanded: [])
        equal("\(n)개일 때 줄 수", model.rows.count, min(n, 6))
        equal("\(n)개일 때 더 보기", model.rows.last?.id, n == 7 ? .group(.more) : .run(items[n-1].id))
    }
    let folded = RunList(items, expanded: [])
    equal("숨긴 상태 이름만 한 번씩 표시한다", folded.title(.more, open: false), "실패, 배포 안 됨, 승인 대기 더 보기")
    if case let .group(.more, count) = folded.rows[5] {
        equal("처음 다섯 건을 뺀다", count, 17)
    } else { check("더 보기 줄이 있다", false) }
    equal("메뉴 막대는 접힌 실패도 센다", monitor.glance.badge.count, 20)
    equal("요약에는 모두 남는다", monitor.glance.text, "실패 20, 도는 중 1, 배포 안 됨 1, 승인 대기 1")
    let open = RunList(items, expanded: [.more])
    equal("펼치면 첫 숨은 줄로 이동한다", open.move(from: .group(.more), by: 1), .run(items[5].id))
}
