import Foundation

@MainActor
func runListTests() {
    let monitor = Monitor(demo: true)
    monitor.show(Demo("crowded"))
    let items = monitor.items
    equal("레포 수", monitor.repoNames.count, 124)
    func matches(_ query: String) -> [String] {
        RunList(items, expanded: [], query: query).rows.compactMap {
            if case let .run(item) = $0 { return item.run.repo }
            return nil
        }
    }
    equal("접힌 실행도 레포와 워크플로로 찾는다", matches("MODULE-001 검사"), ["module-001"])
    equal("100개 밖의 실행도 제목으로 찾는다", matches("설치 안내"), ["harbor-docs"])
    equal("PR 번호와 브랜치를 함께 찾는다", matches("#127 develop"), ["module-119"])
    equal("없는 검색어는 빈 목록을 돌려준다", matches("not-matched"), [])
    let folded = RunList(items, expanded: [])
    equal("실패와 배포 안 됨을 먼저 보인다", folded.rows.prefix(2).compactMap { row -> RunState? in
        if case let .run(item) = row { return item.state }
        return nil
    }, [.failed, .undeployed])
    equal("묶음마다 수를 보인다", folded.rows.compactMap { row -> Int? in
        if case let .group(_, count) = row { return count }
        return nil
    }, [12, 14])
    equal("지난 실행 생략 수", folded.omitted, items.count - 19 - 100)
    equal("더 보면 남은 실행이 모두 나온다", RunList(items, expanded: [], limit: 200).omitted, 0)
    equal("확인한 것이 없으면 비어 있다", monitor.reviewedItems.count, 0)
    for item in items.filter(\.canReview) { monitor.toggleReview(item) }
    equal("확인한 실행을 모아 본다", monitor.reviewedItems.map(\.state), [.failed, .undeployed])
    equal("확인함으로 검색한다", RunList(monitor.items, expanded: [], query: "확인함").rows.count, 2)
    for item in monitor.reviewedItems { monitor.toggleReview(item) }
    equal("모두 되돌린다", monitor.items, items)
    let all = RunList(items, expanded: [.active, .pending])
    equal("펼치면 이전과 같은 실행을 보인다", Set(all.rows.map(\.id).filter {
        if case .run = $0 { return true }
        return false
    }), Set(monitor.shownItems.map { .run($0.id) }))
    equal("구역의 시작", [folded.attentionStart, folded.activeStart], [folded.rows[0].id, folded.rows[2].id])
    equal("아래로 묶음까지 이동한다", folded.move(from: folded.rows[6].id, by: 1), .group(.active))
    equal("접은 실행은 건너뛴다", folded.move(from: .group(.pending), by: -1), .group(.active))
    equal("빈 목록에서 이동한다", RunList([], expanded: []).move(from: nil, by: 1), nil)
    equal("배포 대기 묶음은 최근 실행에 둔다", folded.recentStart, .group(.pending))
    let good = Monitor(demo: true)
    good.show(Demo("good"))
    let quiet = RunList(good.items, expanded: [])
    equal("배포 대기 한 건은 원래 순서에 둔다", quiet.rows.map(\.id), good.items.map { .run($0.id) })
    equal("모두 성공이면 최근 실행으로 시작한다", quiet.recentStart, quiet.rows.first?.id)
    equal("도는 것과 볼 것이 없으면 그 구역도 없다", [quiet.activeStart, quiet.attentionStart], [nil, nil])
    var run = makeRun(1, "success")
    run.title = "Merge pull request #9 from demo/fix/a"
    equal("포크의 PR은 번호와 출처를 남긴다", run.shortTitle, "#9  demo/fix/a")
    run.title = "Merge pull request #9 from maple-works/fix/a"
    equal("같은 조직의 이름은 뺀다", run.shortTitle, "#9  fix/a")
    run.title = "Merge pull request #9"
    equal("다른 제목은 보존한다", run.shortTitle, run.title)
    let oldPrefs = Prefs(account: "one", owner: "space", repos: ["api"], branches: ["main"], reviews: ["2:1": t0])
    let changed = oldPrefs.connecting(account: "two", owner: "next")
    equal("계정과 조직을 한 번에 바꾸고 옛 조직의 조건만 지운다", changed,
          Prefs(account: "two", owner: "next", reviews: ["2:1": t0]))
    equal("조직을 고르기 전까지 기존 연결을 유지한다", oldPrefs.account, "one")
    equal("같은 조직은 거르기 조건을 보존한다", oldPrefs.connecting(account: "two", owner: "space").repos, ["api"])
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
    equal("도는 실행은 실패 다음에 펼쳐 둔다", folded.rows[6].id, folded.activeStart)
    let open = RunList(items, expanded: [.more])
    equal("펼치면 첫 숨은 줄로 이동한다", open.move(from: .group(.more), by: 1), .run(items[5].id))
}

