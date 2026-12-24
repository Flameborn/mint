import AppKit
import UserNotifications

/// Tells the user something while another app is in front.
@MainActor
enum Notifier {
    static func post(_ title: String, _ text: String) {
        // Only an app bundle has notifications; package tests are none, and UI tests stay silent.
        guard Bundle.main.bundleURL.pathExtension == "app", !ProcessInfo.processInfo.arguments.contains("-MintUITest") else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = text
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        Task {
            // macOS asks the user the first time only.
            let center = UNUserNotificationCenter.current()
            if (try? await center.requestAuthorization(options: [.alert])) == true { try? await center.add(request) }
        }
    }
}
