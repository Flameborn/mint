import AppKit
import MintCore

/// Asks before Mint quits while commands run.
@MainActor
public enum QuitQuestion {
    public static func mayQuit(running: [String], settings: SettingsStore) -> Bool {
        guard settings.value.asksBeforeQuitting, !running.isEmpty else { return true }
        let alert = alert(running)
        let quits = alert.runModal() == .alertFirstButtonReturn
        if alert.suppressionButton?.state == .on { settings.value.asksBeforeQuitting = false }
        return quits
    }

    static func alert(_ running: [String]) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = running.count == 1 ? "Quit while \(running[0]) is running?" : "Quit while \(running.count) commands are running?"
        alert.informativeText = running.count == 1 ? "Quitting ends it." : "Quitting ends them: \(running.joined(separator: ", "))."
        alert.addButton(withTitle: "Quit")
        // macOS gives Escape only to a button called Cancel.
        alert.addButton(withTitle: "Don't Quit").keyEquivalent = "\u{1b}"
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Never ask again"
        return alert
    }
}
