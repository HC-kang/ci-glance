import SwiftUI

/// 환경의 이름표. 상태색(빨강, 노랑, 초록)과 겹치지 않는 색을 쓴다.
struct EnvironmentBadge: View {
    let environment: DeployEnvironment

    var body: some View {
        let color = Style.ink(environment.kind)
        Text(environment.name).font(Style.code.weight(.bold)).foregroundColor(color).lineLimit(1)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 4)).fixedSize()
            .accessibilityLabel(L("배포 환경 \(environment.name)", "Environment \(environment.name)"))
    }
}

/// 레포와 환경마다 지금 무엇이 나가고 있고, 마지막에 무엇이 나갔는지 보이는 표.
struct BoardView: View {
    @ObservedObject var monitor: Monitor
    var openLink: (URL) -> Void
    @Environment(\.colorScheme) private var scheme

    private static let repoWidth: CGFloat = 138, cellWidth: CGFloat = 158, spacing: CGFloat = 6

    var body: some View {
        let board = EnvironmentBoard(monitor.items)
        if board.rows.isEmpty {
            empty
        } else {
            // 환경이 셋을 넘으면 옆으로 민다.
            GeometryReader { space in
                let needed = Self.repoWidth + CGFloat(board.columns.count) * (Self.cellWidth + Self.spacing) + 28
                ScrollView(needed > space.size.width ? .horizontal : []) {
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
                }
            }
            .opacity(monitor.isLost ? 0.75 : 1)
        }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "square.grid.3x2").font(Style.emptySymbol).foregroundColor(Style.secondary).accessibilityHidden(true)
            Text(L("환경에 배포한 실행이 없습니다", "No runs that deploy to an environment")).font(Style.heading)
            Text(monitor.prefs.watchReleases
                ? L("GitHub의 배포 기록에서 브랜치와 환경의 짝을 찾습니다. 처음 켰을 때는 잠시 걸립니다.",
                    "Branches are matched to environments from GitHub deployments. This takes a moment after the first launch.")
                : L("설정에서 「운영에 안 나간 변경」을 켜면 배포 기록을 읽습니다.", "Turn on “Not in production” in Settings to read deployments."))
                .font(Style.detail).foregroundColor(Style.secondary).multilineTextAlignment(.center)
            Spacer()
        }
        .padding(.horizontal, 40).frame(maxWidth: .infinity)
    }

    private func header(_ board: EnvironmentBoard) -> some View {
        HStack(spacing: Self.spacing) {
            Text(L("레포", "Repo")).frame(width: Self.repoWidth, alignment: .leading)
            ForEach(board.columns) { column in
                HStack(spacing: 6) {
                    EnvironmentBadge(environment: column.environment)
                    if column.running > 0 {
                        Text(L("도는 중 \(column.running)", "\(column.running) running")).fontWeight(.semibold).foregroundColor(Style.ink(.running, scheme))
                    }
                    if column.queued > 0 { Text(L("차례 대기 \(column.queued)", "\(column.queued) queued")) }
                    Spacer(minLength: 0)
                }
                .lineLimit(1).padding(.leading, Style.gap).frame(minWidth: Self.cellWidth, maxWidth: .infinity)
            }
        }
        .font(Style.caption).foregroundColor(Style.secondary)
        .padding(.horizontal, 14).padding(.vertical, Style.gap)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }

    private func row(_ row: EnvironmentBoard.Row, _ columns: [EnvironmentBoard.Column]) -> some View {
        HStack(spacing: Self.spacing) {
            Text(row.repo).fontWeight(.semibold).lineLimit(2).truncationMode(.middle).help(row.repo)
                .frame(width: Self.repoWidth, alignment: .leading)
            ForEach(columns) { column in
                Group {
                    if let cell = row.cells[column.environment] {
                        BoardCell(cell: cell, environment: column.environment, lost: monitor.isLost, openLink: openLink)
                    } else {
                        Text("–").foregroundColor(Style.secondary)
                            .accessibilityLabel(L("\(row.repo), \(column.environment.name), 최근 실행 없음", "\(row.repo), \(column.environment.name), no recent run"))
                    }
                }
                .frame(minWidth: Self.cellWidth, maxWidth: .infinity)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct BoardCell: View {
    let cell: EnvironmentBoard.Cell
    let environment: DeployEnvironment
    let lost: Bool
    var openLink: (URL) -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    private var item: Status.Item { cell.item }
    private var run: Run { item.run }
    /// 지금 도는 칸은 바탕까지 칠하고, 봐야 하는 칸은 테두리만 두른다. 둘의 색이 같아 바탕으로 나눈다.
    private var tint: Color? { item.needsAttention ? Style.ink(item.isActive ? .running : item.state, scheme) : nil }

    private var fill: Color {
        item.isActive ? Style.ink(.running, scheme).opacity(hovering ? 0.18 : 0.12) : Color.primary.opacity(hovering ? 0.07 : 0.035)
    }

    var body: some View {
        Button { run.url.map(openLink) } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    StatusGlyph(state: item.state, current: !item.reviewed).scaleEffect(0.8).frame(width: 15, height: 15)
                    Text(item.state.label).fontWeight(.semibold).foregroundColor(tint ?? Style.secondary)
                    if cell.queued > 0 { Text(L("+\(cell.queued) 대기", "+\(cell.queued)")) }
                    Spacer(minLength: 0)
                    if item.state == .running, !lost {
                        Text(run.startedAt, style: .timer).monospacedDigit().fontWeight(.semibold).foregroundColor(tint)
                            .multilineTextAlignment(.trailing).fixedSize()
                    } else {
                        Text(Format.ago(Date().timeIntervalSince(run.startedAt))).fixedSize()
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.85)
                Text(run.headline).font(Style.detail).foregroundColor(.primary).lineLimit(1).truncationMode(.tail)
                if item.isActive, let source = run.source {
                    Text(source).font(.system(size: 10, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                }
                if let starter = run.starter {
                    HStack(spacing: 4) {
                        Avatar(url: run.avatar)
                        Text(starter).lineLimit(1).truncationMode(.tail)
                    }
                }
            }
            .font(Style.caption).foregroundColor(Style.secondary)
            .padding(Style.gap).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(fill, in: RoundedRectangle(cornerRadius: Style.radius))
            .overlay { if let tint { RoundedRectangle(cornerRadius: Style.radius).strokeBorder(tint.opacity(0.45)) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(run.url == nil).onHover { hovering = $0 }
        .help([run.repo, "\(run.source ?? run.branch) → \(environment.name)", "\(run.workflow): \(run.merge?.title ?? run.title)", run.starterNote,
               L("GitHub에서 실행 열기", "Open run on GitHub")].compactMap { $0 }.joined(separator: "\n"))
        .accessibilityLabel([run.repo, environment.name, item.state.label, run.headline, run.starter].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint(L("GitHub 실행 페이지를 엽니다", "Opens the run on GitHub"))
    }
}
