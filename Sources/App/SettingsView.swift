import SwiftUI

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, account, runs, environments, alerts
    var id: Self { self }

    var title: String {
        switch self {
        case .general: return L("일반", "General")
        case .account: return L("계정", "Account")
        case .runs: return L("실행", "Runs")
        case .environments: return L("환경", "Environments")
        case .alerts: return L("알림", "Notifications")
        }
    }
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .account: return "person.crop.circle"
        case .runs: return "play.circle"
        case .environments: return "square.grid.2x2"
        case .alerts: return "bell"
        }
    }
}

/// 창이 열려 있어도 목록에서 고른 쪽으로 옮길 수 있게 창 밖에 둔다.
@MainActor
final class SettingsRoute: ObservableObject {
    @Published var page = SettingsPage.general
}

struct SettingsView: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject var route: SettingsRoute
    var isDemo = false
    var installUpdate: () -> Void = {}
    var openLink: (URL) -> Void = { _ in }

    private static let titleBar: CGFloat = 52

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(route.page.title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 20).frame(height: Self.titleBar)
                Form { content }
                    .formStyle(.grouped).textFieldStyle(.roundedBorder).id(route.page)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // 창은 제목 줄(28pt)만큼 더 커진다. 안쪽은 그 자리까지 채운다.
        .frame(maxHeight: .infinity).ignoresSafeArea()
        .frame(width: 700, height: 540)
    }

    private var sidebar: some View {
        List(selection: Binding(get: { route.page }, set: { route.page = $0 ?? route.page })) {
            ForEach(SettingsPage.allCases) { page in
                HStack {
                    Label(page.title, systemImage: page.symbol)
                    Spacer()
                    if page == .general && monitor.update.isNotice {
                        Circle().fill(Color.accentColor).frame(width: 7, height: 7)
                            .accessibilityLabel(L("업데이트 소식 있음", "Update news"))
                    }
                }
                .tag(page)
            }
        }
        .listStyle(.sidebar)
        .padding(.top, Self.titleBar - 12)
        .background(.regularMaterial)
        .scrollContentBackground(.hidden)
        .frame(width: 172)
        .accessibilityLabel(L("설정 구역", "Settings section"))
    }

    @ViewBuilder private var content: some View {
        switch route.page {
        case .general:
            AboutCard(monitor: monitor, isDemo: isDemo, installUpdate: installUpdate, openLink: openLink)
            LoginItem(isDemo: isDemo)
        case .account: AccountSettings(monitor: monitor, isDemo: isDemo)
        case .runs: runs
        case .environments: EnvironmentSettings(monitor: monitor)
        case .alerts: AlertSettings(monitor: monitor, isDemo: isDemo)
        }
    }

    @ViewBuilder private var runs: some View {
        Section(L("목록", "List")) {
            SettingDays(L("보일 기간", "Period"), L("지난 실행을 며칠까지 볼지 정합니다.", "How many days of past runs to show."), value: $monitor.prefs.windowDays)
        }
        Section {
            SettingField(L("배포 잡 이름에 들어가는 말", "Deploy job names contain"),
                         L("이런 잡을 모두 건너뛴 실행은 「배포 안 됨」으로 보입니다.", "A run that skipped all of these is shown as “Not deployed”."),
                         text: $monitor.prefs.deployKeywords)
            SettingField(L("손으로 배포하는 브랜치", "Manually deployed branches"),
                         L("여기서는 「배포 안 됨」 대신 「배포 대기」로 보입니다.", "Shown as “Ready to deploy” instead."),
                         text: $monitor.prefs.manualBranches)
        } header: {
            Text(L("배포 잡", "Deploy jobs"))
        } footer: {
            Note(L("여러 개는 쉼표로 나눕니다. 운영 배포를 판정한 레포에서는 「배포 대기」 대신 「운영에 안 나간 변경」에 보입니다.",
                   "Separate values with commas. Repos whose production deployments are tracked are listed under “Not in production” instead of “Ready to deploy”."))
        }
    }
}

// MARK: - 일반

