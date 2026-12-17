import SwiftUI
import UserNotifications

struct SettingsView: View {
    @ObservedObject var monitor: Monitor
    var isDemo = false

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
                Image(nsImage: NSApp.applicationIconImage).resizable()
                    .frame(width: 48, height: 48).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("CI Glance").font(.system(size: 19, weight: .bold, design: .rounded))
                    Text(monitor.prefs.isConfigured ? monitor.glance.text : "계정을 확인하고 조직을 고르세요.")
                        .font(.callout).foregroundColor(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            Picker("설정 구역", selection: $page) {
                ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 20)
            Form {
                switch page {
                case .account:
                    connection
                    organization
                    LoginItem(isDemo: isDemo)
                case .rules:
                    deploys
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
        .task(id: "\(monitor.prefs.method) \(monitor.prefs.ghPath)") { await loadAccounts() }
        .task(id: "\(monitor.prefs.method) \(monitor.prefs.account) \(monitor.prefs.ghPath) \(tokenVersion)") { await loadOwners() }
        .task(id: monitor.prefs.notify) { await checkNotifications() }
    }

    // MARK: - 연결

    private var connection: some View {
        Section("1. GitHub 계정") {
            Picker("인증", selection: $monitor.prefs.method) {
                Text("gh CLI 로그인").tag(Prefs.Method.gh)
                Text("붙여 넣은 토큰").tag(Prefs.Method.pasted)
            }
            switch monitor.prefs.method {
            case .gh:
                Picker("계정", selection: Binding(get: { monitor.prefs.account }, set: pickAccount)) {
                    Text("고르지 않음").tag("")
                    ForEach(accountChoices, id: \.self) { Text($0).tag($0) }
                }
                HStack {
                    TextField("gh 위치", text: $ghPathDraft, prompt: Text("자동으로 찾기"))
                        .onSubmit(savePath)
                    Button("저장", action: savePath).disabled(ghPathDraft == monitor.prefs.ghPath)
                        .accessibilityLabel("gh 위치 저장")
                }
                note(accountNote ?? "gh의 활성 계정은 바꾸지 않습니다. 토큰은 메모리에만 둡니다.")
            case .pasted:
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
                }
                .disabled(isDemo)
                note(tokenNote ?? "필요한 권한은 Actions 읽기와 Metadata 읽기입니다. 토큰은 macOS 키체인에만 둡니다.")
            }
        }
    }

    private var organization: some View {
        Section("2. 지켜볼 조직") {
            if monitor.prefs.method == .gh && monitor.prefs.account.isEmpty {
                note("먼저 위에서 계정을 고르세요.")
            } else {
                organizationFields
            }
        }
    }

    @ViewBuilder private var organizationFields: some View {
        if !owners.isEmpty {
            Picker("조직", selection: Binding(get: { monitor.prefs.owner }, set: pickOwner)) {
                Text("고르지 않음").tag("")
                ForEach(ownerChoices, id: \.self) { Text($0 == owners.first ? "\($0) (내 계정)" : $0).tag($0) }
            }
        }
        HStack {
            TextField("직접 쓰기", text: $ownerDraft, prompt: Text("조직 이름"))
                .onSubmit(saveOwner)
            Button("저장", action: saveOwner)
                .disabled(!Prefs.isOwner(ownerDraft) || ownerDraft == monitor.prefs.owner)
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

    private var accountChoices: [String] { Set(accounts + [monitor.prefs.account]).filter { !$0.isEmpty }.sorted() }
    private var ownerChoices: [String] {
        owners.contains(monitor.prefs.owner) || monitor.prefs.owner.isEmpty ? owners : owners + [monitor.prefs.owner]
    }

    private func pickAccount(_ name: String) {
        var prefs = monitor.prefs
        prefs.account = name
        monitor.prefs = prefs
    }

    private func pickOwner(_ name: String) {
        ownerDraft = name
        guard name != monitor.prefs.owner else { return }
        var prefs = monitor.prefs
        prefs.owner = name
        // 다른 조직의 레포와 브랜치로 거르면 아무것도 보이지 않는다.
        prefs.repos = []
        prefs.branches = []
        monitor.prefs = prefs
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
            let found = isDemo ? [Demo.login] : try await GH.accounts(path: monitor.prefs.ghPath)
            guard !Task.isCancelled else { return }
            accounts = found
            if let account = monitor.prefs.suggestedAccount(found) { pickAccount(account) }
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
        guard !isDemo else { owners = [Demo.login, "demo-space"]; return }
        let prefs = monitor.prefs
        guard prefs.method == .pasted || !prefs.account.isEmpty else { owners = []; return }
        do {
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
            note("실행은 성공했는데 배포 잡을 모두 건너뛰었으면 「배포 안 됨」으로 보입니다. 손으로 배포하는 브랜치는 「배포 대기」로 보입니다. 여러 개는 쉼표로 나눕니다.")
        }
    }

    private var alerts: some View {
        Section("알림") {
            Toggle("실패했을 때와 다시 성공했을 때 알리기", isOn: $monitor.prefs.notify)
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
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent("남은 한도", value: "\(rate.limit)번 중 \(rate.remaining)번")
                    ProgressView(value: Double(rate.remaining), total: Double(max(1, rate.limit)))
                        .accessibilityLabel("남은 호출 한도")
                    note("\(Format.time(rate.reset))에 한도가 풀립니다.")
                }
            }
            LabeledContent("앱 버전", value: Bundle.main.object(forInfoDictionaryKey: "CIGlanceBuild") as? String ?? "?")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
