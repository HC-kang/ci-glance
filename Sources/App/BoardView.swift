import SwiftUI

/// 환경의 이름표. 상태색(빨강, 노랑, 초록)과 겹치지 않는 색을 쓴다.
struct EnvironmentBadge: View {
    let environment: DeployEnvironment

    var body: some View {
        let color = Style.ink(environment.kind)
        Text(environment.name).font(Style.code.weight(.bold)).foregroundColor(color).lineLimit(1)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 4)).fixedSize()
            .help(Wording.environment(environment.name))
            .accessibilityLabel(L("환경 \(environment.name)", "Environment \(environment.name)"))
    }
}

/// 실행이 돈 브랜치. 병합한 실행은 출발한 브랜치도 앞에 보인다. 좁으면 출발한 쪽을 줄인다.
struct Route: View {
    let run: Run

    var body: some View {
        HStack(spacing: 4) {
            if let from = run.route.from {
                Tag(from).lineLimit(1).truncationMode(.middle)
                Image(systemName: "arrow.right").font(.system(size: 9, weight: .semibold)).foregroundColor(Style.secondary)
            }
            Tag(run.route.to).lineLimit(1).truncationMode(.middle).layoutPriority(1)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(run.routeText)
    }
}

/// 레포와 환경마다 GitHub Actions 실행의 결과를 보이는 표.
struct BoardView: View {
    @ObservedObject var monitor: Monitor
    /// 검색 칸에 글을 쓰는 동안에는 키를 가로채지 않는다.
    let keysEnabled: Bool
    var openLink: (URL) -> Void
    var hide: (Run) -> Void
    var openSettings: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var selection: EnvironmentBoard.Key?
    /// 옆으로 민 거리. 레포의 이름을 왼쪽에 붙잡아 두는 데 쓴다.
    @State private var scrolled: CGFloat = 0

    /// 옆으로 밀지 않고 보이는 환경의 수. 창의 폭과 아래의 값이 정한다.
    static let fitting = 3
    private static let repoWidth: CGFloat = 126, cellWidth: CGFloat = 162, spacing: CGFloat = 6
    private static let space = "board"