@MainActor
func reviewTests() {
    let suite = "test-review-\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let demo = Monitor(defaults: defaults, demo: true)
    demo.show(Demo("crowded"))
    let original = Set(demo.shownItems.map(\.id))
    let failure = demo.items[0], missing = demo.items.first { $0.state == .undeployed }!
    demo.toggleReview(failure)
    demo.toggleReview(missing)
    let reviewed = demo.items.filter(\.reviewed)
    equal("실패와 배포 안 됨만 확인한다", reviewed.map(\.state), [.failed, .undeployed])
    equal("확인한 항목만 있으면 확인한 수를 합친다", Glance(summary: .init(reviewed)).text, "새로 볼 것이 없습니다, 확인함 2")
    equal("확인한 실행을 제외하고 센다", demo.glance.text, "도는 중 17, 확인함 2")
    equal("확인한 실패는 메뉴 막대 수에서 뺀다", demo.glance.badge.count, 17)
    equal("확인해도 잡을 읽는 범위가 같다", Set(demo.shownItems.map(\.id)), original)
    check("데모는 설정에 저장하지 않는다", defaults.data(forKey: "prefs") == nil)
    demo.toggleReview(demo.items.first { $0.id == failure.id }!)
    equal("되돌리면 실패가 맨 앞으로 돌아온다", demo.items.first, failure)
    demo.toggleReview(demo.items.first { $0.isActive }!)
    equal("도는 실행은 확인할 수 없다", demo.prefs.reviews.count, 1)

    let bad = makeRun(1, "failure", at: t0)
    var prefs = Prefs()
    prefs.reviews[bad.reviewKey] = t0
    func items(_ runs: [Run]) -> [Status.Item] {
        Status.items(runs, jobs: [:], rule: prefs.deployRule, reviews: prefs.reviews)
    }
    let only = Status.Summary(items([bad]))
    let glance = Glance(summary: only)
    equal("확인한 실패를 성공으로 표시하지 않는다", glance.text, "새로 볼 것이 없습니다, 확인함 1")
    equal("확인함 그림은 성공과 다르다", glance.badge.mark, .reviewed)
    equal("연결이 끊겨도 확인한 수를 남긴다", Glance(summary: only, lost: true).text, "새 정보를 받지 못하고 있습니다, 확인함 1")
    equal("일부 레포를 확인하지 못하면 물음표를 유지한다", Glance(summary: only, unsureRepos: 1).badge.mark, .unsure)
    let next = items([bad, makeRun(2, "failure")])
    check("새 실패를 먼저 보인다", next[0].needsAttention && !next[1].canReview)
    check("다시 돌린 시도는 따로 센다", items([makeRun(1, "failure", attempt: 2)])[0].needsAttention)
    check("승인 대기는 확인할 수 없다", !items([makeRun(3, nil, status: "waiting")])[0].canReview)
    let long = items([bad] + (2...103).map { makeRun($0, "success", branch: "other", at: t0 + Double($0)) })
    equal("100개 밖의 확인한 실행도 시간순으로 남긴다", RunList.visible(long).last?.id, bad.id)
    equal("확인한 실행은 100개를 차지하지 않는다", RunList.visible(long).count, 101)
    let old = Data(#"{"account":"demo","owner":"space","notify":false,"windowDays":10}"#.utf8)
    equal("옛 설정을 읽으면 다른 값을 유지한다", Prefs.decode(old), Prefs(account: "demo", owner: "space", windowDays: 10, notify: false))
    prefs.reviews["2:1"] = t0 + 1
    prefs.save(defaults)
    let restored = Monitor(defaults: defaults, now: { t0 + 31 * 86400 })
    equal("31일이 지난 기록만 지운다", restored.prefs.reviews, ["2:1": t0 + 1])
    equal("다시 켜도 삭제한 기록이 돌아오지 않는다", Prefs.load(defaults), restored.prefs)
}

@MainActor
func hiddenTests() {
    let monitor = Monitor(demo: true)
    monitor.show(Demo("good"))
    let run = monitor.items.first!.run
    monitor.prefs.hide(run)
    monitor.prefs.hide(run)
    equal("같은 줄기를 한 번만 숨긴다", monitor.prefs.hidden.count, 1)
    check("숨긴 줄기는 목록에서 빠진다", !monitor.items.contains { $0.id == run.id })
    check("숨기지 않은 실행이 성공해도 모두 성공이라고 표시하지 않는다", monitor.glance.badge.mark == .hidden && !monitor.glance.text.contains("모두 성공"))
    var changed = run
    changed.id += 1
    changed.attempt += 1
    check("새 실행과 재시도도 숨긴다", monitor.prefs.hiddenKeys.contains(Status.Line(changed)))
    for key in [\Run.repo, \Run.branch, \Run.event] {
        var other = run
        other[keyPath: key] = "pull_request"
        check("레포, 브랜치, PR 구분이 다르면 숨기지 않는다", !monitor.prefs.hiddenKeys.contains(Status.Line(other)))
    }
    changed.workflowID += 1
    check("워크플로가 다르면 숨기지 않는다", !monitor.prefs.hiddenKeys.contains(Status.Line(changed)))
    let original = monitor.prefs
    let data = try! JSONEncoder().encode(original)
    equal("안 보기를 다시 읽는다", Prefs.decode(data), original)
    monitor.prefs.owner = "another"
    check("다른 조직의 같은 이름에 적용하지 않는다", monitor.prefs.hidden.isEmpty)
    monitor.prefs.owner = original.owner
    monitor.prefs.restore(Status.Line(run))
    equal("다시 보면 성공 판정이 돌아온다", monitor.glance, .good)
    let saved = Data(#"{"owner":"demo","account":"acct","reviews":{"1:2":123},"repos":["api"]}"#.utf8)
    let old = Prefs.decode(saved)
    equal("옛 설정에서 계정과 조직을 유지한다", [old?.account, old?.owner], ["acct", "demo"])
    equal("옛 확인 기록과 레포를 유지한다", old?.reviews["1:2"], Date(timeIntervalSinceReferenceDate: 123))
    equal("옛 레포를 유지한다", old?.repos, ["api"])
}
