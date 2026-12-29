import UserNotifications

/// macOS 알림을 보내는 길.
enum Notifier {
    static var center: UNUserNotificationCenter { .current() }

    static func askPermission() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    static func post(_ banner: Banner) {
        let content = UNMutableNotificationContent()
        content.title = banner.title
        content.body = banner.body
        if banner.hasSound { content.sound = .default }
        if let url = banner.url { content.userInfo = ["url": url.absoluteString] }
        center.add(UNNotificationRequest(identifier: banner.id, content: content, trigger: nil))
    }

    /// 알림을 눌렀을 때 열 주소.
    static func url(_ response: UNNotificationResponse) -> URL? {
        (response.notification.request.content.userInfo["url"] as? String).flatMap(GitHubLink.url)
    }
}
