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

    var body: some View {
        Form {
            connection
            organization
            deploys
            alerts
            status
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 640)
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
        Section("연결") {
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
                TextField("gh 위치", text: $ghPathDraft, prompt: Text("자동으로 찾기"))
                    .onSubmit { monitor.prefs.ghPath = ghPathDraft.trimmingCharacters(in: .whitespaces) }
                note(accountNote ?? "토큰은 필요할 때 gh에서 읽어 메모리에만 둡니다. gh의 활성 계정은 바꾸지 않습니다.")
            case .pasted:
                SecureField("토큰", text: $tokenDraft, prompt: Text("github_pat_…"))
                HStack {
                    Button("키체인에 저장", action: saveToken).disabled(!GH.isToken(trimmedToken))
                    Button("저장한 토큰 지우기") {
                        Keychain.delete()
                        tokenNote = "토큰을 지웠습니다."
                        tokenVersion += 1
                        monitor.reconnect()
                    }
                }
                note(tokenNote ?? "필요한 권한은 Actions 읽기와 Metadata 읽기입니다. 토큰은 macOS 키체인에만 둡니다.")
            }
        }
    }

    private var organization: some View {
        Section("조직") {
            if !owners.isEmpty {
                Picker("조직", selection: Binding(get: { monitor.prefs.owner }, set: pickOwner)) {
                    Text("고르지 않음").tag("")
                    ForEach(ownerChoices, id: \.self) { Text($0 == owners.first ? "\($0) (내 계정)" : $0).tag($0) }
                }
            }
            TextField("직접 쓰기", text: $ownerDraft, prompt: Text("이름을 쓰고 Return"))
                .onSubmit { if Prefs.isOwner(ownerDraft) { pickOwner(ownerDraft) } else { ownerNote = "조직 이름에는 영문자, 숫자, 하이픈만 쓸 수 있습니다." } }
            if let ownerNote { note(ownerNote) }
        }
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
        guard name != monitor.prefs.owner else { return }
        var prefs = monitor.prefs
        prefs.owner = name
        // 다른 조직의 레포와 브랜치로 거르면 아무것도 보이지 않는다.
        prefs.repos = []
        prefs.branches = []
        monitor.prefs = prefs
        ownerDraft = name
    }

    private var trimmedToken: String { tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func saveToken() {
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
        guard !isDemo else { accounts = [Demo.login]; return }
        guard monitor.prefs.method == .gh else { return }
        do {
            accounts = try await GH.accounts(path: monitor.prefs.ghPath)
            accountNote = nil
        } catch {
            accounts = []
            accountNote = Monitor.Trouble.token(error as? TokenError ?? .ghMissing).notice.text
        }
    }

    private func loadOwners() async {
        guard !isDemo else { owners = [Demo.login, monitor.prefs.owner]; return }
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
        Section("실행 판정") {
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
                LabeledContent("남은 한도", value: "\(rate.limit)번 중 \(rate.remaining)번, \(Format.time(rate.reset))에 풀림")
            }
            LabeledContent("판", value: Bundle.main.object(forInfoDictionaryKey: "CIGlanceBuild") as? String ?? "?")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
