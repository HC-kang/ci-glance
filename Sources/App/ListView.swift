import SwiftUI

struct ListView: View {
    @ObservedObject var monitor: Monitor
    var openSettings: (SettingsPage?) -> Void
    var openLink: (URL) -> Void
    var installUpdate: () -> Void = {}
    @Environment(\.colorScheme) private var scheme
    @State private var expanded: Set<RunList.Group> = []
    @State private var selection: RunList.Key?
    @State private var picking: Picking?
    @State private var query = ""
    @State private var showSearch = false
    @State private var shortcuts = false
    @FocusState private var searchFocused: Bool
    private var filtering: Bool { !query.trimmed.isEmpty }
    private var showsBoard: Bool { monitor.prefs.showsBoard && !filtering }

    @State private var undoLine: Status.Line?
    enum Picking { case repos, branches, hidden, reviewed }

    var body: some View {
        let model = keyboardList
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                header
                if monitor.prefs.isConfigured {
                    notices
                    filters
                    if monitor.prefs.hasFilters { filterScope }
                    if showSearch && picking == nil { searchBar(model.rows.count) }
                }
            }
            if monitor.prefs.isConfigured {
                Divider()
                switch picking {
                case .repos: PickList(title: L("레포", "Repos"), names: monitor.repoNames, picked: $monitor.prefs.repos) { picking = nil }
                case .branches: PickList(title: L("브랜치", "Branches"), names: monitor.branchNames, picked: $monitor.prefs.branches) { picking = nil }
                case .hidden: hiddenList
                case .reviewed: reviewedList
                // 검색 결과는 어느 화면에서 찾든 목록으로 보인다.
                case nil:
                    if showsBoard {
                        BoardView(monitor: monitor, keysEnabled: !searchFocused, openLink: openLink, hide: { monitor.prefs.hide($0); undoLine = Status.Line($0) },
                                  openSettings: { openSettings(.environments) })
                    } else {
                        list(model)
                    }
                }
            } else {
                welcome
            }
            Divider()
            if let recent = monitor.prefs.hidden.first, recent.line == undoLine, picking == nil {
                HStack {
                    Text(L("\(recent.title) 실행을 계속 숨깁니다", "\(recent.title) stays hidden")).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button(L("되돌리기", "Undo")) { restore(recent.line) }.keyboardShortcut("z")
                    Button { undoLine = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).accessibilityLabel(L("안내 닫기", "Dismiss"))
                }
                .strip()
            }
            if picking == nil { updateBanner }
            footer(hasItems: !model.rows.isEmpty)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(width: 660, height: 640)
    }

    // MARK: - 머리

    private func headline(_ glance: Glance) -> Glance {
        if case let .hidden(_, other) = glance, case .busy = headline(other) { return headline(other) }
        if case let .reviewed(_, .some(other)) = glance, case .busy = other { return other }
        return glance
    }

    private func reviewedCount(_ glance: Glance) -> Int? {
        if case let .hidden(_, other) = glance { return reviewedCount(other) }
        if case let .reviewed(count, .some(other)) = glance, case .busy = other { return count }
        return nil
    }

    private var waitingText: String {
        let pending = Status.Summary(RunList.listed(monitor.items, covered: monitor.coveredBranches)).deployPending
        return Term.counts([(RunState.deployPending.label, pending), (L("운영에 안 나간 레포", "Not in production"), monitor.freshCount)])
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: Style.tight) {
                let glance = monitor.glance
                if case let .busy(failed, running, undeployed, waiting, unsure, overdue) = headline(glance) {
                    let counts: [(String, Int, Color)] = [
                        (RunState.failed.label, failed, Style.ink(.failed, scheme)),
                        (RunState.undeployed.label, undeployed, Style.ink(.undeployed, scheme)),
                        (RunState.waiting.label, waiting, Style.ink(.waiting, scheme)),
                        (Term.overdue, overdue, Style.ink(.undeployed, scheme)),
                        (RunState.running.label, running, .primary),
                        (Term.newMerges, monitor.mergedCount, Style.secondary),
                        (L("확인 못 한 레포", "Unchecked"), unsure, Style.secondary)
                    ]
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) {
                            ForEach(counts.indices, id: \.self) { i in
                                let (label, count, color) = counts[i]
                                if count > 0 {
                                    HStack(alignment: .firstTextBaseline, spacing: Style.tight) {
                                        Text(label).font(Style.detail)
                                        Text("\(count)").font(Style.count).monospacedDigit()
                                            .foregroundColor(color)
                                    }
                                    .fixedSize()
                                }
                            }
                        }
                        Text(headline(glance).text).font(Style.heading).fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(glance.text + (monitor.mergedCount > 0 ? ", \(Term.newMerges) \(monitor.mergedCount)" : ""))
                    .accessibilityAddTraits(.isHeader)
                } else {
                    HStack(spacing: Style.gap) {
                        if glance == .good { StatusGlyph(state: .success) }
                        // 수동 배포 브랜치는 배포를 기다리는 것이 정상이지만, 배포까지 끝났다고 읽히면 안 된다.
                        let waiting = glance == .good ? waitingText : ""
                        Text(waiting.isEmpty ? glance.text : L("실행은 모두 성공했습니다", "All runs passed") + ", " + waiting).font(Style.title)
                            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    }
                }
                if monitor.prefs.isConfigured {
                    HStack(spacing: 6) {
                        if let count = reviewedCount(glance) {
                            Text("\(Term.reviewed) \(count)").fixedSize().accessibilityHidden(true)
                            Divider().frame(height: 10)
                        }
                        Text(monitor.prefs.owner).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Text(L("레포 \(monitor.pickedCount)개", plural(monitor.pickedCount, "repo"))).fixedSize()
                        if let time = monitor.infoTime {
                            Divider().frame(height: 10)
                            Text(monitor.isLost ? Format.asOf(time) : L("\(Format.time(time)) 확인", "Checked \(Format.time(time))"))
                                .fixedSize().foregroundColor(monitor.isLost ? .primary : Style.secondary)
                        }
                    }
                    .font(Style.caption).foregroundColor(Style.secondary)
                }
            }
            Spacer(minLength: 0)
            if monitor.isChecking { ProgressView().controlSize(.small).accessibilityLabel(L("확인하는 중", "Checking")) }
            if monitor.prefs.isConfigured { iconButton(L("지금 확인", "Check now"), "arrow.clockwise") { monitor.refreshNow() } }
            iconButton(L("설정", "Settings"), "gearshape") { openSettings(nil) }
        }
        .buttonStyle(ToolButton())
        .padding(.horizontal, Style.inset).padding(.vertical, 12)
    }

    private func iconButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }.help(title).accessibilityLabel(title)
    }

    private func incidentText(_ incident: Incident) -> String {
        let name = String(incident.name.prefix(80))
        guard let time = incident.started.flatMap(GitHubClient.date).map(Format.time) else {
            return L("GitHub Actions에 장애가 있습니다(\(name)). 실패나 대기가 이 때문일 수 있습니다.",
                     "GitHub Actions has an incident (\(name)). It may be why runs fail or wait.")
        }
        return L("\(time)부터 GitHub Actions에 장애가 있습니다(\(name)). 실패나 대기가 이 때문일 수 있습니다.",
                 "GitHub Actions has had an incident since \(time) (\(name)). It may be why runs fail or wait.")
    }

    @ViewBuilder private var notices: some View {
        if let incident = monitor.incident { Notice(text: incidentText(incident)) }
        if let notice = monitor.trouble?.notice { Notice(text: notice.text, action: notice.action, run: act) }
        if monitor.trouble == nil, let rate = monitor.usage.rate, (Schedule.slowdown(rate, now: Date()) ?? 4) > 1 {
            Notice(text: L("GitHub 호출 한도가 \(rate.limit)번 중 \(rate.remaining)번 남아 확인 간격을 늘렸습니다. \(Format.time(rate.reset))에 풀립니다.", "\(rate.remaining) of \(rate.limit) GitHub requests left, so checks are less frequent. Resets at \(Format.time(rate.reset))."))
        }
        if monitor.ssoPartial { Notice(text: L("SSO 승인을 받지 않아 빠진 레포가 있습니다.", "Some repos are missing because SSO access is not authorized.")) }
        let denied = monitor.deniedRepos
        if !denied.isEmpty { repoNotice(L("볼 권한이 없는 레포", "Repos you can't access"), denied) }
        let unsure = monitor.unsureRepos.filter { !denied.contains($0) }
        if !unsure.isEmpty, !monitor.isLost { repoNotice(L("새로 확인하지 못한 레포", "Repos not checked recently"), unsure) }
        let releases = monitor.unsureReleases
        if !releases.isEmpty, !monitor.isLost {
            repoNotice(L("운영 배포를 확인하지 못한 레포", "Production deployments not checked"), releases, note: L(". 토큰에 Deployments와 Contents 읽기 권한이 있는지 확인해 주세요.", ". Check that the token can read Deployments and Contents."))
        }
    }

    private func repoNotice(_ title: String, _ names: [String], note: String = "") -> some View {
        Notice(text: title + L(" \(names.count)개: ", " (\(names.count)): ") + names.prefix(3).joined(separator: ", ") + (names.count > 3 ? L(" 등", " and more") : "") + note)
            .help(names.joined(separator: "\n"))
    }

    private func act(_ action: Notice.Action) {
        switch action {
        case .settings: openSettings(.account)
        case .retry: monitor.refreshNow()
        case let .open(url): openLink(url)
        }
    }

    private func closeSearch() {
        query = ""
        searchFocused = false
        showSearch = false
    }

    private func searchBar(_ count: Int) -> some View {
        HStack(spacing: Style.gap) {
            Image(systemName: "magnifyingglass").foregroundColor(Style.secondary).accessibilityHidden(true)
            TextField(L("레포, 브랜치, 워크플로, 제목, PR 번호", "Repo, branch, workflow, title, PR number"), text: $query)
                .textFieldStyle(.plain).focused($searchFocused)
                .accessibilityLabel(L("실행 검색", "Search runs"))
                .onAppear { DispatchQueue.main.async { searchFocused = true } }
                .onChange(of: query) { _ in selection = nil }
                .onExitCommand(perform: closeSearch)
                .onSubmit {
                    searchFocused = false
                    selection = keyboardList.rows.first?.id
                }
            if filtering {
                Text(L("검색 결과 \(count)개", "\(count) found")).font(Style.caption).monospacedDigit().foregroundColor(Style.secondary).fixedSize()
            }
            Button(action: closeSearch) { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain).foregroundColor(Style.secondary).accessibilityLabel(L("검색 닫기", "Close search"))
        }
        .padding(.horizontal, 10).frame(height: 30)
        .card(Style.surface)
        .overlay(RoundedRectangle(cornerRadius: Style.radius).stroke(searchFocused ? Color.accentColor : .secondary.opacity(0.3)))
        .padding(.horizontal, Style.inset).padding(.bottom, 10)
    }

    private var filters: some View {
        HStack(spacing: Style.gap) {
            Picker(L("보기", "View"), selection: $monitor.prefs.showsBoard) {
                Text(L("목록", "List")).tag(false)
                Text(L("환경별", "Environments")).tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize().padding(.horizontal, Style.gap)
            Button {
                picking = nil
                if showSearch { searchFocused = true }
                showSearch = true
            } label: { Label(L("검색", "Search"), systemImage: "magnifyingglass").fixedSize() }
            .keyboardShortcut("f").buttonStyle(ToolButton(active: showSearch))
            .accessibilityLabel(L("실행 검색", "Search runs")).help(L("실행 검색 (⌘F)", "Search runs (⌘F)"))
            filterButton(L("레포", "Repos"), monitor.prefs.repos, .repos)
            filterButton(L("브랜치", "Branches"), monitor.prefs.branches, .branches)
            Spacer(minLength: 4)
            Toggle(isOn: $monitor.prefs.mineOnly) {
                Label(L("내 실행만", "My runs"), systemImage: "person.crop.circle")
            }.toggleStyle(.button).buttonStyle(ToolButton(active: monitor.prefs.mineOnly)).help(scopeHelp)
        }
        .controlSize(.small)
        .padding(.horizontal, Style.gap).padding(.bottom, Style.gap)
    }

    private var scopeHelp: String { L("목록과 알림의 범위를 함께 줄입니다", "Limits both the list and the notifications") }

    /// 레포, 브랜치, 내 실행만은 목록과 함께 알림 범위도 줄인다. 검색은 줄이지 않는다.
    private var filterScope: some View {
        HStack(spacing: Style.gap) {
            Image(systemName: "bell").accessibilityHidden(true)
            Text(L("알림도 이 범위의 실행만 받습니다.", "Notifications are limited to this filter too."))
            Spacer(minLength: 4)
            Button(L("범위 초기화", "Clear filters")) { monitor.prefs.clearFilters() }.buttonStyle(.link)
        }
        .font(Style.caption).foregroundColor(Style.secondary)
        .padding(.horizontal, Style.inset).padding(.bottom, Style.gap)
    }

    private func filterButton(_ title: String, _ picked: Set<String>, _ target: Picking) -> some View {
        let value = picked.isEmpty ? L("모두", "all") : picked.count == 1 ? picked.first! : L("\(picked.count)개", "\(picked.count)")
        return Button { toggle(target) } label: {
            HStack(spacing: Style.tight) {
                Image(systemName: target == .repos ? "shippingbox" : "arrow.triangle.branch")
                Text(picked.isEmpty ? title : picked.count == 1 ? value : "\(title) \(value)").lineLimit(1).truncationMode(.middle)
                Image(systemName: picking == target ? "chevron.up" : "chevron.down").imageScale(.small)
            }
            .frame(maxWidth: 104, alignment: .leading).fixedSize(horizontal: picked.isEmpty, vertical: true)
        }
        .buttonStyle(ToolButton(active: !picked.isEmpty || picking == target))
        .accessibilityLabel(L("\(title) 거르기, \(value)", "Filter \(title.lowercased()), \(value)")).help(scopeHelp)
    }

    // MARK: - 목록

    @ViewBuilder private func emptyHeading(_ symbol: String, _ text: String, color: Color = Style.secondary) -> some View {
        Image(systemName: symbol).font(Style.emptySymbol).foregroundColor(color).accessibilityHidden(true)
        Text(text).font(Style.heading)
    }

    @ViewBuilder private func list(_ model: RunList) -> some View {
        let lost = monitor.isLost
        if model.rows.isEmpty {
            VStack(spacing: 6) {
                Spacer()
                if filtering {
                    emptyHeading("magnifyingglass", L("검색어와 일치하는 실행이 없습니다", "No matching runs"))
                    if monitor.prefs.hasFilters {
                        Text(L("레포, 브랜치, 내 실행 필터가 적용된 목록에서 찾습니다.", "The repo, branch and My runs filters also apply to search.")).font(Style.detail).foregroundColor(Style.secondary)
                        Button(L("필터를 풀고 다시 찾기", "Search without filters")) { monitor.prefs.clearFilters() }
                    }
                    Button(L("검색 지우기", "Clear search")) { query = ""; searchFocused = true }
                } else if monitor.isLoading, !monitor.isLost {
                    ProgressView()
                    Text(L("실행을 불러오는 중입니다", "Loading runs")).foregroundColor(Style.secondary)
                } else if monitor.isLost {
                    emptyHeading("icloud.slash", L("아직 불러온 실행이 없습니다", "No runs loaded yet"))
                } else {
                    emptyHeading("tray", L("최근 \(monitor.prefs.windowDays)일 동안 조건에 맞는 실행이 없습니다", "No matching runs in the last \(plural(monitor.prefs.windowDays, "day"))"))
                    if !monitor.prefs.hidden.isEmpty {
                        Button(L("숨긴 실행 보기", "Show hidden runs")) { picking = .hidden }
                    }
                    if monitor.prefs.hasFilters {
                        Button(L("모든 실행 보기", "Show all runs")) { monitor.prefs.clearFilters() }
                    }
                }
                Spacer()
            }
            .frame(maxWidth: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(model.rows) { row in
                            VStack(alignment: .leading, spacing: 0) {
                                if filtering {
                                    if row.id == model.rows.first?.id { sectionTitle(L("검색 결과", "Search results")) }
                                } else if row.id == model.activeStart {
                                    sectionTitle(L("지금 도는 것", "Running now"))
                                } else if row.id == model.gapStart {
                                    sectionTitle(L("운영에 안 나간 변경", "Not in production")).help(L("마지막으로 성공한 운영 배포와 배포하는 브랜치를 비교합니다", "Compares the last successful production deployment with the branch it was deployed from"))
                                } else if row.id == model.recentStart {
                                    sectionTitle(L("최근 실행", "Recent runs"))
                                } else if row.id == model.attentionStart {
                                    sectionTitle(L("먼저 볼 것", "Needs attention"))
                                }
                                Group {
                                    switch row {
                                    case let .group(group, count):
                                        let open = expanded.contains(group)
                                        let title = model.title(group, open: open)
                                        Button {
                                            selection = row.id
                                            expanded.toggle(group)
                                        } label: {
                                            HStack(spacing: 6) {
                                                Chevron(isOpen: open)
                                                StatusGlyph(state: glyph(group, model))
                                                Text(title).fontWeight(.medium).padding(.leading, 4)
                                                Spacer()
                                                Text(L("\(count)개", "\(count)")).font(Style.label).monospacedDigit().foregroundColor(Style.secondary)
                                            }
                                            .padding(.leading, 8).padding(.trailing, 14).padding(.vertical, 7).contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .card()
                                        .accessibilityLabel(L("\(title) \(count)개", "\(title), \(count)"))
                                        .accessibilityValue(open ? L("펼쳐짐", "Expanded") : L("접힘", "Collapsed"))
                                    case let .gap(gap):
                                        GapRow(gap: gap, overdue: !gap.reviewed && monitor.isOverdue(gap),
                                               reason: monitor.expandedGaps.contains(gap.id) ? monitor.reason(gap) : nil,
                                               isOpen: monitor.expandedGaps.contains(gap.id),
                                               selected: selection == row.id, openLink: openLink,
                                               toggle: { selection = row.id; monitor.expandedGaps.toggle(gap.id) }, review: { review(gap) })
                                    case let .run(item):
                                        RunRow(monitor: monitor, item: item,
                                               isOpen: monitor.expanded.contains(item.id), lost: lost,
                                               time: timeLabel(item.run), openLink: openLink, selected: selection == row.id,
                                               hide: { hide(item.run) }, select: { selection = row.id })
                                            .equatable()
                                    }
                                }
                                .background(selection == row.id ? Style.selection : .clear)
                                .clipShape(RoundedRectangle(cornerRadius: Style.radius, style: .continuous))
                            }
                            .padding(.horizontal, Style.gap).padding(.bottom, 2)
                            .accessibilityAddTraits(selection == row.id ? .isSelected : [])
                        }
                        if model.omitted > 0 {
                            // 끝에 닿으면 이어서 보인다. 늘린 뒤에도 끝이 보이면 다시 늘리도록 id를 바꾼다.
                            Color.clear.frame(height: 1).id(model.omitted)
                                .onAppear { monitor.historyLimit += RunList.historyLimit }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .background(Style.surface)
                .onChange(of: selection) { if let key = $0 { proxy.scrollTo(key) } }
                .background { if !searchFocused { keys } }
            }
            .opacity(lost ? 0.75 : 1)
        }
    }

    private func timeLabel(_ run: Run) -> String {
        if let state = monitor.watched[run.repo], state.failures > 0 || monitor.isUnsure(state),
           let time = state.checkedAt {
            return Format.asOf(time)
        }
        return Format.time(run.startedAt)
    }

    private func toggle(_ target: Picking) { picking = picking == target ? nil : target }

    private func glyph(_ group: RunList.Group, _ model: RunList) -> RunState {
        switch group {
        case .more: return model.moreStates.first ?? .failed
        case .active: return .running
        case .pending: return .deployPending
        case .moreGaps: return .undeployed
        case .ignored: return .success
        }
    }

    /// 확인하거나 숨긴 줄을 따라가지 않고 그 자리에 올라온 다음 줄을 골라 이어서 볼 수 있게 한다.
    private func selectNext(after key: RunList.Key, _ change: () -> Void) {
        let index = keyboardList.rows.firstIndex { $0.id == key }
        change()
        let rows = keyboardList.rows
        selection = index.flatMap { rows.isEmpty ? nil : rows[min($0, rows.count - 1)].id }
    }

    private func review(_ gap: Gap) {
        selectNext(after: .gap(gap.id)) { monitor.toggleReview(gap) }
    }

    // SwiftUI가 단축키의 클로저를 재사용해도 이동한 줄과 펼친 묶음을 기준으로 찾는다.
    private var keyboardList: RunList {
        RunList(monitor.items, gaps: monitor.gaps, covered: monitor.coveredBranches, expanded: expanded, query: query,
                limit: monitor.historyLimit)
    }

    private var selectedRow: RunList.Row? { keyboardList.rows.first { $0.id == selection } }

    // macOS 13에서도 키보드 탐색 설정과 관계없이 목록 안에서 동작한다.
    private var keys: some View {
        HStack {
            Button(Wording.hide) {
                if case let .run(item) = selectedRow { hide(item.run) }
            }.keyboardShortcut("k", modifiers: [.command, .shift])
            Button(L("확인함 전환", "Toggle reviewed")) {
                switch selectedRow {
                case let .gap(gap): review(gap)
                case let .run(item) where item.canReview: selectNext(after: .run(item.id)) { monitor.toggleReview(item) }
                default: break
                }
            }.keyboardShortcut("k", modifiers: .command)
            Button(L("다음 실행", "Next run")) { selection = keyboardList.move(from: selection, by: 1) }.keyboardShortcut(.downArrow, modifiers: [])
            Button(L("이전 실행", "Previous run")) { selection = keyboardList.move(from: selection, by: -1) }.keyboardShortcut(.upArrow, modifiers: [])
            ForEach([KeyEquivalent.rightArrow, .leftArrow, .space, .return], id: \.character) { key in
                Button(L("목록 조작", "Use selected row")) {
                    switch selectedRow {
                    case let .group(group, _):
                        if shouldToggle(key, open: expanded.contains(group)) { expanded.toggle(group) }
                    case let .gap(gap):
                        if key.character == KeyEquivalent.return.character { gap.url.map(openLink) }
                        else if shouldToggle(key, open: monitor.expandedGaps.contains(gap.id)) { monitor.expandedGaps.toggle(gap.id) }
                    case let .run(item):
                        if key.character == KeyEquivalent.return.character { item.run.url.map(openLink) }
                        else if shouldToggle(key, open: monitor.expanded.contains(item.id)) { monitor.toggle(item.run) }
                    case nil: break
                    }
                }.keyboardShortcut(key, modifiers: [])
            }
        }
        .frame(width: 0, height: 0).clipped().opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }

    private func shouldToggle(_ key: KeyEquivalent, open: Bool) -> Bool {
        let direction = open ? KeyEquivalent.leftArrow : .rightArrow
        return [KeyEquivalent.space, .return, direction].contains { $0.character == key.character }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(Style.label).foregroundColor(Style.secondary)
            .padding(.horizontal, 7).padding(.top, 7).padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }

    private var welcome: some View {
        VStack(spacing: 12) {
            Spacer()
            emptyHeading("link", L("GitHub Actions 연결", "Connect to GitHub Actions"), color: .accentColor)
            Text(L("설정에서 GitHub 계정을 확인한 뒤 조직을 고르세요.", "Choose your GitHub account and organization in Settings.")).foregroundColor(Style.secondary)
            Button(L("설정 열기", "Open Settings")) { openSettings(.account) }.keyboardShortcut(.defaultAction)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func hide(_ run: Run) {
        selectNext(after: .run(run.id)) { monitor.prefs.hide(run) }
        undoLine = Status.Line(run)
    }

    private func restore(_ line: Status.Line) {
        monitor.prefs.restore(line)
        if undoLine == line { undoLine = nil }
        if monitor.prefs.hidden.isEmpty { picking = nil }
    }

    /// 확인함과 안 보기를 되돌리는 화면의 공통 뼈대.
    private func managePanel(_ title: String, _ count: Int, note: String, @ViewBuilder actions: () -> some View = { EmptyView() },
                             @ViewBuilder rows: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("\(title) \(count)개", "\(count) \(title.lowercased())")).font(Style.heading)
                Spacer()
                actions()
                Button(L("목록으로", "Back to list")) { picking = nil }.keyboardShortcut(.cancelAction)
            }.padding(Style.inset)
            Text(note)
                .font(Style.detail).foregroundColor(Style.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Style.inset)
            ScrollView {
                LazyVStack(spacing: 10, content: rows).padding(Style.inset)
            }
        }
    }

    private var hiddenList: some View {
        managePanel(Term.hidden, monitor.prefs.hidden.count,
                    note: L("아래 브랜치와 워크플로는 새로 돌아도 목록과 알림에서 숨깁니다.", "New runs of these branches and workflows stay out of the list and the notifications.")) {
            ForEach(monitor.prefs.hidden) { entry in
                HStack {
                    VStack(alignment: .leading, spacing: Style.tight) {
                        Text(entry.title).fontWeight(.medium).textSelection(.enabled)
                        Text(entry.subtitle).font(Style.detail).foregroundColor(Style.secondary)
                    }
                    Spacer()
                    Button(L("다시 보기", "Show again")) { restore(entry.line) }
                        .accessibilityLabel(L("\(entry.title), \(entry.subtitle) 다시 보기", "Show \(entry.title), \(entry.subtitle) again"))
                }
                Divider()
            }
        }
    }

    private func unreview(_ items: [Status.Item] = [], _ gaps: [Gap] = []) {
        items.forEach { monitor.toggleReview($0) }
        gaps.forEach { monitor.toggleReview($0) }
        if monitor.reviewedItems.isEmpty && monitor.reviewedGaps.isEmpty { picking = nil }
    }

    private var reviewedList: some View {
        let items = monitor.reviewedItems, gaps = monitor.reviewedGaps
        return managePanel(Term.reviewed, items.count + gaps.count,
                           note: L("같은 브랜치가 다시 실패하거나 새로 병합하면 목록에 다시 나옵니다.", "They come back to the list after a new failure or merge on the same branch.")) {
            if items.count + gaps.count > 1 { Button(L("모두 되돌리기", "Undo all")) { unreview(items, gaps) } }
        } rows: {
            ForEach(gaps) { gap in
                reviewedRow("\(gap.repo) / \(gap.branch)", gap.brief,
                            L("\(gap.environment)에 안 나감, 마지막 배포 \(Format.time(gap.deployedAt))", "Not in \(gap.environment), last deployed \(Format.time(gap.deployedAt))"),
                            url: gap.url, help: Wording.compare,
                            undoLabel: L("\(gap.repo), 운영에 안 나간 변경, 확인함 되돌리기", "\(gap.repo), not in production, undo reviewed"),
                            undo: { unreview([], [gap]) }) {
                    Image(systemName: "arrow.up.circle").foregroundColor(Style.secondary).frame(width: 20).accessibilityHidden(true)
                }
            }
            ForEach(items) { item in
                let run = item.run
                reviewedRow("\(run.repo) / \(run.branch)", "\(run.workflow): \(run.shortTitle)", "\(item.state.label), \(Format.time(run.startedAt))",
                            url: run.url, help: run.title + "\n" + Wording.openRun,
                            undoLabel: L("\(run.repo), \(run.branch), 확인함 되돌리기", "\(run.repo), \(run.branch), undo reviewed"),
                            undo: { unreview([item]) }) { StatusGlyph(state: item.state) }
            }
        }
    }

    @ViewBuilder private func reviewedRow(_ title: String, _ text: String, _ caption: String, url: URL?, help: String, undoLabel: String,
                                          undo: @escaping () -> Void, @ViewBuilder icon: () -> some View) -> some View {
        HStack(spacing: Style.gap) {
            icon()
            Button { url.map(openLink) } label: {
                VStack(alignment: .leading, spacing: Style.tight) {
                    Text(title).fontWeight(.medium)
                    Text(text).font(Style.detail).foregroundColor(Style.secondary).lineLimit(2)
                    Text(caption).font(Style.caption).foregroundColor(Style.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(help)
            Button(L("되돌리기", "Undo"), action: undo).accessibilityLabel(undoLabel)
        }
        Divider()
    }

    @ViewBuilder private var updateBanner: some View {
        let update = monitor.update
        if update.isNotice {
            HStack(spacing: Style.gap) {
                switch update {
                case .installing(let release):
                    ProgressView().controlSize(.small)
                    Text(Wording.installing(release))
                    Spacer()
                case .failed(let text, _):
                    Image(systemName: "exclamationmark.triangle").foregroundColor(Style.ink(.waiting, scheme))
                    Text(text).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(L("릴리스 페이지", "Release page")) { openLink(ReleaseFeed.page) }.fixedSize()
                case .available(let release):
                    Image(systemName: "arrow.down.circle.fill").foregroundColor(.accentColor)
                    Text(Wording.available(release))
                    Spacer()
                    Button(L("바뀐 것", "What's new")) { openLink(ReleaseFeed.page) }.buttonStyle(.borderless).fixedSize()
                    Button(L("업데이트", "Update")) { installUpdate() }.fixedSize()
                default:
                    EmptyView()
                }
            }
            .strip()
        }
    }

    @ViewBuilder private func footer(hasItems: Bool) -> some View {
        if shortcuts && picking == nil && hasItems {
            VStack(alignment: .leading, spacing: Style.tight) {
                Text(showsBoard ? L("↑↓←→ 이동    Return 열기", "↑↓←→ Move    Return Open")
                    : L("↑↓ 이동    Space 펼치기 또는 접기    Return 열기", "↑↓ Move    Space Expand or collapse    Return Open"))
                Text(L("⌘F 검색    ⌘K 확인함    ⇧⌘K 안 보기    ⌘Z 되돌리기", "⌘F Search    ⌘K Reviewed    ⇧⌘K Hide    ⌘Z Undo"))
            }
            .font(Style.detail).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Style.inset).padding(.top, Style.gap)
        }
        HStack(spacing: Style.inset) {
            if picking == nil && monitor.prefs.isConfigured && hasItems {
                Button { shortcuts.toggle() } label: {
                    Label(shortcuts ? L("단축키 접기", "Hide shortcuts") : L("단축키", "Shortcuts"), systemImage: "keyboard")
                }.buttonStyle(.plain)
            }
            Spacer()
            manageButton(Term.reviewed, monitor.reviewedItems.count + monitor.reviewedGaps.count, .reviewed)
            manageButton(Term.hidden, monitor.prefs.hidden.count, .hidden)
            Button(L("끝내기", "Quit")) { NSApp.terminate(nil) }.buttonStyle(.plain)
        }
        .font(Style.caption).foregroundColor(Style.secondary)
        .padding(.horizontal, Style.inset).padding(.vertical, Style.gap)
    }

    @ViewBuilder private func manageButton(_ title: String, _ count: Int, _ target: Picking) -> some View {
        if count > 0 {
            Button("\(title) \(count)") { toggle(target) }
                .buttonStyle(.borderless).fixedSize()
                .accessibilityLabel(L("\(title) \(count)개 관리", "Manage \(count) \(title.lowercased())"))
        }
    }
}

private extension View {
    /// 목록 아래에 뜨는 한 줄 안내.
    func strip() -> some View { font(Style.detail).padding(.horizontal, 12).padding(.top, 8) }
}

// MARK: - 알림 띠

extension Monitor.Trouble {
    var notice: (text: String, action: Notice.Action?) {
        switch self {
        case .token(.ghMissing):
            return (L("gh를 찾지 못했습니다. 터미널에서 brew install gh로 설치하거나 설정에서 gh의 위치를 정해 주세요.", "Can't find gh. Install it with brew install gh in Terminal, or set its location in Settings."), .settings)
        case .token(.ghLoggedOut):
            return (L("gh에 이 계정이 로그인돼 있지 않습니다. 터미널에서 gh auth login을 실행해 주세요. gh 2.40 이상이 필요합니다.", "This account is not signed in to gh. Run gh auth login in Terminal. gh 2.40 or later is required."), .settings)
        case .token(.keychainEmpty):
            return (L("저장된 토큰이 없습니다. 설정에서 토큰을 붙여 넣어 주세요.", "No saved token. Paste one in Settings."), .settings)
        case let .token(.keychainFailed(code)):
            return (L("키체인에서 토큰을 읽지 못했습니다(오류 \(code)). 접근을 허용하거나 토큰을 다시 붙여 넣어 주세요.", "Can't read the token from the keychain (error \(code)). Allow access or paste the token again."), .settings)
        case .unauthorized:
            return (L("GitHub이 토큰을 받지 않습니다. 토큰이 만료됐거나 취소됐습니다. gh를 쓰면 gh auth login을, 아니면 새 토큰을 넣어 주세요.", "GitHub rejected the token. It has expired or was revoked. Run gh auth login if you use gh, or paste a new token."), .settings)
        case let .sso(url):
            return (L("이 조직은 SSO 승인이 필요합니다. 브라우저에서 토큰을 승인한 뒤 다시 확인해 주세요.", "This organization requires SSO. Authorize the token in your browser, then check again."), url.map { .open($0) } ?? .retry)
        case .offline:
            return (L("네트워크에 연결하지 못했습니다. 연결되면 바로 다시 확인합니다.", "No network connection. Checks resume as soon as you are back online."), .retry)
        case let .limited(until):
            return (L("GitHub 호출 한도에 가까워 \(Format.time(until))까지 확인을 멈췄습니다.", "Close to the GitHub rate limit. Checks are paused until \(Format.time(until))."), nil)
        case let .server(code):
            return (L("GitHub이 오류 \(code)을 보냈습니다. 잠시 뒤에 다시 확인합니다.", "GitHub returned error \(code). Trying again shortly."), .retry)
        case .ownerDenied:
            return (L("이 조직의 레포 목록을 볼 수 없습니다. 조직 이름과 토큰의 권한을 확인해 주세요.", "Can't list this organization's repos. Check its name and the token's permissions."), .settings)
        }
    }
}

struct Notice: View {
    enum Action: Equatable {
        case settings, retry, open(URL)
        var label: String {
            switch self {
            case .settings: return L("설정", "Settings")
            case .retry: return L("다시 확인", "Try again")
            case .open: return L("승인 열기", "Authorize")
            }
        }
    }

    var text: String
    var action: Action?
    var run: (Action) -> Void = { _ in }

    var body: some View {
        HStack(alignment: .top, spacing: Style.gap) {
            StatusGlyph(state: .undeployed)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let action { Button(action.label) { run(action) }.controlSize(.small).fixedSize() }
        }
        .font(Style.detail)
        .padding(Style.gap)
        .card()
        .padding(.horizontal, Style.inset).padding(.bottom, 10)
    }
}

// MARK: - 고르기

struct PickList: View {
    var title: String
    var names: [String]
    @Binding var picked: Set<String>
    var done: () -> Void
    @FocusState private var searching: Bool
    @State private var search = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField(L("\(title) 찾기", "Find \(title.lowercased())"), text: $search).textFieldStyle(.roundedBorder)
                    .focused($searching).onAppear { searching = true }
                Button(L("모두 보기", "Show all")) { picked = [] }.disabled(picked.isEmpty)
                Button(L("완료", "Done"), action: done).keyboardShortcut(.defaultAction)
            }
            .padding(12)
            let matches = names.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if matches.isEmpty { Text(L("조건에 맞는 항목이 없습니다", "No matches")).foregroundColor(Style.secondary).padding() }
                    ForEach(matches, id: \.self) { name in
                        Toggle(name, isOn: Binding(get: { picked.contains(name) }, set: { _ in picked.toggle(name) }))
                            .toggleStyle(.checkbox).padding(.vertical, 5)
                        Divider()
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(L("검색 결과 \(matches.count)개, ", "\(matches.count) found, ") + (picked.isEmpty ? L("모두 봅니다", "showing all") : L("\(picked.count)개만 봅니다", "showing only \(picked.count)")))
                .font(Style.caption).foregroundColor(Style.secondary).padding(6)
        }
    }
}