    var body: some View {
        let board = monitor.board
        if board.rows.isEmpty {
            empty
        } else {
            // 환경이 셋을 넘으면 옆으로 민다. 레포의 이름은 그 자리에 남는다.
            GeometryReader { space in
                let needed = Self.repoWidth + CGFloat(board.columns.count) * (Self.cellWidth + Self.spacing) + 28
                let wide = needed > space.size.width
                ScrollViewReader { proxy in
                    ScrollView(wide ? .horizontal : []) {
                        VStack(spacing: 0) {
                            header(board)
                            Divider()
                            ScrollView {
                                LazyVStack(spacing: Self.spacing) { ForEach(board.rows) { row($0, board.columns) } }
                                    .padding(.horizontal, 14).padding(.vertical, Style.gap)
                            }
                            .background(Style.surface)
                        }
                        .frame(width: max(needed, space.size.width), height: space.size.height)
                        .background {
                            GeometryReader { content in
                                let x = -content.frame(in: .named(Self.space)).minX
                                Color.clear.onAppear { scrolled = max(0, x) }.onChange(of: x) { scrolled = max(0, $0) }
                            }
                        }
                    }
                    .coordinateSpace(name: Self.space)
                    .onChange(of: selection) { key in
                        guard let key else { return }
                        proxy.scrollTo(key.repo)
                        // 붙잡아 둔 이름 뒤에 숨지 않게 가운데로 옮긴다.
                        if wide { proxy.scrollTo(board.columns.first { $0.environment.name == key.environment }?.id, anchor: .center) }
                    }
                }
            }
            .background { if keysEnabled { keys } }
            .opacity(monitor.isLost ? 0.75 : 1)
        }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "square.grid.3x2").font(Style.emptySymbol).foregroundColor(Style.secondary).accessibilityHidden(true)
            Text(L("환경과 짝지은 실행이 없습니다", "No runs matched to an environment")).font(Style.heading)
            Text(emptyNote).font(Style.detail).foregroundColor(Style.secondary).multilineTextAlignment(.center)
            if !monitor.prefs.watchReleases || !Prefs.list(monitor.prefs.boardEnvironments).isEmpty {
                Button(L("환경 설정 열기", "Open environment settings"), action: openSettings)
            }
            Spacer()
        }
        .padding(.horizontal, 40).frame(maxWidth: .infinity)
    }

    private var emptyNote: String {
        if !monitor.prefs.watchReleases {
            return L("설정에서 「병합했지만 운영에 안 나간 변경 보기」를 켜면 GitHub의 배포 기록을 읽습니다.", "Turn on “Show merged changes not in production” in Settings to read GitHub deployments.")
        }
        if !Prefs.list(monitor.prefs.boardEnvironments).isEmpty {
            return L("설정의 「보일 환경과 순서」에 맞는 환경만 보입니다. 칸을 비우면 모두 보입니다.", "Only the environments listed in Settings are shown. Clear that field to show all of them.")
        }
        return L("GitHub의 배포 기록에서 브랜치와 환경의 짝을 찾습니다. 처음 켰을 때는 잠시 걸립니다.", "Branches are matched to environments from GitHub deployments. This takes a moment after the first launch.")
    }

    private func header(_ board: EnvironmentBoard) -> some View {
        HStack(spacing: Self.spacing) {
            pinned(HStack(spacing: 0) {
                Text(L("레포", "Repo"))
                Spacer()
                Button(action: openSettings) {
                    Image(systemName: "slider.horizontal.3").frame(width: 24, height: 18).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(L("보일 환경 고르기", "Choose environments")).accessibilityLabel(L("보일 환경 고르기", "Choose environments"))
            }, Color(nsColor: .windowBackgroundColor))
            ForEach(board.columns) { column in
                HStack(spacing: 6) {
                    EnvironmentBadge(environment: column.environment)
                    if column.running > 0 {
                        Text(L("도는 중 \(column.running)", "\(column.running) running")).fontWeight(.semibold).foregroundColor(Style.ink(.running, scheme))
                    }
                    if column.queued > 0 { Text(L("차례 대기 \(column.queued)", "\(column.queued) queued")) }
                    Spacer(minLength: 0)
                }
                .lineLimit(1).padding(.leading, Style.gap).frame(minWidth: Self.cellWidth, maxWidth: .infinity).id(column.id)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .font(Style.caption).foregroundColor(Style.secondary)
        .padding(.horizontal, 14).padding(.vertical, Style.gap)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }

    private func pinned(_ title: some View, _ fill: Color) -> some View {
        title.frame(width: Self.repoWidth, alignment: .leading).frame(maxHeight: .infinity, alignment: .top)
            .background { if scrolled > 0 { fill.padding(.leading, -14).padding(.trailing, -Self.spacing) } }
            .offset(x: scrolled).zIndex(1)
    }

    private func row(_ row: EnvironmentBoard.Row, _ columns: [EnvironmentBoard.Column]) -> some View {
        HStack(alignment: .top, spacing: Self.spacing) {
            pinned(Text(row.repo).fontWeight(.semibold).lineLimit(2).truncationMode(.middle).help(row.repo).padding(.top, Style.gap), Style.surface)
            ForEach(columns) { column in
                Group {
                    if let cell = row.cells[column.environment] {
                        stack(cell)
                    } else {
                        Text("–").foregroundColor(Style.secondary).padding(.top, Style.gap)
                            .accessibilityLabel(L("\(row.repo), \(column.environment.name), 최근 실행 없음", "\(row.repo), \(column.environment.name), no recent run"))
                    }
                }
                .frame(minWidth: Self.cellWidth, maxWidth: .infinity)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func stack(_ cell: EnvironmentBoard.Cell) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(cell.cards) { card in
                BoardCard(card: card, named: cell.cards.count + cell.rest.count > 1, lost: monitor.isLost, selected: selection == card.id, openLink: openLink,
                          select: { selection = card.id }, review: { review(card) }, hide: { hide(card) })
            }
            if !cell.rest.isEmpty {
                Text(L("그 밖에 \(cell.restText)", "Also \(cell.restText)")).font(Style.caption).foregroundColor(Style.secondary).lineLimit(1)
                    .padding(.horizontal, Style.gap)
                    .help(cell.rest.map { "\($0.item.run.workflow), \($0.item.run.branch): \($0.state.label)" }.joined(separator: "\n"))
            }
        }
    }

    // MARK: - 키보드

    /// 확인하거나 숨긴 실행이 표에서 빠지면 같은 칸, 없으면 이웃한 칸을 골라 이어서 볼 수 있게 한다.
    private func keepPlace(_ key: EnvironmentBoard.Key, _ change: () -> Void) {
        let before = monitor.board
        let near = [EnvironmentBoard.Direction.down, .up, .right, .left].map { before.move(from: key, $0) }
        change()
        let after = monitor.board
        if after.card(key) != nil { selection = key; return }
        let cell = after.rows.first { $0.repo == key.repo }?.cells.first { $0.key.name == key.environment }?.value
        selection = cell?.cards.first?.id ?? near.first { after.card($0) != nil } ?? after.move(from: nil, .down)
    }

    private func review(_ card: EnvironmentBoard.Card) {
        if card.canReview { keepPlace(card.id) { monitor.toggleReview(card.item) } }
    }

    private func hide(_ card: EnvironmentBoard.Card) { keepPlace(card.id) { hide(card.item.run) } }

    // SwiftUI가 단축키의 클로저를 재사용해도 지금의 표에서 찾는다.
    private var selectedCard: EnvironmentBoard.Card? { monitor.board.card(selection) }

    private var keys: some View {
        HStack {
            Button(Wording.hide) { selectedCard.map(hide) }.keyboardShortcut("k", modifiers: [.command, .shift])
            Button(L("확인함 전환", "Toggle reviewed")) { selectedCard.map(review) }.keyboardShortcut("k", modifiers: .command)
            Button(Wording.openRun) { selectedCard?.item.run.url.map(openLink) }.keyboardShortcut(.return, modifiers: [])
            arrow(L("아래 실행", "Run below"), .downArrow, .down)
            arrow(L("위 실행", "Run above"), .upArrow, .up)
            arrow(L("왼쪽 환경", "Environment to the left"), .leftArrow, .left)
            arrow(L("오른쪽 환경", "Environment to the right"), .rightArrow, .right)
        }
        .frame(width: 0, height: 0).clipped().opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }

    private func arrow(_ title: String, _ key: KeyEquivalent, _ direction: EnvironmentBoard.Direction) -> some View {
        Button(title) { selection = monitor.board.move(from: selection, direction) }.keyboardShortcut(key, modifiers: [])
    }
}

private struct BoardCard: View {
    let card: EnvironmentBoard.Card
    /// 칸에 다른 실행이 더 있어 워크플로의 이름을 보여야 하는가.
    let named: Bool
    let lost: Bool
    let selected: Bool
    var openLink: (URL) -> Void
    var select: () -> Void
    var review: () -> Void
    var hide: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    private var item: Status.Item { card.item }
    private var run: Run { item.run }
    /// 지금 도는 칸은 바탕까지 칠하고, 봐야 하는 칸은 테두리만 두른다. 둘의 색이 같아 바탕으로 나눈다.
    private var tint: Color? { card.isOpen ? Style.ink(item.isActive ? .running : card.state, scheme) : nil }

    private var fill: Color {
        item.isActive ? Style.ink(.running, scheme).opacity(hovering ? 0.18 : 0.12) : Color.primary.opacity(hovering ? 0.07 : 0.035)
    }
    private var stateText: String { item.reviewed && card.canReview ? "\(card.state.label), \(Term.reviewed)" : card.state.label }

    var body: some View {
        Button { select(); run.url.map(openLink) } label: { summary }
            .buttonStyle(.plain).disabled(run.url == nil)
            .help([run.repo, run.routeText, "\(run.workflow): \(run.merge?.title ?? run.title)", run.starterNote, Wording.openRun]
                .compactMap { $0 }.joined(separator: "\n"))
            .accessibilityLabel([run.repo, card.id.environment, stateText, run.headline, run.routeText, run.workflow, run.starter].compactMap { $0 }.joined(separator: ", "))
            .accessibilityHint(L("GitHub 실행 페이지를 엽니다", "Opens the run on GitHub"))
            .accessibilityActions { actions }
            .accessibilityAddTraits(selected ? .isSelected : [])
            .overlay(alignment: .bottomTrailing) {
                if card.canReview {
                    Button(action: review) {
                        Image(systemName: item.reviewed ? "arrow.uturn.backward" : "eye").font(Style.label).frame(width: 26, height: 24)
                    }
                    .buttonStyle(.plain).foregroundColor(Style.secondary).opacity(hovering || selected ? 1 : 0.6)
                    .help("\(Wording.review(item.reviewed)) (⌘K)").accessibilityLabel("\(run.repo), \(run.branch), \(Wording.review(item.reviewed))")
                }
            }
            .onHover { hovering = $0 }
            .contextMenu { actions }
    }

    @ViewBuilder private var actions: some View {
        if card.canReview { Button(Wording.review(item.reviewed), action: review) }
        Button(Wording.hide, action: hide)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                StatusGlyph(state: card.state, current: !item.reviewed).scaleEffect(0.8).frame(width: 15, height: 15)
                Text(stateText).fontWeight(.semibold).foregroundColor(tint ?? Style.secondary)
                if card.queued > 0 { Text(L("+\(card.queued) 대기", "+\(card.queued)")) }
                Spacer(minLength: 0)
                if card.state == .running, !lost {
                    Text(run.startedAt, style: .timer).monospacedDigit().fontWeight(.semibold).foregroundColor(tint)
                        .multilineTextAlignment(.trailing).fixedSize()
                } else {
                    Text(Format.ago(Date().timeIntervalSince(run.startedAt))).fixedSize()
                }
            }
            .lineLimit(1).minimumScaleFactor(0.85)
            Text(run.headline).font(Style.detail).foregroundColor(.primary).lineLimit(1).truncationMode(.tail)
            HStack(spacing: 3) {
                if let from = run.route.from {
                    Text(from).truncationMode(.middle)
                    Text("→")
                }
                Text(run.route.to).truncationMode(.middle).layoutPriority(1)
            }
            .font(.system(size: 10, design: .monospaced)).lineLimit(1)
            HStack(spacing: 4) {
                if let starter = run.starter {
                    Avatar(url: run.avatar)
                    Text(starter).lineLimit(1).truncationMode(.tail).layoutPriority(1)
                }
                if named { Text("· \(run.workflow)").lineLimit(1).truncationMode(.tail) }
            }
            .padding(.trailing, card.canReview ? 20 : 0)
        }
        .font(Style.caption).foregroundColor(Style.secondary)
        .padding(Style.gap).frame(maxWidth: .infinity, alignment: .topLeading)
        .background(fill, in: RoundedRectangle(cornerRadius: Style.radius))
        .background(selected ? Style.selection : .clear, in: RoundedRectangle(cornerRadius: Style.radius))
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: Style.radius).strokeBorder(Color.accentColor, lineWidth: 2)
            } else if let tint {
                RoundedRectangle(cornerRadius: Style.radius).strokeBorder(tint.opacity(0.45))
            }
        }
        .contentShape(Rectangle())
    }
}
