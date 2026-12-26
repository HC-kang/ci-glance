import AppKit
import Combine
import Network
import SwiftUI
import UserNotifications

@main
@MainActor
enum CIGlanceApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    private let demo = ProcessInfo.processInfo.environment["CIGLANCE_DEMO"]
    private lazy var monitor = Monitor(demo: demo != nil)
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var settings: NSWindow?
    private var previews: [NSWindow] = []
    private var hasListPreview = false
    private var shown: Glance?
    private var shownTip = ""
    private var subscriptions: Set<AnyCancellable> = []
    private let network = NWPathMonitor()
    private var activity: NSObjectProtocol?
    private var updateChecks: Task<Void, Never>?
    private var relaunching = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installCommands()
        if let demo { monitor.show(Demo(demo)) }

        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        popover.behavior = .transient
        popover.delegate = self

        // 실행을 읽고 배포 잡을 읽는 사이에 그림이 깜박이지 않게 잠깐 모은다.
        monitor.objectWillChange.debounce(for: .milliseconds(500), scheduler: RunLoop.main).sink { [weak self] in self?.drawIcon() }.store(in: &subscriptions)
        // 시간이 지나 정보가 낡는 것은 값이 바뀌지 않아도 일어난다.
        Timer.publish(every: 15, tolerance: 5, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.drawIcon() }.store(in: &subscriptions)
        drawIcon()

        if demo == nil {
            monitor.onAlert = { [weak self] in self?.send($0) }
            monitor.onOverdue = { [weak self] in self?.send($0) }
            UNUserNotificationCenter.current().delegate = self
            monitor.$lastContact.compactMap { $0 }.first().sink { [weak self] _ in self?.askForNotifications() }.store(in: &subscriptions)
            watchSystem()
            monitor.start()
            updateChecks = Task { [monitor] in
                try? await Task.sleep(for: .seconds(60))
                while !Task.isCancelled {
                    await monitor.checkForUpdate()
                    try? await Task.sleep(for: .seconds(24 * 3600))
                }
            }
        }
        openPreviewIfAsked()
    }

    // 목록이나 설정을 열기 전에는 SwiftUI 장면을 만들지 않는다.
    private func installCommands() {
        let menu = NSMenu()
        let app = NSMenu()
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = app
        app.addItem(withTitle: L("설정…", "Settings…"), action: #selector(openSettings), keyEquivalent: ",").target = self
        app.addItem(withTitle: L("CI Glance 종료", "Quit CI Glance"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = NSMenu(title: L("파일", "File"))
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = file
        file.addItem(withTitle: L("창 닫기", "Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = NSMenu(title: L("편집", "Edit"))
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = edit
        for (name, action, key) in [(L("실행 취소", "Undo"), "undo:", "z"), (L("다시 실행", "Redo"), "redo:", "Z"),
                                    (L("오려두기", "Cut"), "cut:", "x"), (L("복사", "Copy"), "copy:", "c"),
                                    (L("붙여넣기", "Paste"), "paste:", "v"), (L("모두 선택", "Select All"), "selectAll:", "a")] {
            edit.addItem(withTitle: name, action: Selector(action), keyEquivalent: key)
        }
        NSApp.mainMenu = menu
    }

    private var list: ListView {
        ListView(monitor: monitor, openSettings: { [weak self] in self?.openSettings() }, openLink: { [weak self] url in
            if self?.demo != nil {
                NSLog("데모에서 실행 열기: %@", url.lastPathComponent)
                return
            }
            self?.popover.performClose(nil)
            NSWorkspace.shared.open(url)
        }, installUpdate: { [weak self] in self?.installUpdate() })
    }

    private var settingsView: SettingsView {
        SettingsView(monitor: monitor, isDemo: demo != nil, installUpdate: { [weak self] in self?.installUpdate() })
    }

    // MARK: - 업데이트

    private func installUpdate() {
        if demo != nil { return NSLog("데모에서 업데이트") }
        Task { if await monitor.installUpdate() { relaunch() } }
    }

    /// 바뀐 앱을 새로 켜고 이 앱은 끝낸다. 새 앱을 켜지 못하면 이 앱을 그대로 둔다.
    private func relaunch() {
        guard !relaunching else { return }
        relaunching = true
        // 새 앱은 이 앱의 환경 변수를 물려받는다. 검사용 변수가 넘어가면 새 앱이 검사를 다시 하고 끝난다.
        for name in ["CIGLANCE_WINDOW", "CIGLANCE_DEMO"] { unsetenv(name) }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, error in
            DispatchQueue.main.async {
                if let error {
                    NSLog("새 판을 켜지 못했습니다: %@", "\(error)")
                    self.relaunching = false
                    self.monitor.update = .failed(L("새 판을 설치했지만 다시 켜지 못했습니다. 앱을 끝내고 다시 열어 주세요.", "The new version is installed but did not start. Quit the app and open it again."), nil)
                    return
                }
                NSApp.terminate(nil)
            }
        }
    }

    /// 검사용. 새 판이 있으면 받아 검증하고 이 앱 자리에 바꿔 넣은 뒤 다시 켠다. 바꾸지 못하면 1로 끝난다.
    private func checkUpdateInstall() {
        Task { [self] in
            await monitor.checkForUpdate(manual: true)
            print("현재 \(Monitor.currentVersion), 새 판 \(monitor.update.release?.tag ?? "없음")")
            guard await monitor.installUpdate() else {
                print("바꾸지 않았다: \(monitor.update)")
                exit(1)
            }
            print("바꿨다. 다시 켠다: \(Bundle.main.bundleURL.path)")
            relaunch()
        }
    }

    private func drawIcon() {
        let glance = monitor.glance
        // 새 병합은 그림을 바꾸지 않고 툴팁에만 쓴다.
        let fresh = monitor.mergedCount
        let tip = glance.text + (fresh > 0 ? ", " + L("운영에 안 나간 새 병합 \(fresh)", "New merges not in production \(fresh)") : "")
        guard glance != shown || tip != shownTip, let button = item.button else { return }
        if glance != shown { button.image = GlanceImage.draw(glance) }
        shown = glance
        shownTip = tip
        button.toolTip = "CI Glance: \(tip)"
        button.setAccessibilityLabel("CI Glance, \(tip)")
    }

    // MARK: - 창

    @objc private func togglePopover() {
        guard let button = item.button else { return }
        if popover.isShown { return popover.performClose(nil) }
        monitor.isListVisible = true
        let host = NSHostingController(rootView: AnyView(list))
        popover.contentViewController = host
        // 크기를 모른 채 띄우면 자리를 잡은 뒤에 위로 커져서 머리가 화면 밖으로 나간다.
        popover.contentSize = host.view.fittingSize
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        guard !popover.isShown else { return }
        // 닫힌 화면이 다음 확인 때마다 목록을 다시 그리지 않게 한다.
        clearContent(popover.contentViewController)
        popover.contentViewController = nil
        monitor.historyLimit = RunList.historyLimit
        monitor.isListVisible = hasListPreview
    }

    // AppKit이 창을 보관해도 닫은 목록의 관찰자와 행은 남기지 않는다.
    private func clearContent(_ controller: NSViewController?) {
        guard let host = controller as? NSHostingController<AnyView> else { return }
        host.rootView = AnyView(EmptyView())
        host.view.layoutSubtreeIfNeeded()
        // 창과 뷰를 놓은 다음에만 사용하지 않는 할당 페이지를 반환한다.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, !self.monitor.isListVisible, self.settings == nil else { return }
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        clearContent(window.contentViewController)
        window.contentViewController = nil
        if window === settings { settings = nil }
        if hasListPreview && window === previews.first {
            hasListPreview = false
            monitor.isListVisible = popover.isShown
        }
        previews.removeAll { $0 === window }
    }

    @objc func openSettings() {
        popover.performClose(nil)
        let window = settings ?? makeWindow(L("CI Glance 설정", "CI Glance Settings"), settingsView)
        settings = window
        window.center()
        if demo != nil && hasListPreview {
            window.orderBack(nil)
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow(_ title: String, _ view: some View) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: AnyView(view)))
        window.delegate = self
        window.title = title
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        return window
    }

    /// 개발용. `CIGLANCE_WINDOW=list,settings`처럼 켜면 같은 화면을 다른 창들 뒤에 연다.
    /// 쓰던 화면을 가리지 않고 확인하고 그림을 찍을 수 있다.
    private func openPreviewIfAsked() {
        let names = ProcessInfo.processInfo.environment["CIGLANCE_WINDOW"]?.split(separator: ",") ?? []
        hasListPreview = names.contains("list")
        if names.contains("popover-check") { checkPopoverPosition() }
        if names.contains("update-check") { checkUpdateInstall() }
        if names.contains("notify-check") { checkNotification() }
        if hasListPreview { previews.append(makeWindow(L("CI Glance 목록", "CI Glance List"), list)) }
        if names.contains("settings") {
            previews.append(makeWindow(L("CI Glance 설정", "CI Glance Settings"), settingsView))
        }
        monitor.isListVisible = hasListPreview
        previews.forEach { $0.orderBack(nil) }
    }

    /// 검사용. 실제 실패와 같은 길로 지어낸 알림 하나를 보내고 끝난다. 누르면 켜져 있는 CI Glance가 이 레포의 Actions 페이지를 열어야 한다.
    /// `CIGLANCE_DEMO=busy`와 함께 쓴다.
    private func checkNotification() {
        guard var run = monitor.items.first(where: { $0.state == .failed })?.run,
              case let .loaded(jobs) = monitor.details[Monitor.RunKey(run)] else { exit(1) }
        run.title = L("시험 알림입니다. 누르면 GitHub이 열립니다", "Test notification. Click it to open GitHub")
        run.url = GitHubLink.url("https://github.com/\(ReleaseFeed.repo)/actions")
        send([.failed(run, jobs: jobs.filter { !$0.failedSteps.isEmpty })])
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            UNUserNotificationCenter.current().getDeliveredNotifications { list in
                let found = list.contains { $0.request.identifier == "\(run.id)-\(run.attempt)" }
                print(found ? "알림이 도착했다" : "알림이 도착하지 않았다")
                exit(found ? 0 : 1)
            }
        }
    }

    /// PR 검사용. 메뉴 막대에서 펼친 목록이 화면 안에 다 들어오면 0으로, 아니면 1로 끝난다.
    private func checkPopoverPosition() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
            togglePopover()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in
                let frame = popover.contentViewController?.view.window?.frame ?? .zero
                let screen = item.button?.window?.screen?.frame ?? .zero
                print("목록 \(frame), 화면 \(screen)")
                exit(frame.height > 400 && frame.maxY <= screen.maxY ? 0 : 1)
            }
        }
    }

    // MARK: - 잠자기와 네트워크

    private func watchSystem() {
        // App Nap이 확인 간격을 늘리지 않게 한다. 맥이 잠드는 것은 막지 않는다.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "CI 상태 확인")
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in self?.drawIcon(); self?.monitor.refreshNow() }.store(in: &subscriptions)
        var wasConnected = true
        network.pathUpdateHandler = { [weak self] path in
            MainActor.assumeIsolated {
                let connected = path.status == .satisfied
                if connected, !wasConnected { self?.monitor.refreshNow() }
                wasConnected = connected
            }
        }
        network.start(queue: .main)
    }

    // MARK: - 알림

    private func askForNotifications() {
        guard monitor.prefs.notify else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func send(_ alerts: [RunAlert]) {
        for alert in alerts {
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.body = alert.body(rule: monitor.prefs.deployRule)
            if case .failed = alert { content.sound = .default }
            if let url = alert.run.url { content.userInfo = ["url": url.absoluteString] }
            let id = "\(alert.run.id)-\(alert.run.attempt)"
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }

    private func send(_ gaps: [Gap]) {
        for gap in gaps {
            let content = UNMutableNotificationContent()
            content.title = L("운영에 안 나간 변경: \(gap.repo)", "Not in production: \(gap.repo)")
            content.body = [gap.partial == nil ? gap.landings.last.map { "\($0.label) \($0.title)" } : gap.brief,
                            gap.partial == nil
                                ? L("병합한 지 \(monitor.prefs.releaseDays)일이 지났지만 \(gap.environment)에 배포되지 않았습니다.",
                                    "Merged " + plural(monitor.prefs.releaseDays, "day") + " ago but not deployed to \(gap.environment).")
                                : L("일부만 배포한 지 \(monitor.prefs.releaseDays)일이 지났습니다.",
                                    "Only partly deployed for " + plural(monitor.prefs.releaseDays, "day") + ".")]
                .compactMap { $0 }.joined(separator: "\n")
            if let url = gap.url { content.userInfo = ["url": url.absoluteString] }
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: gap.reviewKey, content: content, trigger: nil))
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let text = response.notification.request.content.userInfo["url"] as? String, let url = GitHubLink.url(text) else { return }
        await openAfterActivation(url)
    }

    /// 알림을 누르면 macOS가 이 앱을 앞으로 가져온다. 그와 동시에 브라우저를 열면 창이 없는 이 앱이 다시 앞자리를 가져가,
    /// 링크가 열렸는데도 아무 일도 없는 것처럼 보인다. 그래서 잠깐 기다렸다가 열고, 그래도 이 앱이 앞에 있으면 브라우저를 다시 부른다.
    private func openAfterActivation(_ url: URL) async {
        try? await Task.sleep(for: .milliseconds(300))
        let browser = try? await NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration())
        try? await Task.sleep(for: .milliseconds(500))
        if NSApp.isActive { browser?.activate() }
    }
}
