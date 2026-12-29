import SwiftUI

struct SettingsView: View {
    private static let icon: NSImage = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) } ?? NSApp.applicationIconImage ?? NSImage(size: NSSize(width: 48, height: 48))
    @ObservedObject var monitor: Monitor
    var isDemo = false
    var installUpdate: () -> Void = {}

    @State private var accounts: [String] = []
    @State private var accountNote: String?
    @State private var owners: [String] = []
    @State private var ownerNote: String?
    @State private var ownerDraft = ""
    @State private var ghPathDraft = ""
    @State private var tokenDraft = ""
    @State private var tokenNote: String?
    @State private var tokenVersion = 0
    @State private var notificationsBlocked = false

    private enum Page: CaseIterable {
        case account, rules, usage
        var title: String {
            switch self {
            case .account: return L("계정과 조직", "Account")
            case .rules: return L("실행과 알림", "Runs & Alerts")
            case .usage: return L("GitHub 호출", "GitHub Usage")
            }
        }
    }
    @State private var page = Page.account

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: Self.icon).resizable()
                    .frame(width: 48, height: 48).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Style.tight) {
                    Text("CI Glance").font(Style.title)
                    Text(monitor.prefs.isConfigured ? monitor.glance.text : L("계정을 확인하고 조직을 고르세요.", "Choose an account and an organization."))
                        .font(Style.detail).foregroundColor(Style.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, Style.inset).padding(.vertical, 12)
            Picker(L("설정 구역", "Settings section"), selection: $page) {
                ForEach(Page.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 20)
            Form {
                switch page {
                case .account:
                    connection
                    organization
                    advancedFields
                    LoginItem(isDemo: isDemo)
                case .rules:
                    deploys
                    releases
                    board
                    alerts
                case .usage:
                    status
                }
            }
            .formStyle(.grouped)
            .textFieldStyle(.roundedBorder)
        }
        .frame(width: 510, height: 560)
        .onAppear {
            ghPathDraft = monitor.prefs.ghPath
            ownerDraft = monitor.prefs.owner
        }
        .onChange(of: monitor.prefs.method) { _ in
            draftAccount = nil
            ownerDraft = monitor.prefs.owner
        }
        .task(id: "\(monitor.prefs.method) \(monitor.prefs.ghPath) \(reload)") { await loadAccounts() }
        .task(id: "\(monitor.prefs.method) \(selectedAccount) \(monitor.prefs.ghPath) \(tokenVersion) \(reload)") { await loadOwners() }
        .task(id: monitor.prefs.notify) { await checkNotifications() }
    }

    // MARK: - 연결

    @State private var draftAccount: String?
    @State private var advanced = false
    @State private var loadingOwners = false
    @State private var reload = 0

    private var selectedAccount: String { draftAccount ?? monitor.prefs.account }

    private func choice(_ name: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).frame(width: 20).foregroundColor(selected ? .accentColor : Style.secondary)
                Text(name).fontWeight(selected ? .semibold : .regular)
                Spacer()
                if selected {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var connection: some View {
        Section {
            if monitor.prefs.method == .gh {
                ForEach(accounts, id: \.self) { name in
                    choice(name, symbol: "person.circle", selected: name == selectedAccount) { pickAccount(name) }
                }
                if let accountNote { note(accountNote) }
                else if accounts.isEmpty { ProgressView().controlSize(.small).accessibilityLabel(L("계정 불러오는 중", "Loading accounts")) }
                else if !selectedAccount.isEmpty && !accounts.contains(selectedAccount) {
                    note(L("저장한 계정이 gh 목록에 없습니다. 다른 계정을 선택하세요.", "The saved account is no longer in gh. Choose another one."))
                }
            } else {
                note(L("키체인에 저장한 토큰을 사용합니다.", "Using the token saved in the keychain."))
            }
        } header: {
            HStack {
                Text(L("1. GitHub 계정", "1. GitHub account"))
                Spacer()
                Button(L("다시 불러오기", "Reload")) { reload += 1 }.buttonStyle(.borderless).font(Style.detail)
            }
        }
    }

    private var advancedFields: some View {
        Section {
            DisclosureGroup(L("고급 설정", "Advanced"), isExpanded: $advanced) {
                Picker(L("인증", "Sign-in"), selection: $monitor.prefs.method) {
                    Text(L("gh CLI 로그인", "gh CLI")).tag(Prefs.Method.gh)
                    Text(L("붙여 넣은 토큰", "Pasted token")).tag(Prefs.Method.pasted)
                }.pickerStyle(.segmented)
                if monitor.prefs.method == .gh {
                    savedField(L("gh 위치", "gh location"), $ghPathDraft, prompt: L("자동으로 찾기", "Find automatically"),
                               canSave: ghPathDraft != monitor.prefs.ghPath, saveLabel: L("gh 위치 저장", "Save gh location"), save: savePath)
                    note(L("gh의 활성 계정은 바꾸지 않습니다. 토큰은 메모리에만 둡니다.", "The active gh account is not changed. The token is kept in memory only."))
                } else {
                    SecureField(L("토큰", "Token"), text: $tokenDraft, prompt: Text("github_pat_…"))
                    HStack {
                        Button(L("키체인에 저장", "Save to keychain"), action: saveToken).disabled(!GH.isToken(trimmedToken))
                        Button(L("저장한 토큰 지우기", "Delete saved token")) {
                            guard !isDemo else { return }
                            Keychain.delete()
                            tokenNote = L("토큰을 지웠습니다.", "Token deleted.")
                            tokenVersion += 1
                            monitor.reconnect()
                        }
                    }.disabled(isDemo)
                    note(tokenNote ?? L("필요한 권한은 Actions 읽기와 Metadata 읽기입니다.", "Required permissions: read access to Actions and Metadata."))
                }
            }
        }
    }

    private var organization: some View {
        Section(L("2. 지켜볼 조직", "2. Organization to watch")) {
            if monitor.prefs.method == .gh && selectedAccount.isEmpty {
                note(L("먼저 위에서 계정을 고르세요.", "Choose an account above first."))
            } else {
                organizationFields
            }
        }
    }

    @ViewBuilder private var organizationFields: some View {
        if draftAccount != nil { note(L("조직을 고르면 계정과 조직이 함께 바뀝니다.", "The account changes when you choose an organization.")) }
        if loadingOwners { ProgressView().controlSize(.small).accessibilityLabel(L("조직 불러오는 중", "Loading organizations")) }
        ForEach(ownerChoices, id: \.self) { name in
            let personal = name == owners.first
            choice(personal ? L("\(name) (내 계정)", "\(name) (my account)") : name,
                   symbol: personal ? "person" : "building.2",
                   selected: draftAccount == nil && name == monitor.prefs.owner) { pickOwner(name) }
        }
        savedField(L("직접 쓰기", "Other"), $ownerDraft, prompt: L("조직 이름", "Organization name"),
                   canSave: Prefs.isOwner(ownerDraft) && (draftAccount != nil || ownerDraft != monitor.prefs.owner),
                   saveLabel: L("조직 이름 저장", "Save organization name"), save: saveOwner)
        if !ownerDraft.isEmpty && !Prefs.isOwner(ownerDraft) {
            note(L("영문자, 숫자, 하이픈, 밑줄만 쓸 수 있습니다. 하이픈으로 시작할 수 없습니다.", "Use only letters, digits, hyphens and underscores. It can't start with a hyphen."))
        }
        if let ownerNote { note(ownerNote) }
    }

    /// 저장을 눌러야 반영되는 글 칸.
    private func savedField(_ title: String, _ text: Binding<String>, prompt: String, canSave: Bool, saveLabel: String,
                            save: @escaping () -> Void) -> some View {
        HStack {
            TextField(title, text: text, prompt: Text(prompt)).onSubmit(save)
            Button(L("저장", "Save"), action: save).disabled(!canSave).accessibilityLabel(saveLabel)
        }
    }

    private func savePath() {
        ghPathDraft = ghPathDraft.trimmed
        monitor.prefs.ghPath = ghPathDraft
    }

    private func saveOwner() {
        if Prefs.isOwner(ownerDraft) { pickOwner(ownerDraft) }
    }

    private var ownerChoices: [String] {
        let owner = monitor.prefs.owner
        return draftAccount != nil || owners.contains(owner) || owner.isEmpty ? owners : owners + [owner]
    }

    private func pickAccount(_ name: String) {
        guard name != selectedAccount else { return }
        owners = []
        ownerNote = nil
        draftAccount = name == monitor.prefs.account ? nil : name
        ownerDraft = draftAccount == nil ? monitor.prefs.owner : ""
    }

    private func pickOwner(_ name: String) {
        ownerDraft = name
        monitor.prefs = monitor.prefs.connecting(account: selectedAccount, owner: name)
        draftAccount = nil
    }

    private var trimmedToken: String { tokenDraft.trimmed }

    private func saveToken() {
        guard !isDemo else { return }
        do {
            try Keychain.save(trimmedToken)
            tokenNote = L("토큰을 저장했습니다.", "Token saved.")
        } catch {
            tokenNote = L("키체인에 저장하지 못했습니다.", "Can't save to the keychain.")
        }
        tokenDraft = ""
        tokenVersion += 1
        monitor.reconnect()
    }

    private func loadAccounts() async {
        guard monitor.prefs.method == .gh else { return }
        do {
            let examples = monitor.prefs.account.isEmpty ? [Demo.login] : [Demo.login, "demo-build"]
            let found = isDemo ? examples : try await GH.accounts(path: monitor.prefs.ghPath)
            guard !Task.isCancelled else { return }
            accounts = found
            if draftAccount == nil, let account = monitor.prefs.suggestedAccount(found) { monitor.prefs.account = account }
            accountNote = nil
        } catch {
            guard !Task.isCancelled else { return }
            accounts = []
            accountNote = Monitor.Trouble.token(error as? TokenError ?? .ghMissing).notice.text
        }
    }

    private func loadOwners() async {
        owners = []
        ownerNote = nil
        var prefs = monitor.prefs
        prefs.account = selectedAccount
        loadingOwners = false
        guard prefs.method == .pasted || !prefs.account.isEmpty else { return }
        do {
            if isDemo {
                owners = prefs.account == "demo-build" ? ["demo-build", "demo-lab"] : [Demo.login, "demo-space"]
                return
            }
            loadingOwners = true
            defer { if !Task.isCancelled { loadingOwners = false } }
            let found = try await monitor.owners(prefs)
            guard !Task.isCancelled else { return }
            owners = found.names
            ownerNote = found.partial ? L("SSO 승인을 받지 않은 조직은 목록에 없습니다. 이름을 직접 써 주세요.", "Organizations without SSO authorization are not listed. Type the name instead.") : nil
        } catch {
            guard !Task.isCancelled else { return }
            ownerNote = error as? APIError == .denied
                ? L("이 토큰으로는 조직 목록을 볼 수 없습니다. 이름을 직접 써 주세요.", "This token can't list organizations. Type the name instead.")
                : Monitor.Trouble(error).notice.text
        }
    }

    // MARK: - 판정과 알림

    private var deploys: some View {
        Section(L("실행 판정 (자동 저장)", "Runs (saved automatically)")) {
            TextField(L("배포 잡 이름에 들어가는 말", "Deploy job names contain"), text: $monitor.prefs.deployKeywords)
            TextField(L("손으로 배포하는 브랜치", "Manually deployed branches"), text: $monitor.prefs.manualBranches)
            Stepper(L("최근 \(monitor.prefs.windowDays)일의 실행을 봅니다", "Show runs from the last " + plural(monitor.prefs.windowDays, "day")), value: $monitor.prefs.windowDays, in: 1...30)
            note(L("실행은 성공했는데 배포 잡을 모두 건너뛰었으면 「배포 안 됨」으로 보입니다. 손으로 배포하는 브랜치는 「배포 대기」로 보이고, 운영 배포를 판정한 레포에서는 「운영에 안 나간 변경」이 대신합니다. 여러 개는 쉼표로 나눕니다.", "A successful run that skipped every deploy job is shown as “Not deployed”. On manually deployed branches it is “Ready to deploy”, or listed under “Not in production” when production deployments are tracked. Separate values with commas."))
        }
    }

    private var releases: some View {
        Section(L("운영 배포 판정 (자동 저장)", "Production deployments (saved automatically)")) {
            Toggle(L("병합했지만 운영에 안 나간 변경 보기", "Show merged changes not in production"), isOn: $monitor.prefs.watchReleases)
            if monitor.prefs.watchReleases {
                TextField(L("운영 환경 이름", "Production environments"), text: $monitor.prefs.releaseEnvironments)
                TextField(L("배포와 상관없는 경로", "Paths that need no deploy"), text: $monitor.prefs.releaseIgnore)
                Stepper(L("병합 뒤 \(monitor.prefs.releaseDays)일이 지나면 세고 알립니다", "Count and notify " + plural(monitor.prefs.releaseDays, "day") + " after a merge"), value: $monitor.prefs.releaseDays, in: 1...30)
                note(L("GitHub의 배포 기록에서 마지막으로 성공한 운영 배포와 배포하는 브랜치를 비교합니다. 바뀐 파일이 모두 상관없는 경로에 있으면 세지 않습니다. 여러 개는 쉼표로 나누고, *를 쓸 수 있습니다.", "Compares the last successful production deployment on GitHub with its branch. Changes only in the paths above are not counted. Separate values with commas. You can use *."))
                let counts = monitor.releaseCounts
                if counts.judged + counts.none > 0 {
                    note(L("운영 배포를 판정한 레포는 \(counts.judged)개입니다. 운영 배포 기록이 없는 레포 \(counts.none)개는 판정하지 않습니다.", "Repos tracked: \(counts.judged). Repos without production deployments, not tracked: \(counts.none)."))
                }
            }
        }
    }

    private var board: some View {
        Section(L("환경별 화면 (자동 저장)", "Environments view (saved automatically)")) {
            TextField(L("보일 환경과 순서", "Environments, in order"), text: $monitor.prefs.boardEnvironments, prompt: Text(L("자동", "Automatic")))
            let names = monitor.environmentNames
            let found = names.isEmpty ? "" : L(" 찾은 환경: ", " Found: ") + names.prefix(12).joined(separator: ", ") + (names.count > 12 ? L(" 등", " and more") : "") + "."
            note(L("비워 두면 찾은 환경을 모두 보이고 순서도 자동으로 정합니다. 바꾸려면 보일 환경만 순서대로 쓰고 쉼표로 나눕니다. *를 쓸 수 있습니다.", "Leave empty to show every environment in automatic order. To change it, list the ones to show, in order, separated by commas. You can use *.") + found)
            if !monitor.prefs.watchReleases {
                note(L("위의 「병합했지만 운영에 안 나간 변경 보기」를 켜야 배포 기록을 읽어 환경을 찾습니다.", "Environments are found only while “Show merged changes not in production” above is on."))
            }
        }
    }

    private var alerts: some View {
        Section(L("알림", "Notifications")) {
            Toggle(monitor.prefs.watchReleases ? L("실패, 다시 성공, 늦어진 운영 배포 알리기", "Failures, recoveries and overdue deployments") : L("실패했을 때와 다시 성공했을 때 알리기", "Failures and recoveries"), isOn: $monitor.prefs.notify)
            if monitor.prefs.notify {
                if notificationsBlocked {
                    HStack {
                        note(L("macOS 설정에서 CI Glance의 알림이 꺼져 있습니다.", "Notifications for CI Glance are off in System Settings."))
                        Spacer()
                        Button(L("알림 설정 열기", "Open Notification Settings")) {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                        }
                    }
                }
                Toggle(L("알림을 끄는 시간대", "Quiet hours"), isOn: $monitor.prefs.quiet.enabled)
                if monitor.prefs.quiet.enabled {
                    DatePicker(L("시작", "From"), selection: minutes(\.start), displayedComponents: .hourAndMinute)
                    DatePicker(L("끝", "To"), selection: minutes(\.end), displayedComponents: .hourAndMinute)
                    note(L("이 시간대의 알림은 나중에 다시 보내지 않습니다. 목록에는 그대로 보입니다.", "Notifications in this period are not sent later. The list still shows everything."))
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
        notificationsBlocked = await Notifier.center.notificationSettings().authorizationStatus == .denied
    }

    private var status: some View {
        Section(L("GitHub 호출", "GitHub Usage")) {
            LabeledContent(L("지난 1시간에 보낸 요청", "Requests in the last hour"), value: L("\(monitor.usage.sent)번", "\(monitor.usage.sent)"))
            LabeledContent(L("그중 한도를 쓴 요청", "Counted against the limit"), value: L("\(monitor.usage.counted)번", "\(monitor.usage.counted)"))
            if let rate = monitor.usage.rate {
                VStack(alignment: .leading, spacing: Style.gap) {
                    LabeledContent(L("남은 한도", "Remaining"), value: L("\(rate.limit)번 중 \(rate.remaining)번", "\(rate.remaining) of \(rate.limit)"))
                    ProgressView(value: Double(rate.remaining), total: Double(max(1, rate.limit)))
                        .accessibilityLabel(L("남은 호출 한도", "Remaining requests"))
                    note(L("\(Format.time(rate.reset))에 한도가 풀립니다.", "The limit resets at \(Format.time(rate.reset))."))
                }
            }
            LabeledContent(L("앱 버전", "App version")) {
                HStack {
                    Text(Bundle.main.object(forInfoDictionaryKey: "CIGlanceBuild") as? String ?? "?")
                    Button(L("업데이트 확인", "Check for updates")) { Task { await monitor.checkForUpdate(manual: !isDemo) } }
                        .disabled(isDemo || monitor.update == .checking || monitor.update.isInstalling)
                }
            }
            updateState
        }
    }

    @ViewBuilder private var updateState: some View {
        switch monitor.update {
        case .none: EmptyView()
        case .checking: note(L("새 판을 확인하는 중입니다.", "Checking for a new version."))
        case .upToDate: note(L("최신 판입니다. 하루에 한 번 새 판을 확인합니다.", "You have the latest version. The app checks once a day."))
        case .available(let release):
            HStack {
                note(Wording.available(release) + ".")
                Spacer()
                Button(L("업데이트", "Update")) { installUpdate() }
            }
        case .installing(let release): note(Wording.installing(release) + L(". 끝나면 앱을 다시 켭니다.", ". The app restarts when it is done."))
        case .failed(let text, _): note(text)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Style.detail).foregroundColor(Style.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
