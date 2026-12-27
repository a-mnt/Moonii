import AppKit
import UserNotifications

/// Notifications de fin de travail, quand Moonii n'est pas au premier plan.
@MainActor
enum Alerts {
    /// Demandée au premier travail lancé, pas à l'ouverture de l'app.
    static func prepare() { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { @Sendable _, _ in } }

    static func finished(_ title: String, _ text: String) {
        guard !NSApplication.shared.isActive else { return }
        NSApplication.shared.requestUserAttention(.informationalRequest)
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = text
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) { @Sendable _ in }
    }
}
