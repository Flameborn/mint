import AppKit

/// A view that can speak a message by handing VoiceOver focus to an element holding it
/// (`Announcement.postImmediately`). The terminal does this; other views get an announcement.
@MainActor
public protocol ImmediateSpeechHost: AnyObject {
    /// Returns false when the message could not be spoken this way.
    func speakImmediately(_ message: String) -> Bool
}

/// VoiceOver announcements, with what Basil found out about VoiceOver's queue (checked with
/// VoiceOver on 2026-11-29): high priority cuts off other announcements; medium and low only cut
/// off each other; none cuts off VoiceOver's own reading of a focused element. A focus change does,
/// so `postImmediately` speaks through one.
@MainActor
public enum Announcement {
    /// Posted on the key window when there is one: on the app object it is queued behind
    /// VoiceOver's current speech.
    public static func post(_ message: String, interrupting: Bool = true) {
        guard !message.isEmpty else { return }
        let element: Any = NSApp.keyWindow ?? NSApp as Any
        NSAccessibility.post(element: element, notification: .announcementRequested, userInfo: [
            .announcement: message,
            .priority: (interrupting ? NSAccessibilityPriorityLevel.high : .medium).rawValue,
        ])
    }

    /// Feedback that must cut off whatever VoiceOver is saying. With VoiceOver running and a host
    /// as the key window's first responder, the host speaks it through a focus change; otherwise
    /// it is a high-priority announcement.
    public static func postImmediately(_ message: String) {
        guard !message.isEmpty else { return }
        if NSWorkspace.shared.isVoiceOverEnabled,
           let host = NSApp.keyWindow?.firstResponder as? ImmediateSpeechHost,
           host.speakImmediately(message) {
            return
        }
        post(message)
    }
}

/// The element `ImmediateSpeechHost`s give focus to: it reads its message and nothing else
/// (no role description, no position).
public final class SpokenMessageElement: NSAccessibilityElement {
    public let message: String

    public init(_ message: String, parent: Any) {
        self.message = message
        super.init()
        setAccessibilityParent(parent)
    }

    public override func isAccessibilityElement() -> Bool { true }
    public override func accessibilityRole() -> NSAccessibility.Role? { .row }
    public override func accessibilityRoleDescription() -> String? { "" }
    public override func accessibilityLabel() -> String? { message }
}
