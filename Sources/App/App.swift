import AppKit
import Combine
import Network
import SwiftUI
import UserNotifications

@main
struct CIGlanceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // 창은 AppDelegate가 연다. 이 장면은 붙여 넣기 같은 편집 단축키가 든 기본 메뉴를 위해 둔다.
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("설정") { delegate.openSettings() }.keyboardShortcut(",")
                }
            }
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
    private var subscriptions: Set<AnyCancellable> = []
    private let network = NWPathMonitor()
    private var activity: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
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
            UNUserNotificationCenter.current().delegate = self
            monitor.$lastContact.compactMap { $0 }.first().sink { [weak self] _ in self?.askForNotifications() }.store(in: &subscriptions)
            watchSystem()
            monitor.start()
        }
        openPreviewIfAsked()
    }

    private var list: ListView {
        ListView(monitor: monitor, openSettings: { [weak self] in self?.openSettings() }, openLink: { [weak self] url in
            if self?.demo != nil {
                NSLog("데모에서 실행 열기: %@", url.lastPathComponent)
                return
            }
            self?.popover.performClose(nil)
            NSWorkspace.shared.open(url)
        })
    }

    private func drawIcon() {
        let glance = monitor.glance
        guard glance != shown, let button = item.button else { return }
        shown = glance
        button.image = GlanceImage.draw(glance)
        button.toolTip = "CI Glance: \(glance.text)"
        button.setAccessibilityLabel("CI Glance, \(glance.text)")
    }

    // MARK: - 창

    @objc private func togglePopover() {
        guard let button = item.button else { return }
        if popover.isShown { return popover.performClose(nil) }
        monitor.isListVisible = true
        popover.contentViewController = NSHostingController(rootView: AnyView(list))
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        guard !popover.isShown else { return }
        // 닫힌 화면이 다음 확인 때마다 목록을 다시 그리지 않게 한다.
        clearContent(popover.contentViewController)
        popover.contentViewController = nil
        monitor.isListVisible = hasListPreview
    }

    // AppKit이 창을 보관해도 닫은 목록의 관찰자와 행은 남기지 않는다.
    private func clearContent(_ controller: NSViewController?) {
        guard let host = controller as? NSHostingController<AnyView> else { return }
        host.rootView = AnyView(EmptyView())
        host.view.layoutSubtreeIfNeeded()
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

    func openSettings() {
        popover.performClose(nil)
        let window = settings ?? makeWindow("CI Glance 설정", SettingsView(monitor: monitor, isDemo: demo != nil))
        settings = window
        window.center()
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
        if hasListPreview { previews.append(makeWindow("CI Glance 목록", list)) }
        if names.contains("settings") {
            previews.append(makeWindow("CI Glance 설정", SettingsView(monitor: monitor, isDemo: demo != nil)))
        }
        monitor.isListVisible = hasListPreview
        previews.forEach { $0.orderBack(nil) }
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
            content.body = alert.body
            if case .failed = alert { content.sound = .default }
            if let url = alert.run.url { content.userInfo = ["url": url.absoluteString] }
            let id = "\(alert.run.id)-\(alert.run.attempt)"
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let text = response.notification.request.content.userInfo["url"] as? String, let url = GitHubLink.url(text) else { return }
        await MainActor.run { _ = NSWorkspace.shared.open(url) }
    }
}
