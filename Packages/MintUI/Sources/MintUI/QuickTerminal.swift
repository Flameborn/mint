import AppKit
import MintSpeech

/// One terminal that a key brings to the front from any app, and sends away again with what runs in
/// it. The app that was in front before then gets the keys back.
@MainActor
public final class QuickTerminal {
    private let speaker: Speaker
    private let open: () -> TerminalWindowController?
    public private(set) var controller: TerminalWindowController?
    private var previousApp: NSRunningApplication?
    private weak var previousWindow: NSWindow?

    /// `open` makes the window, with a new shell.
    public init(speaker: Speaker, open: @escaping () -> TerminalWindowController?) {
        self.speaker = speaker
        self.open = open
    }

    public func toggle() {
        if let window = controller?.window, NSApp.isActive, NSApp.keyWindow === window || window.attachedSheet.map({ $0 === NSApp.keyWindow }) == true {
            window.orderOut(nil)
            goBack()
        } else {
            show()
        }
    }

    private func show() {
        let front = NSWorkspace.shared.frontmostApplication, isOther = front?.processIdentifier != ProcessInfo.processInfo.processIdentifier
        previousApp = isOther ? front : nil
        previousWindow = isOther ? nil : NSApp.keyWindow
        guard let controller = controller ?? open(), let window = controller.window else { return }
        self.controller = controller
        NSApp.activate()
        controller.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        // VoiceOver reads the window's title.
        if !NSWorkspace.shared.isVoiceOverEnabled || speaker.recorder != nil { speaker.say("Quick terminal", .keys) }
        Task {
            // macOS may refuse an app that asks for the front by itself, but not one that is opened.
            try? await Task.sleep(for: .milliseconds(300))
            guard !NSApp.isActive, window.isVisible else { return }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            _ = try? await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
        }
    }

    /// Its shell ended or its window was closed. The next time gets a new one.
    public func closed() {
        guard let window = controller?.window else { return }
        let hadKeys = NSApp.isActive && window.isVisible && (NSApp.keyWindow == nil || NSApp.keyWindow === window)
        controller = nil
        if hadKeys { goBack() }
    }

    /// Before Mint quits: nothing is to come to the front then.
    public func forget() { controller = nil }

    private func goBack() {
        if let previousApp, !previousApp.isTerminated {
            NSApp.yieldActivation(to: previousApp)
            previousApp.activate(from: .current)
        } else {
            previousWindow?.makeKeyAndOrderFront(nil)
        }
        previousApp = nil
        previousWindow = nil
    }
}