/// 앱의 이름과 판, 업데이트. 새 판이 있으면 여기서 바로 바꾼다.
private struct AboutCard: View {
    private static let icon: NSImage = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) } ?? NSApp.applicationIconImage ?? NSImage(size: NSSize(width: 64, height: 64))
    @ObservedObject var monitor: Monitor
    let isDemo: Bool
    var installUpdate: () -> Void
    var openLink: (URL) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Section {
            HStack(spacing: 16) {
                Image(nsImage: Self.icon).resizable().frame(width: 72, height: 72).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Style.tight) {
                    Text("CI Glance").font(.title2.weight(.semibold))
                    Text(L("버전 \(build)", "Version \(build)")).font(Style.detail).foregroundColor(Style.secondary).textSelection(.enabled)
                    state.font(Style.detail).padding(.top, 2)
                }
                Spacer(minLength: Style.gap)
                action
            }
            .padding(.vertical, 6)
        } footer: {
            Note(L("하루에 한 번 새 판을 확인합니다. 받은 파일은 서명을 확인한 뒤에만 바꿉니다.", "Checks for a new version once a day. An update is installed only after its signature is verified."))
        }
    }

    private var build: String { Bundle.main.object(forInfoDictionaryKey: "CIGlanceBuild") as? String ?? "?" }

    @ViewBuilder private var state: some View {
        switch monitor.update {
        case .none: EmptyView()
        case .checking: Text(L("새 판을 확인하는 중입니다", "Checking for a new version")).foregroundColor(Style.secondary)
        case .upToDate:
            Label(L("최신 판입니다", "Up to date"), systemImage: "checkmark.circle.fill").foregroundColor(Style.Ink.success.color(scheme))
        case .available(let release):
            HStack(spacing: Style.gap) {
                Text(Wording.available(release)).fontWeight(.semibold)
                if let url = release.page {
                    Button(L("바뀐 것 보기", "What's new")) { openLink(url) }.buttonStyle(.link)
                }
            }
        case .installing(let release):
            Text(Wording.installing(release) + L(". 끝나면 앱을 다시 켭니다.", ". The app restarts when it is done.")).foregroundColor(Style.secondary)
        case .failed(let text, _):
            Text(text).foregroundColor(Style.Ink.danger.color(scheme)).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var action: some View {
        switch monitor.update {
        case .checking, .installing: ProgressView().controlSize(.small)
        case .available: Button(L("업데이트", "Update"), action: installUpdate).buttonStyle(.borderedProminent).controlSize(.large)
        case .failed(_, .some): Button(L("다시 시도", "Try again"), action: installUpdate).controlSize(.large)
        default:
            Button(L("업데이트 확인", "Check for updates")) { Task { await monitor.checkForUpdate(manual: !isDemo) } }
                .controlSize(.large).disabled(isDemo)
        }
    }
}

// MARK: - 알림

private struct AlertSettings: View {
    @ObservedObject var monitor: Monitor
    let isDemo: Bool
    @State private var blocked = false

    var body: some View {
        Section {
            Toggle(isOn: $monitor.prefs.notify) {
                Text(L("알림 보내기", "Send notifications"))
                Text(monitor.prefs.watchReleases
                    ? L("실패했을 때, 다시 성공했을 때, 운영 배포가 늦어졌을 때, 앱의 새 판이 나왔을 때 알립니다.", "For failures, recoveries, overdue production deployments and new versions of the app.")
                    : L("실패했을 때, 다시 성공했을 때, 앱의 새 판이 나왔을 때 알립니다.", "For failures, recoveries and new versions of the app."))
            }
            if monitor.prefs.notify && blocked {
                HStack {
                    Label(L("macOS 설정에서 CI Glance의 알림이 꺼져 있습니다.", "Notifications for CI Glance are off in System Settings."), systemImage: "exclamationmark.triangle")
                        .font(Style.detail)
                    Spacer()
                    Button(L("알림 설정 열기", "Open Notification Settings")) {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                    }
                }
            }
        }
        .task(id: monitor.prefs.notify) { await checkNotifications() }
        if monitor.prefs.notify {
            Section {
                Toggle(isOn: $monitor.prefs.quiet.enabled) {
                    Text(L("알림을 끄는 시간대", "Quiet hours"))
                    Text(L("이때의 알림은 나중에 다시 보내지 않습니다. 목록에는 그대로 보입니다.", "Notifications in this period are not sent later. The list still shows everything."))
                }
                if monitor.prefs.quiet.enabled {
                    DatePicker(L("시작", "From"), selection: minutes(\.start), displayedComponents: .hourAndMinute)
                    DatePicker(L("끝", "To"), selection: minutes(\.end), displayedComponents: .hourAndMinute)
                }
            }
        }
    }

    private func minutes(_ path: WritableKeyPath<QuietHours, Int>) -> Binding<Date> {
        let midnight = Calendar.current.startOfDay(for: Date())
        return Binding(
            get: { Calendar.current.date(byAdding: .minute, value: monitor.prefs.quiet[keyPath: path], to: midnight) ?? midnight },
            set: { monitor.prefs.quiet[keyPath: path] = QuietHours.minute(of: $0) })
    }

    private func checkNotifications() async {
        guard !isDemo, monitor.prefs.notify else { return }
        // 연결하기 전에는 묻지 않는다. 첫 연결 때 AppDelegate가 묻는다.
        if monitor.lastContact != nil { await Notifier.askPermission() }
        blocked = await Notifier.center.notificationSettings().authorizationStatus == .denied
    }
}

// MARK: - 같이 쓰는 조각

struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(Style.detail).foregroundColor(Style.secondary).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 이름과 한 줄 설명을 왼쪽에, 글 칸을 오른쪽에 둔다. 쓰는 대로 저장한다.
struct SettingField: View {
    let title: String, detail: String
    @Binding var text: String
    var prompt = ""

    init(_ title: String, _ detail: String, text: Binding<String>, prompt: String = "") {
        (self.title, self.detail, self.prompt) = (title, detail, prompt)
        _text = text
    }

    var body: some View {
        LabeledContent {
            TextField(title, text: $text, prompt: Text(prompt)).labelsHidden().multilineTextAlignment(.leading).frame(width: 200).accessibilityLabel(title)
        } label: {
            Text(title)
            Text(detail)
        }
    }
}

struct SettingDays: View {
    let title: String, detail: String
    @Binding var value: Int

    init(_ title: String, _ detail: String, value: Binding<Int>) {
        (self.title, self.detail) = (title, detail)
        _value = value
    }

    var body: some View {
        LabeledContent {
            Stepper(value: $value, in: 1...30) { Text(L("\(value)일", plural(value, "day"))).monospacedDigit() }
                .accessibilityLabel(title).accessibilityValue(L("\(value)일", plural(value, "day")))
        } label: {
            Text(title)
            Text(detail)
        }
    }
}
