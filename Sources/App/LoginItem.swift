import ServiceManagement
import SwiftUI

struct LoginItem: View {
    let isDemo: Bool
    @State private var status: SMAppService.Status = .notRegistered
    @State private var failed = false
    @State private var changing = false

    var body: some View {
        Section(L("시작", "Startup")) {
            Toggle(L("로그인할 때 CI Glance 열기", "Open CI Glance at login"), isOn: Binding(
                get: { status == .enabled || status == .requiresApproval },
                set: change))
                .disabled(isDemo || changing)
            if status == .requiresApproval {
                Button(L("시스템 설정에서 로그인 항목 승인하기", "Approve in System Settings")) { SMAppService.openSystemSettingsLoginItems() }
            }
            // 한 번도 등록하지 않은 앱의 상태도 notFound다. 그래서 바꾸려다 실패했을 때만 알린다.
            if failed {
                Text(L("로그인 항목을 바꾸지 못했습니다. 앱 위치와 시스템 설정의 로그인 항목을 확인해 주세요.", "Can't change the login item. Check where the app is installed and Login Items in System Settings."))
                    .font(Style.detail)
            }
        }
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func refresh() {
        if !isDemo { status = SMAppService.mainApp.status }
    }

    private func change(_ enabled: Bool) {
        guard !isDemo, !changing else { return }
        changing = true
        Task { @MainActor in
            do {
                if enabled { try SMAppService.mainApp.register() }
                else { try await SMAppService.mainApp.unregister() }
                failed = false
            } catch { failed = true }
            refresh()
            changing = false
        }
    }
}
