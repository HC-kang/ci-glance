import SwiftUI

/// 「환경별」 화면의 칸과 운영 배포 판정을 정한다.
struct EnvironmentSettings: View {
    @ObservedObject var monitor: Monitor
    @State private var dragged: String?
    @State private var typing = false

    private var order: EnvironmentOrder { .init(found: monitor.environmentNames, patterns: Prefs.list(monitor.prefs.boardEnvironments)) }

    var body: some View {
        board
        releases
    }

    // MARK: - 표에 보일 환경

    private var board: some View {
        Section {
            if !monitor.prefs.watchReleases {
                HStack {
                    Note(L("배포 기록을 읽지 않아 환경을 찾지 못합니다.", "Deployments aren't read, so environments can't be found."))
                    Spacer()
                    Button(L("배포 기록 읽기", "Read deployments")) { monitor.prefs.watchReleases = true }
                }
            } else {
                let order = order
                if order.rows.isEmpty {
                    Note(L("아직 찾은 환경이 없습니다. 처음 켰을 때는 잠시 걸립니다.", "No environments found yet. This takes a moment after the first launch."))
                }
                ForEach(Array(order.rows.enumerated()), id: \.element.id) { index, row in
                    line(row, at: index, of: order)
                    if index == BoardView.fitting - 1 && order.shownCount > BoardView.fitting {
                        Text(L("↑ 여기까지 한 화면에 보입니다", "↑ Visible without scrolling")).font(Style.caption).foregroundColor(Style.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                DisclosureGroup(L("직접 쓰기", "Edit as text"), isExpanded: $typing) {
                    SettingField(L("보일 환경과 순서", "Environments, in order"),
                                 L("쉼표로 나눕니다. *를 쓸 수 있고, 비우면 모두 보입니다.", "Separate with commas. You can use *. Leave empty to show all."),
                                 text: $monitor.prefs.boardEnvironments, prompt: L("자동", "Automatic"))
                }
            }
        } header: {
            HStack {
                Text(L("「환경별」 화면에 보일 환경", "Shown in Environments"))
                Spacer()
                Button(L("자동으로", "Use automatic")) { monitor.prefs.boardEnvironments = "" }
                    .buttonStyle(.borderless).font(Style.detail).disabled(monitor.prefs.boardEnvironments.trimmed.isEmpty)
            }
        } footer: {
            if order.shownCount > BoardView.fitting {
                Note(L("자주 보는 환경을 위로 옮기거나, 보지 않는 환경을 끄면 옆으로 밀지 않아도 됩니다.",
                       "Move the ones you check most to the top, or turn off the ones you don't, to avoid scrolling sideways."))
            }
        }
    }

    private func line(_ row: EnvironmentOrder.Row, at index: Int, of order: EnvironmentOrder) -> some View {
        HStack(spacing: 10) {
            Toggle(L("\(row.name) 보이기", "Show \(row.name)"), isOn: Binding(get: { row.isShown }, set: { _ in edit { $0.toggle(row.id) } }))
                .toggleStyle(.checkbox).labelsHidden().disabled(!order.canToggle(row.id))
            if row.isFound {
                EnvironmentBadge(environment: .init(row.name, production: Prefs.list(monitor.prefs.releaseEnvironments)))
                    .opacity(row.isShown ? 1 : 0.45)
            } else {
                Text(row.name).font(Style.code)
                Text(L("찾지 못함", "Not found")).font(Style.caption).foregroundColor(Style.secondary)
            }
            Spacer()
            if row.isShown {
                HStack(spacing: 0) {
                    shift(row, "chevron.up", L("\(row.name) 위로", "Move \(row.name) up"), to: index - 1, enabled: index > 0)
                    shift(row, "chevron.down", L("\(row.name) 아래로", "Move \(row.name) down"), to: index + 1, enabled: index < order.shownCount - 1)
                }
                Image(systemName: "line.3.horizontal").foregroundColor(Style.secondary).accessibilityHidden(true)
                    .help(L("끌어서 순서 바꾸기", "Drag to reorder"))
            }
        }
        .contentShape(Rectangle())
        .onDrag {
            dragged = row.isShown ? row.id : nil
            return NSItemProvider(object: row.name as NSString)
        }
        .onDrop(of: [.text], delegate: Reorder(dragged: $dragged) { id in
            if row.isShown, id != row.id { edit { $0.move(id, to: index) } }
        })
    }

    private func shift(_ row: EnvironmentOrder.Row, _ symbol: String, _ title: String, to target: Int, enabled: Bool) -> some View {
        Button { edit { $0.move(row.id, to: target) } } label: {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).frame(width: 22, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundColor(Style.secondary).opacity(enabled ? 1 : 0.3).disabled(!enabled).help(title).accessibilityLabel(title)
    }

    private func edit(_ change: (inout EnvironmentOrder) -> Void) {
        var next = order
        change(&next)
        withAnimation(.easeOut(duration: 0.15)) { monitor.prefs.boardEnvironments = next.setting }
    }

    /// 끄는 동안 지나가는 줄의 자리로 바로 옮긴다.
    private struct Reorder: DropDelegate {
        @Binding var dragged: String?
        var enter: (String) -> Void

        func validateDrop(info: DropInfo) -> Bool { dragged != nil }
        func dropEntered(info: DropInfo) { if let dragged { enter(dragged) } }
        func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
        func performDrop(info: DropInfo) -> Bool { dragged = nil; return true }
    }

    // MARK: - 운영에 안 나간 변경

    private var releases: some View {
        Section {
            Toggle(isOn: $monitor.prefs.watchReleases) {
                Text(L("병합했지만 운영에 안 나간 변경 보기", "Show merged changes not in production"))
                Text(L("GitHub의 배포 기록에서 마지막 운영 배포와 지금 브랜치를 비교합니다. 끄면 「환경별」 화면도 비어 있습니다.",
                       "Compares the last production deployment on GitHub with the branch. Turning this off also empties Environments."))
            }
            if monitor.prefs.watchReleases {
                SettingField(L("운영 환경 이름", "Production environments"),
                             L("여러 개는 쉼표로 나눕니다. *를 쓸 수 있습니다.", "Separate with commas. You can use *."),
                             text: $monitor.prefs.releaseEnvironments)
                SettingField(L("배포와 상관없는 경로", "Paths that need no deploy"),
                             L("이 경로만 바뀐 변경은 세지 않습니다.", "Changes only in these paths are not counted."),
                             text: $monitor.prefs.releaseIgnore)
                SettingDays(L("기다리는 날", "Days to wait"),
                            L("병합하고 이만큼 지나면 메뉴 막대에 세고 알립니다.", "After this, a merge is counted in the menu bar and you are notified."),
                            value: $monitor.prefs.releaseDays)
            }
        } header: {
            Text(L("운영에 안 나간 변경", "Not in production"))
        } footer: {
            let counts = monitor.releaseCounts
            if monitor.prefs.watchReleases && counts.judged + counts.none > 0 {
                Note(L("레포 \(counts.judged)개를 판정하고 있습니다. 운영 배포 기록이 없는 \(counts.none)개는 판정하지 않습니다.",
                       "Repos tracked: \(counts.judged). Repos without production deployments, not tracked: \(counts.none)."))
            }
        }
    }
}
