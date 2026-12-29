import SwiftUI

/// 어느 계정으로 어느 조직을 볼지 정한다.
struct AccountSettings: View {
    @ObservedObject var monitor: Monitor
    let isDemo: Bool

    @State private var accounts: [String] = []
    @State private var accountNote: String?
    @State private var owners: [String] = []
    @State private var ownerNote: String?
    @State private var ownerDraft = ""
    @State private var ghPathDraft = ""
    @State private var tokenDraft = ""
    @State private var tokenNote: String?
    @State private var tokenVersion = 0

    /// 처음 연결할 때만 순서를 번호로 알린다.
    private var isNew: Bool { !monitor.prefs.isConfigured }

    var body: some View {
        Group {
            connection
            organization
            if !isNew { usage }
            advancedFields
        }
        .onAppear {
            ghPathDraft = monitor.prefs.ghPath
            ownerDraft = monitor.prefs.owner
        }
        .onChange(of: monitor.prefs.method) { _ in
            draftAccount = nil
            ownerDraft = monitor.prefs.owner
        }
        .background { loader }
    }

    /// Group에 붙인 task는 구역마다 하나씩 돈다. 보이지 않는 뷰 하나에 붙여 한 번만 읽는다.
    private var loader: some View {
        Color.clear
            .task(id: "\(monitor.prefs.method) \(monitor.prefs.ghPath) \(reload)") { await loadAccounts() }
            .task(id: "\(monitor.prefs.method) \(selectedAccount) \(monitor.prefs.ghPath) \(tokenVersion) \(reload)") { await loadOwners() }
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
                if let accountNote { Note(accountNote) }
                else if accounts.isEmpty { ProgressView().controlSize(.small).accessibilityLabel(L("계정 불러오는 중", "Loading accounts")) }
                else if !selectedAccount.isEmpty && !accounts.contains(selectedAccount) {
                    Note(L("저장한 계정이 gh 목록에 없습니다. 다른 계정을 선택하세요.", "The saved account is no longer in gh. Choose another one."))
                }
            } else {
                Note(L("키체인에 저장한 토큰을 사용합니다.", "Using the token saved in the keychain."))
            }
        } header: {
            HStack {
                Text(isNew ? L("1. GitHub 계정", "1. GitHub account") : L("GitHub 계정", "GitHub account"))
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
                    Note(L("gh의 활성 계정은 바꾸지 않습니다. 토큰은 메모리에만 둡니다.", "The active gh account is not changed. The token is kept in memory only."))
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
                    Note(tokenNote ?? L("필요한 권한은 Actions 읽기와 Metadata 읽기입니다.", "Required permissions: read access to Actions and Metadata."))
                }
            }
        }
    }

    private var organization: some View {
        Section(isNew ? L("2. 지켜볼 조직", "2. Organization to watch") : L("지켜볼 조직", "Organization to watch")) {
            if monitor.prefs.method == .gh && selectedAccount.isEmpty {
                Note(L("먼저 위에서 계정을 고르세요.", "Choose an account above first."))
            } else {
                organizationFields
            }
        }
    }

    @ViewBuilder private var organizationFields: some View {
        if draftAccount != nil { Note(L("조직을 고르면 계정과 조직이 함께 바뀝니다.", "The account changes when you choose an organization.")) }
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
            Note(L("영문자, 숫자, 하이픈, 밑줄만 쓸 수 있습니다. 하이픈으로 시작할 수 없습니다.", "Use only letters, digits, hyphens and underscores. It can't start with a hyphen."))
        }
        if let ownerNote { Note(ownerNote) }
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

    // MARK: - 호출 한도

    private var usage: some View {
        Section(L("GitHub 호출 한도", "GitHub request limit")) {
            if let rate = monitor.usage.rate {
                VStack(alignment: .leading, spacing: Style.gap) {
                    HStack(alignment: .firstTextBaseline, spacing: Style.tight) {
                        Text("\(rate.remaining)").font(.title2.weight(.semibold)).monospacedDigit()
                        Text(L("번 남음", "left")).foregroundColor(Style.secondary)
                        Spacer()
                        Text(L("\(Format.time(rate.reset))에 \(rate.limit)번으로 돌아옵니다", "Back to \(rate.limit) at \(Format.time(rate.reset))"))
                            .font(Style.detail).foregroundColor(Style.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    ProgressView(value: Double(rate.remaining), total: Double(max(1, rate.limit)))
                        .accessibilityLabel(L("남은 호출 한도", "Remaining requests"))
                }
            }
            LabeledContent(L("지난 1시간에 보낸 요청", "Requests in the last hour"), value: L("\(monitor.usage.sent)번", "\(monitor.usage.sent)"))
            LabeledContent(L("그중 한도를 쓴 요청", "Counted against the limit"), value: L("\(monitor.usage.counted)번", "\(monitor.usage.counted)"))
        }
    }
}
