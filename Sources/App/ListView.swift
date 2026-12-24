import SwiftUI

struct ListView: View {
    @ObservedObject var monitor: Monitor
    var openSettings: () -> Void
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
    private var filtering: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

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
                case .repos: PickList(title: "레포", names: monitor.repoNames, picked: $monitor.prefs.repos) { picking = nil }
                case .branches: PickList(title: "브랜치", names: monitor.branchNames, picked: $monitor.prefs.branches) { picking = nil }
                case .hidden: hiddenList
                case .reviewed: reviewedList
                case nil: list(model)
                }
            } else {
                welcome
            }
            Divider()
            if let recent = monitor.prefs.hidden.first, recent.line == undoLine, picking == nil {
                HStack {
                    Text("\(recent.title) 실행을 계속 숨깁니다").lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("되돌리기") { restore(recent.line) }.keyboardShortcut("z")
                    Button { undoLine = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).accessibilityLabel("안내 닫기")
                }
                .font(Style.detail).padding(.horizontal, 12).padding(.top, 8)
            }
            if picking == nil { updateBanner }
            footer(hasItems: !model.rows.isEmpty)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(width: 480, height: 604)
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
        return [("배포 대기", pending), ("운영에 안 나간 레포", monitor.freshCount)]
            .filter { $0.1 > 0 }.map { ", \($0.0) \($0.1)" }.joined()
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: Style.tight) {
                let glance = monitor.glance
                if case let .busy(failed, running, undeployed, waiting, unsure, overdue) = headline(glance) {
                    let counts: [(String, Int, Color)] = [
                        ("실패", failed, Style.ink(.failed, scheme)),
                        ("배포 안 됨", undeployed, Style.ink(.undeployed, scheme)),
                        ("승인 대기", waiting, Style.ink(.waiting, scheme)),
                        ("운영 대기", overdue, Style.ink(.undeployed, scheme)),
                        ("도는 중", running, .primary),
                        ("새 병합", monitor.freshCount, Style.secondary),
                        ("확인 못 한 레포", unsure, Style.secondary)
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
                    .accessibilityLabel(glance.text + (monitor.freshCount > 0 ? ", 새 병합 \(monitor.freshCount)" : ""))
                    .accessibilityAddTraits(.isHeader)
                } else {
                    HStack(spacing: Style.gap) {
                        if glance == .good { StatusGlyph(state: .success) }
                        // 수동 배포 브랜치는 배포를 기다리는 것이 정상이지만, 배포까지 끝났다고 읽히면 안 된다.
                        let waiting = glance == .good ? waitingText : ""
                        Text(waiting.isEmpty ? glance.text : "실행은 모두 성공했습니다" + waiting).font(Style.title)
                            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    }
                }
                if monitor.prefs.isConfigured {
                    HStack(spacing: 6) {
                        if let count = reviewedCount(glance) {
                            Text("확인함 \(count)").fixedSize().accessibilityHidden(true)
                            Divider().frame(height: 10)
                        }
                        Text(monitor.prefs.owner).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Text("레포 \(monitor.pickedCount)개").fixedSize()
                        if let time = monitor.infoTime {
                            Divider().frame(height: 10)
                            Text(monitor.isLost ? "\(Format.time(time)) 기준" : "\(Format.time(time)) 확인")
                                .fixedSize().foregroundColor(monitor.isLost ? .primary : Style.secondary)
                        }
                    }
                    .font(Style.caption).foregroundColor(Style.secondary)
                }
            }
            Spacer(minLength: 0)
            if monitor.isChecking { ProgressView().controlSize(.small).accessibilityLabel("확인하는 중") }
            if monitor.prefs.isConfigured {
                Button { monitor.refreshNow() } label: { Image(systemName: "arrow.clockwise") }
                    .help("지금 확인").accessibilityLabel("지금 확인")
            }
            Button(action: openSettings) { Image(systemName: "gearshape") }
                .help("설정").accessibilityLabel("설정")
        }
        .buttonStyle(ToolButton())
        .padding(.horizontal, Style.inset).padding(.vertical, 12)
    }

    @ViewBuilder private var notices: some View {
        if let notice = monitor.trouble?.notice { Notice(text: notice.text, action: notice.action, run: act) }
        if monitor.trouble == nil, let rate = monitor.usage.rate, (Schedule.slowdown(rate, now: Date()) ?? 4) > 1 {
            Notice(text: "GitHub 호출 한도가 \(rate.limit)번 중 \(rate.remaining)번 남아 확인 간격을 늘렸습니다. \(Format.time(rate.reset))에 풀립니다.")
        }
        if monitor.ssoPartial { Notice(text: "SSO 승인을 받지 않아 빠진 레포가 있습니다.") }
        let denied = monitor.deniedRepos
        if !denied.isEmpty { repoNotice("볼 권한이 없는 레포", denied) }
        let unsure = monitor.unsureRepos.filter { !denied.contains($0) }
        if !unsure.isEmpty, !monitor.isLost { repoNotice("새로 확인하지 못한 레포", unsure) }
        let releases = monitor.unsureReleases
        if !releases.isEmpty, !monitor.isLost {
            repoNotice("운영 배포를 확인하지 못한 레포", releases, note: ". 토큰에 Deployments와 Contents 읽기 권한이 있는지 확인해 주세요.")
        }
    }

    private func repoNotice(_ title: String, _ names: [String], note: String = "") -> some View {
        Notice(text: "\(title) \(names.count)개: \(names.prefix(3).joined(separator: ", "))\(names.count > 3 ? " 등" : "")\(note)")
            .help(names.joined(separator: "\n"))
    }

    private func act(_ action: Notice.Action) {
        switch action {
        case .settings: openSettings()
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
            TextField("레포, 브랜치, 워크플로, 제목, PR 번호", text: $query)
                .textFieldStyle(.plain).focused($searchFocused)
                .accessibilityLabel("실행 검색")
                .onAppear { DispatchQueue.main.async { searchFocused = true } }
                .onChange(of: query) { _ in selection = nil }
                .onExitCommand(perform: closeSearch)
                .onSubmit {
                    searchFocused = false
                    selection = keyboardList.rows.first?.id
                }
            if filtering {
                Text("검색 결과 \(count)개").font(Style.caption).monospacedDigit().foregroundColor(Style.secondary).fixedSize()
            }
            Button(action: closeSearch) { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain).foregroundColor(Style.secondary).accessibilityLabel("검색 닫기")
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(Style.surface, in: RoundedRectangle(cornerRadius: Style.radius))
        .overlay(RoundedRectangle(cornerRadius: Style.radius).stroke(searchFocused ? Color.accentColor : .secondary.opacity(0.3)))
        .padding(.horizontal, Style.inset).padding(.bottom, 10)
    }

    private var filters: some View {
        HStack(spacing: Style.gap) {
            Button {
                picking = nil
                if showSearch { searchFocused = true }
                showSearch = true
            } label: { Label("검색", systemImage: "magnifyingglass").fixedSize() }
            .keyboardShortcut("f").buttonStyle(ToolButton(active: showSearch))
            .accessibilityLabel("실행 검색").help("실행 검색 (⌘F)")
            filterButton("레포", monitor.prefs.repos, .repos)
            filterButton("브랜치", monitor.prefs.branches, .branches)
            Spacer(minLength: 4)
            Toggle(isOn: $monitor.prefs.mineOnly) {
                Label("내 실행만", systemImage: "person.crop.circle")
            }.toggleStyle(.button).buttonStyle(ToolButton(active: monitor.prefs.mineOnly))
            .help("목록과 알림의 범위를 함께 줄입니다")
        }
        .controlSize(.small)
        .padding(.horizontal, Style.gap).padding(.bottom, Style.gap)
    }

    /// 레포, 브랜치, 내 실행만은 목록과 함께 알림 범위도 줄인다. 검색은 줄이지 않는다.
    private var filterScope: some View {
        HStack(spacing: Style.gap) {
            Image(systemName: "bell").accessibilityHidden(true)
            Text("알림도 이 범위의 실행만 받습니다.")
            Spacer(minLength: 4)
            Button("범위 초기화") { monitor.prefs.clearFilters() }.buttonStyle(.link)
        }
        .font(Style.caption).foregroundColor(Style.secondary)
        .padding(.horizontal, Style.inset).padding(.bottom, Style.gap)
    }

    private func filterButton(_ title: String, _ picked: Set<String>, _ target: Picking) -> some View {
        let value = picked.isEmpty ? "모두" : picked.count == 1 ? picked.first! : "\(picked.count)개"
        return Button { picking = picking == target ? nil : target } label: {
            HStack(spacing: Style.tight) {
                Image(systemName: target == .repos ? "shippingbox" : "arrow.triangle.branch")
                Text(picked.isEmpty ? title : "\(title) \(value)").lineLimit(1).truncationMode(.middle)
                Image(systemName: picking == target ? "chevron.up" : "chevron.down").imageScale(.small)
            }
            .frame(maxWidth: 104, alignment: .leading).fixedSize(horizontal: picked.isEmpty, vertical: true)
        }
        .buttonStyle(ToolButton(active: !picked.isEmpty || picking == target))
        .accessibilityLabel("\(title) 거르기, \(value)").help("목록과 알림의 범위를 함께 줄입니다")
    }

    // MARK: - 목록

    @ViewBuilder private func list(_ model: RunList) -> some View {
        let lost = monitor.isLost
        if model.rows.isEmpty {
            VStack(spacing: 6) {
                Spacer()
                if filtering {
                    Image(systemName: "magnifyingglass").font(Style.emptySymbol).foregroundColor(Style.secondary).accessibilityHidden(true)
                    Text("검색어와 일치하는 실행이 없습니다").font(Style.heading)
                    if monitor.prefs.hasFilters {
                        Text("레포, 브랜치, 내 실행 필터가 적용된 목록에서 찾습니다.").font(Style.detail).foregroundColor(Style.secondary)
                        Button("필터를 풀고 다시 찾기") { monitor.prefs.clearFilters() }
                    }
                    Button("검색 지우기") { query = ""; searchFocused = true }
                } else if monitor.isLoading, !monitor.isLost {
                    ProgressView()
                    Text("실행을 불러오는 중입니다").foregroundColor(Style.secondary)
                } else if monitor.isLost {
                    Image(systemName: "icloud.slash").font(Style.emptySymbol).foregroundColor(Style.secondary).accessibilityHidden(true)
                    Text("아직 불러온 실행이 없습니다").font(Style.heading)
                } else {
                    Image(systemName: "tray").font(Style.emptySymbol).foregroundColor(Style.secondary).accessibilityHidden(true)
                    Text("최근 \(monitor.prefs.windowDays)일 동안 조건에 맞는 실행이 없습니다").font(Style.heading)
                    if !monitor.prefs.hidden.isEmpty {
                        Button("숨긴 실행 보기") { picking = .hidden }
                    }
                    if monitor.prefs.hasFilters {
                        Button("모든 실행 보기") { monitor.prefs.clearFilters() }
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
                                    if row.id == model.rows.first?.id { sectionTitle("검색 결과") }
                                } else if row.id == model.gapStart {
                                    sectionTitle("운영에 안 나간 변경").help("마지막으로 성공한 운영 배포와 배포하는 브랜치를 비교합니다")
                                } else if row.id == model.recentStart {
                                    sectionTitle("최근 실행")
                                } else if row.id == model.rows.first?.id {
                                    sectionTitle("먼저 볼 것")
                                }
                                Group {
                                    switch row {
                                    case let .group(group, count):
                                        let open = expanded.contains(group)
                                        let title = model.title(group, open: open)
                                        Button {
                                            selection = row.id
                                            toggle(group)
                                        } label: {
                                            HStack(spacing: 6) {
                                                Image(systemName: open ? "chevron.down" : "chevron.right")
                                                    .imageScale(.small).frame(width: 18)
                                                StatusGlyph(state: glyph(group, model))
                                                Text(title).fontWeight(.medium).padding(.leading, 4)
                                                Spacer()
                                                Text("\(count)개").font(Style.label).monospacedDigit().foregroundColor(Style.secondary)
                                            }
                                            .padding(.leading, 8).padding(.trailing, 14).padding(.vertical, 7).contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .background(Style.hover, in: RoundedRectangle(cornerRadius: Style.radius))
                                        .accessibilityLabel("\(title) \(count)개")
                                        .accessibilityValue(open ? "펼쳐짐" : "접힘")
                                    case let .gap(gap):
                                        GapRow(gap: gap, overdue: !gap.reviewed && monitor.isOverdue(gap),
                                               skipped: monitor.expandedGaps.contains(gap.id) ? monitor.skippedRun(gap) : nil,
                                               isOpen: monitor.expandedGaps.contains(gap.id),
                                               selected: selection == row.id, openLink: openLink,
                                               toggle: { selection = row.id; toggle(gap) }, review: { review(gap) })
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
            return "\(Format.time(time)) 기준"
        }
        return Format.time(run.startedAt)
    }

    private func toggle(_ group: RunList.Group) {
        if !expanded.insert(group).inserted { expanded.remove(group) }
    }

    private func toggle(_ gap: Gap) {
        if !monitor.expandedGaps.insert(gap.id).inserted { monitor.expandedGaps.remove(gap.id) }
    }

    private func glyph(_ group: RunList.Group, _ model: RunList) -> RunState {
        switch group {
        case .more: return model.moreStates.first ?? .failed
        case .active: return .running
        case .pending: return .deployPending
        case .moreGaps: return .undeployed
        case .ignored: return .success
        }
    }

    /// 확인한 줄을 따라가지 않고 그 자리에 올라온 다음 줄을 고른다.
    private func review(_ gap: Gap) {
        let index = keyboardList.rows.firstIndex { $0.id == .gap(gap.id) }
        monitor.toggleReview(gap)
        let rows = keyboardList.rows
        selection = index.flatMap { rows.isEmpty ? nil : rows[min($0, rows.count - 1)].id }
    }

    // SwiftUI가 단축키의 클로저를 재사용해도 이동한 줄과 펼친 묶음을 기준으로 찾는다.
    private var keyboardList: RunList {
        RunList(monitor.items, gaps: monitor.gaps, covered: monitor.coveredBranches, expanded: expanded, query: query,
                limit: monitor.historyLimit)
    }

    // macOS 13에서도 키보드 탐색 설정과 관계없이 목록 안에서 동작한다.
    private var keys: some View {
        HStack {
            Button("계속 안 보기") {
                if case let .run(item) = keyboardList.rows.first(where: { $0.id == selection }) { hide(item.run) }
            }.keyboardShortcut("k", modifiers: [.command, .shift])
            Button("확인함 전환") {
                let rows = keyboardList.rows
                if case let .gap(gap) = rows.first(where: { $0.id == selection }) { return review(gap) }
                guard let index = rows.firstIndex(where: { $0.id == selection }),
                      case let .run(item) = rows[index], item.canReview else { return }
                monitor.toggleReview(item)
                // 확인한 줄을 따라가지 않고 그 자리에 올라온 다음 줄을 골라 이어서 확인할 수 있게 한다.
                let after = keyboardList.rows
                selection = after.isEmpty ? nil : after[min(index, after.count - 1)].id
            }.keyboardShortcut("k", modifiers: .command)
            Button("다음 실행") { selection = keyboardList.move(from: selection, by: 1) }.keyboardShortcut(.downArrow, modifiers: [])
            Button("이전 실행") { selection = keyboardList.move(from: selection, by: -1) }.keyboardShortcut(.upArrow, modifiers: [])
            ForEach([KeyEquivalent.rightArrow, .leftArrow, .space, .return], id: \.character) { key in
                Button("목록 조작") {
                    guard let row = keyboardList.rows.first(where: { $0.id == selection }) else { return }
                    switch row {
                    case let .group(group, _):
                        if shouldToggle(key, open: expanded.contains(group)) { toggle(group) }
                    case let .gap(gap):
                        if key.character == KeyEquivalent.return.character { gap.url.map(openLink) }
                        else if shouldToggle(key, open: monitor.expandedGaps.contains(gap.id)) { toggle(gap) }
                    case let .run(item):
                        if key.character == KeyEquivalent.return.character { item.run.url.map(openLink) }
                        else if shouldToggle(key, open: monitor.expanded.contains(item.id)) { monitor.toggle(item.run) }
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
            Image(systemName: "link").font(Style.emptySymbol).foregroundColor(.accentColor).accessibilityHidden(true)
            Text("GitHub Actions 연결").font(Style.heading)
            Text("설정에서 GitHub 계정을 확인한 뒤 조직을 고르세요.").foregroundColor(Style.secondary)
            Button("설정 열기", action: openSettings).keyboardShortcut(.defaultAction)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func hide(_ run: Run) {
        let index = keyboardList.rows.firstIndex { $0.id == .run(run.id) }
        monitor.prefs.hide(run)
        undoLine = Status.Line(run)
        let rows = keyboardList.rows
        selection = index.flatMap { rows.isEmpty ? nil : rows[min($0, rows.count - 1)].id }
    }

    private func restore(_ line: Status.Line) {
        monitor.prefs.restore(line)
        if undoLine == line { undoLine = nil }
        if monitor.prefs.hidden.isEmpty { picking = nil }
    }

    private var hiddenList: some View {
        VStack(spacing: 0) {
            HStack {
                Text("안 보기 \(monitor.prefs.hidden.count)개").font(Style.heading)
                Spacer()
                Button("목록으로") { picking = nil }.keyboardShortcut(.cancelAction)
            }.padding(Style.inset)
            Text("아래 브랜치와 워크플로는 새로 돌아도 목록과 알림에서 숨깁니다.")
                .font(Style.detail).foregroundColor(Style.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Style.inset)
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(monitor.prefs.hidden) { entry in
                        HStack {
                            VStack(alignment: .leading, spacing: Style.tight) {
                                Text(entry.title).fontWeight(.medium).textSelection(.enabled)
                                Text(entry.subtitle).font(Style.detail).foregroundColor(Style.secondary)
                            }
                            Spacer()
                            Button("다시 보기") { restore(entry.line) }
                                .accessibilityLabel("\(entry.title), \(entry.subtitle) 다시 보기")
                        }
                        Divider()
                    }
                }.padding(Style.inset)
            }
        }
    }

    private func unreview(_ items: [Status.Item]) {
        items.forEach { monitor.toggleReview($0) }
        if monitor.reviewedItems.isEmpty && monitor.reviewedGaps.isEmpty { picking = nil }
    }

    private func unreview(_ gaps: [Gap]) {
        gaps.forEach(monitor.toggleReview)
        if monitor.reviewedItems.isEmpty && monitor.reviewedGaps.isEmpty { picking = nil }
    }

    private var reviewedList: some View {
        let items = monitor.reviewedItems, gaps = monitor.reviewedGaps
        return VStack(spacing: 0) {
            HStack {
                Text("확인함 \(items.count + gaps.count)개").font(Style.heading)
                Spacer()
                if items.count + gaps.count > 1 { Button("모두 되돌리기") { unreview(items); unreview(gaps) } }
                Button("목록으로") { picking = nil }.keyboardShortcut(.cancelAction)
            }.padding(Style.inset)
            Text("같은 브랜치가 다시 실패하거나 새로 병합하면 목록에 다시 나옵니다.")
                .font(Style.detail).foregroundColor(Style.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Style.inset)
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(gaps) { gap in
                        HStack(spacing: Style.gap) {
                            Image(systemName: "arrow.up.circle").foregroundColor(Style.secondary).frame(width: 20).accessibilityHidden(true)
                            Button { gap.url.map(openLink) } label: {
                                VStack(alignment: .leading, spacing: Style.tight) {
                                    Text("\(gap.repo) / \(gap.branch)").fontWeight(.medium)
                                    Text(gap.brief).font(Style.detail).foregroundColor(Style.secondary).lineLimit(2)
                                    Text("\(gap.environment)에 안 나감, 마지막 배포 \(Format.time(gap.deployedAt))").font(Style.caption).foregroundColor(Style.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help("GitHub에서 비교 보기")
                            Button("되돌리기") { unreview([gap]) }
                                .accessibilityLabel("\(gap.repo), 운영에 안 나간 변경, 확인함 되돌리기")
                        }
                        Divider()
                    }
                    ForEach(items) { item in
                        let run = item.run
                        HStack(spacing: Style.gap) {
                            StatusGlyph(state: item.state)
                            Button { run.url.map(openLink) } label: {
                                VStack(alignment: .leading, spacing: Style.tight) {
                                    Text("\(run.repo) / \(run.branch)").fontWeight(.medium)
                                    Text("\(run.workflow): \(run.shortTitle)").font(Style.detail).foregroundColor(Style.secondary).lineLimit(2)
                                    Text("\(item.state.label), \(Format.time(run.startedAt))").font(Style.caption).foregroundColor(Style.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help("\(run.title)\nGitHub에서 실행 열기")
                            Button("되돌리기") { unreview([item]) }
                                .accessibilityLabel("\(run.repo), \(run.branch), 확인함 되돌리기")
                        }
                        Divider()
                    }
                }.padding(Style.inset)
            }
        }
    }

    @ViewBuilder private var updateBanner: some View {
        let update = monitor.update
        if update.isNotice {
            HStack(spacing: Style.gap) {
                switch update {
                case .installing(let release):
                    ProgressView().controlSize(.small)
                    Text("\(release.version)을 받아 검증하는 중입니다")
                    Spacer()
                case .failed(let text, _):
                    Image(systemName: "exclamationmark.triangle").foregroundColor(Style.ink(.waiting, scheme))
                    Text(text).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("릴리스 페이지") { openLink(ReleaseFeed.page) }.fixedSize()
                case .available(let release):
                    Image(systemName: "arrow.down.circle.fill").foregroundColor(.accentColor)
                    Text("새 판 \(release.version)이 있습니다")
                    Spacer()
                    Button("바뀐 것") { openLink(ReleaseFeed.page) }.buttonStyle(.borderless).fixedSize()
                    Button("업데이트") { installUpdate() }.fixedSize()
                default:
                    EmptyView()
                }
            }
            .font(Style.detail).padding(.horizontal, 12).padding(.top, 8)
        }
    }

    @ViewBuilder private func footer(hasItems: Bool) -> some View {
        if shortcuts && picking == nil && hasItems {
            VStack(alignment: .leading, spacing: Style.tight) {
                Text("↑↓ 이동    Space 펼치기 또는 접기    Return 열기")
                Text("⌘F 검색    ⌘K 확인함    ⇧⌘K 안 보기    ⌘Z 되돌리기")
            }
            .font(Style.detail).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Style.inset).padding(.top, Style.gap)
        }
        HStack(spacing: Style.inset) {
            if picking == nil && monitor.prefs.isConfigured && hasItems {
                Button { shortcuts.toggle() } label: {
                    Label(shortcuts ? "단축키 접기" : "단축키", systemImage: "keyboard")
                }.buttonStyle(.plain)
            }
            Spacer()
            let reviewed = monitor.reviewedItems.count + monitor.reviewedGaps.count
            if reviewed > 0 {
                Button("확인함 \(reviewed)") { picking = picking == .reviewed ? nil : .reviewed }
                    .buttonStyle(.borderless).fixedSize()
                    .accessibilityLabel("확인함 \(reviewed)개 관리")
            }
            if !monitor.prefs.hidden.isEmpty {
                Button("안 보기 \(monitor.prefs.hidden.count)") { picking = picking == .hidden ? nil : .hidden }
                    .buttonStyle(.borderless).fixedSize()
                    .accessibilityLabel("안 보기 \(monitor.prefs.hidden.count)개 관리")
            }
            Button("끝내기") { NSApp.terminate(nil) }.buttonStyle(.plain)
        }
        .font(Style.caption).foregroundColor(Style.secondary)
        .padding(.horizontal, Style.inset).padding(.vertical, Style.gap)
    }
}

// MARK: - 알림 띠

extension Monitor.Trouble {
    var notice: (text: String, action: Notice.Action?) {
        switch self {
        case .token(.ghMissing):
            return ("gh를 찾지 못했습니다. 터미널에서 brew install gh로 설치하거나 설정에서 gh의 위치를 정해 주세요.", .settings)
        case .token(.ghLoggedOut):
            return ("gh에 이 계정이 로그인돼 있지 않습니다. 터미널에서 gh auth login을 실행해 주세요. gh 2.40 이상이 필요합니다.", .settings)
        case .token(.keychainEmpty):
            return ("저장된 토큰이 없습니다. 설정에서 토큰을 붙여 넣어 주세요.", .settings)
        case let .token(.keychainFailed(code)):
            return ("키체인에서 토큰을 읽지 못했습니다(오류 \(code)). 접근을 허용하거나 토큰을 다시 붙여 넣어 주세요.", .settings)
        case .unauthorized:
            return ("GitHub이 토큰을 받지 않습니다. 토큰이 만료됐거나 취소됐습니다. gh를 쓰면 gh auth login을, 아니면 새 토큰을 넣어 주세요.", .settings)
        case let .sso(url):
            return ("이 조직은 SSO 승인이 필요합니다. 브라우저에서 토큰을 승인한 뒤 다시 확인해 주세요.", url.map { .open($0) } ?? .retry)
        case .offline:
            return ("네트워크에 연결하지 못했습니다. 연결되면 바로 다시 확인합니다.", .retry)
        case let .limited(until):
            return ("GitHub 호출 한도에 가까워 \(Format.time(until))까지 확인을 멈췄습니다.", nil)
        case let .server(code):
            return ("GitHub이 오류 \(code)을 보냈습니다. 잠시 뒤에 다시 확인합니다.", .retry)
        case .ownerDenied:
            return ("이 조직의 레포 목록을 볼 수 없습니다. 조직 이름과 토큰의 권한을 확인해 주세요.", .settings)
        }
    }
}

struct Notice: View {
    enum Action: Equatable {
        case settings, retry, open(URL)
        var label: String {
            switch self {
            case .settings: return "설정"
            case .retry: return "다시 확인"
            case .open: return "승인 열기"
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
        .background(Style.hover, in: RoundedRectangle(cornerRadius: Style.radius))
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
                TextField("\(title) 찾기", text: $search).textFieldStyle(.roundedBorder)
                    .focused($searching).onAppear { searching = true }
                Button("모두 보기") { picked = [] }.disabled(picked.isEmpty)
                Button("완료", action: done).keyboardShortcut(.defaultAction)
            }
            .padding(12)
            let matches = names.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if matches.isEmpty { Text("조건에 맞는 항목이 없습니다").foregroundColor(Style.secondary).padding() }
                    ForEach(matches, id: \.self) { name in
                        Toggle(name, isOn: Binding(get: { picked.contains(name) },
                                                   set: { if $0 { picked.insert(name) } else { picked.remove(name) } }))
                            .toggleStyle(.checkbox).padding(.vertical, 5)
                        Divider()
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("검색 결과 \(matches.count)개, " + (picked.isEmpty ? "모두 봅니다" : "\(picked.count)개만 봅니다"))
                .font(Style.caption).foregroundColor(Style.secondary).padding(6)
        }
    }
}
