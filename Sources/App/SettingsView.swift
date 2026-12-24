import SwiftUI
import UserNotifications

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

    private enum Page: String, CaseIterable {
        case account = "계정과 조직", rules = "실행과 알림", usage = "GitHub 호출"
    }
    @State private var page = Page.account

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: Self.icon).resizable()
                    .frame(width: 48, height: 48).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Style.tight) {
                    Text("CI Glance").font(Style.title)
                    Text(monitor.prefs.isConfigured ? monitor.glance.text : "계정을 확인하고 조직을 고르세요.")
                        .font(Style.detail).foregroundColor(Style.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, Style.inset).padding(.vertical, 12)
            Picker("설정 구역", selection: $page) {
                ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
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
                else if accounts.isEmpty { ProgressView().controlSize(.small).accessibilityLabel("계정 불러오는 중") }
                else if !selectedAccount.isEmpty && !accounts.contains(selectedAccount) {
                    note("저장한 계정이 gh 목록에 없습니다. 다른 계정을 선택하세요.")
                }
            } else {
                note("키체인에 저장한 토큰을 사용합니다.")
            }
        } header: {
            HStack {
                Text("1. GitHub 계정")
                Spacer()
                Button("다시 불러오기") { reload += 1 }.buttonStyle(.borderless).font(Style.detail)
            }
        }
    }

    private var advancedFields: some View {
        Section {
            DisclosureGroup("고급 설정", isExpanded: $advanced) {
                Picker("인증", selection: $monitor.prefs.method) {
                    Text("gh CLI 로그인").tag(Prefs.Method.gh)
                    Text("붙여 넣은 토큰").tag(Prefs.Method.pasted)
                }.pickerStyle(.segmented)
                if monitor.prefs.method == .gh {
                    HStack {
                        TextField("gh 위치", text: $ghPathDraft, prompt: Text("자동으로 찾기")).onSubmit(savePath)
                        Button("저장", action: savePath).disabled(ghPathDraft == monitor.prefs.ghPath)
                            .accessibilityLabel("gh 위치 저장")
                    }
                    note("gh의 활성 계정은 바꾸지 않습니다. 토큰은 메모리에만 둡니다.")
                } else {
                    SecureField("토큰", text: $tokenDraft, prompt: Text("github_pat_…"))
                    HStack {
                        Button("키체인에 저장", action: saveToken).disabled(!GH.isToken(trimmedToken))
                        Button("저장한 토큰 지우기") {
                            guard !isDemo else { return }
                            Keychain.delete()
                            tokenNote = "토큰을 지웠습니다."
                            tokenVersion += 1
                            monitor.reconnect()
                        }
                    }.disabled(isDemo)
                    note(tokenNote ?? "필요한 권한은 Actions 읽기와 Metadata 읽기입니다.")
                }
            }
        }
    }

    private var organization: some View {
        Section("2. 지켜볼 조직") {
            if monitor.prefs.method == .gh && selectedAccount.isEmpty {
                note("먼저 위에서 계정을 고르세요.")
            } else {
                organizationFields
            }
        }
    }

    @ViewBuilder private var organizationFields: some View {
        if draftAccount != nil { note("조직을 고르면 계정과 조직이 함께 바뀝니다.") }
        if loadingOwners { ProgressView().controlSize(.small).accessibilityLabel("조직 불러오는 중") }
        ForEach(ownerChoices, id: \.self) { name in
            let personal = name == owners.first
            choice(personal ? "\(name) (내 계정)" : name,
                   symbol: personal ? "person" : "building.2",
                   selected: draftAccount == nil && name == monitor.prefs.owner) { pickOwner(name) }
        }
        HStack {
            TextField("직접 쓰기", text: $ownerDraft, prompt: Text("조직 이름"))
                .onSubmit(saveOwner)
            Button("저장", action: saveOwner)
                .disabled(!Prefs.isOwner(ownerDraft) || (draftAccount == nil && ownerDraft == monitor.prefs.owner))
                .accessibilityLabel("조직 이름 저장")
        }
        if !ownerDraft.isEmpty && !Prefs.isOwner(ownerDraft) {
            note("영문자, 숫자, 하이픈, 밑줄만 쓸 수 있습니다. 하이픈으로 시작할 수 없습니다.")
        }
        if let ownerNote { note(ownerNote) }
    }

    private func savePath() {
        ghPathDraft = ghPathDraft.trimmingCharacters(in: .whitespacesAndNewlines)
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

    private var trimmedToken: String { tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func saveToken() {
        guard !isDemo else { return }
        do {
            try Keychain.save(trimmedToken)
            tokenNote = "토큰을 저장했습니다."
        } catch {
            tokenNote = "키체인에 저장하지 못했습니다."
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
        guard prefs.method == .pasted || !prefs.account.isEmpty else { owners = []; return }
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
            ownerNote = found.partial ? "SSO 승인을 받지 않은 조직은 목록에 없습니다. 이름을 직접 써 주세요." : nil
        } catch {
            guard !Task.isCancelled else { return }
            owners = []
            let trouble: Monitor.Trouble
            switch error {
            case let error as TokenError: trouble = .token(error)
            case APIError.unauthorized: trouble = .unauthorized
            case APIError.denied:
                ownerNote = "이 토큰으로는 조직 목록을 볼 수 없습니다. 이름을 직접 써 주세요."
                return
            default: trouble = .offline
            }
            ownerNote = trouble.notice.text
        }
    }

    // MARK: - 판정과 알림

    private var deploys: some View {
        Section("실행 판정 (자동 저장)") {
            TextField("배포 잡 이름에 들어가는 말", text: $monitor.prefs.deployKeywords)
            TextField("손으로 배포하는 브랜치", text: $monitor.prefs.manualBranches)
            Stepper("최근 \(monitor.prefs.windowDays)일의 실행을 봅니다", value: $monitor.prefs.windowDays, in: 1...30)
            note("실행은 성공했는데 배포 잡을 모두 건너뛰었으면 「배포 안 됨」으로 보입니다. 손으로 배포하는 브랜치는 「배포 대기」로 보이고, 운영 배포를 판정한 레포에서는 「운영에 안 나간 변경」이 대신합니다. 여러 개는 쉼표로 나눕니다.")
        }
    }

    private var releases: some View {
        Section("운영 배포 판정 (자동 저장)") {
            Toggle("병합했지만 운영에 안 나간 변경 보기", isOn: $monitor.prefs.watchReleases)
            if monitor.prefs.watchReleases {
                TextField("운영 환경 이름", text: $monitor.prefs.releaseEnvironments)
                TextField("배포와 상관없는 경로", text: $monitor.prefs.releaseIgnore)
                Stepper("병합 뒤 \(monitor.prefs.releaseDays)일이 지나면 세고 알립니다", value: $monitor.prefs.releaseDays, in: 1...30)
                note("GitHub의 배포 기록에서 마지막으로 성공한 운영 배포와 배포하는 브랜치를 비교합니다. 바뀐 파일이 모두 상관없는 경로에 있으면 세지 않습니다. 여러 개는 쉼표로 나누고, *를 쓸 수 있습니다.")
                let counts = monitor.releaseCounts
                if counts.judged + counts.none > 0 {
                    note("운영 배포를 판정한 레포는 \(counts.judged)개입니다. 운영 배포 기록이 없는 레포 \(counts.none)개는 판정하지 않습니다.")
                }
            }
        }
    }

    private var alerts: some View {
        Section("알림") {
            Toggle(monitor.prefs.watchReleases ? "실패, 다시 성공, 늦어진 운영 배포 알리기" : "실패했을 때와 다시 성공했을 때 알리기", isOn: $monitor.prefs.notify)
            if monitor.prefs.notify {
                if notificationsBlocked {
                    HStack {
                        note("macOS 설정에서 CI Glance의 알림이 꺼져 있습니다.")
                        Spacer()
                        Button("알림 설정 열기") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                        }
                    }
                }
                Toggle("알림을 끄는 시간대", isOn: $monitor.prefs.quiet.enabled)
                if monitor.prefs.quiet.enabled {
                    DatePicker("시작", selection: minutes(\.start), displayedComponents: .hourAndMinute)
                    DatePicker("끝", selection: minutes(\.end), displayedComponents: .hourAndMinute)
                    note("이 시간대의 알림은 나중에 다시 보내지 않습니다. 목록에는 그대로 보입니다.")
                }
            }
        }
    }

    private func minutes(_ path: WritableKeyPath<QuietHours, Int>) -> Binding<Date> {
        let midnight = Calendar.current.startOfDay(for: Date())
        return Binding(
            get: { Calendar.current.date(byAdding: .minute, value: monitor.prefs.quiet[keyPath: path], to: midnight) ?? midnight },
            set: {
                let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
                monitor.prefs.quiet[keyPath: path] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            })
    }

    private func checkNotifications() async {
        guard !isDemo, monitor.prefs.notify else { return }
        let center = UNUserNotificationCenter.current()
        // 연결하기 전에는 묻지 않는다. 첫 연결 때 AppDelegate가 묻는다.
        if monitor.lastContact != nil { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }
        notificationsBlocked = await center.notificationSettings().authorizationStatus == .denied
    }

    private var status: some View {
        Section("GitHub 호출") {
            LabeledContent("지난 1시간에 보낸 요청", value: "\(monitor.usage.sent)번")
            LabeledContent("그중 한도를 쓴 요청", value: "\(monitor.usage.counted)번")
            if let rate = monitor.usage.rate {
                VStack(alignment: .leading, spacing: Style.gap) {
                    LabeledContent("남은 한도", value: "\(rate.limit)번 중 \(rate.remaining)번")
                    ProgressView(value: Double(rate.remaining), total: Double(max(1, rate.limit)))
                        .accessibilityLabel("남은 호출 한도")
                    note("\(Format.time(rate.reset))에 한도가 풀립니다.")
                }
            }
            LabeledContent("앱 버전") {
                HStack {
                    Text(Bundle.main.object(forInfoDictionaryKey: "CIGlanceBuild") as? String ?? "?")
                    Button("업데이트 확인") { Task { await monitor.checkForUpdate(manual: !isDemo) } }
                        .disabled(isDemo || [.checking].contains(monitor.update) || { if case .installing = monitor.update { return true }; return false }())
                }
            }
            updateState
        }
    }

    @ViewBuilder private var updateState: some View {
        switch monitor.update {
        case .none: EmptyView()
        case .checking: note("새 판을 확인하는 중입니다.")
        case .upToDate: note("최신 판입니다. 하루에 한 번 새 판을 확인합니다.")
        case .available(let release):
            HStack {
                note("새 판 \(release.version)이 있습니다.")
                Spacer()
                Button("업데이트") { installUpdate() }
            }
        case .installing(let release): note("\(release.version)을 받아 검증하는 중입니다. 끝나면 앱을 다시 켭니다.")
        case .failed(let text, _): note(text)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Style.detail).foregroundColor(Style.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
