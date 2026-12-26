import AppKit
import MintCore
import MintSpeech
import MintUpdates

public enum UpdateChoice: Sendable { case install, skip, later }

/// Updates from GitHub releases (`AppUpdater.swift` in MintUpdates). What a check at launch or once a
/// day finds is said, and stands in the Mint menu; it opens no window, because a key that was typed
/// for the shell would answer it. Only Check for Updates (`app.checkForUpdates`) asks.
@MainActor
public final class UpdateCoordinator {
    private let settings: SettingsStore
    private let speaker: Speaker
    private let current: AppVersion?
    private var timer: Timer?
    private var lastCheck: Date?
    private var isBusy = false
    /// What an automatic check found; the menu offers it.
    private(set) var found: AppVersion?
    /// Installed, but Mint was not quit.
    private var installed: AppVersion?
    /// The new app, to be opened once Mint has quit (AppDelegate.applicationWillTerminate).
    public private(set) var relaunchApp: URL?

    // What tests replace.
    var source: @Sendable () async throws -> AvailableUpdate?
    var offer: (AvailableUpdate, AppVersion) async -> UpdateChoice = UpdateCoordinator.ask
    var tell: (_ title: String, _ text: String, _ page: URL?) async -> Void = UpdateCoordinator.show
    lazy var install: (AvailableUpdate) async -> Void = { [weak self] in await self?.downloadAndInstall($0) }

    public init(settings: SettingsStore, speaker: Speaker, current: String, feed: UpdateFeed = .mint) {
        self.settings = settings
        self.speaker = speaker
        self.current = AppVersion(current)
        source = { try await feed.latest() }
    }

    /// The title of the menu item.
    public var menuTitle: String { found.map { "Update to Mint \($0)..." } ?? "Check for Updates..." }

    /// A few seconds after launch, then whenever a day has passed.
    public func startAutomaticChecks() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            await self?.checkAutomatically()
        }
        timer = .scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.lastCheck.map({ Date().timeIntervalSince($0) >= 24 * 3600 }) ?? true else { return }
                Task { await self.checkAutomatically() }
            }
        }
    }

    /// Says a new version once while Mint runs; says nothing of errors and of versions that were skipped.
    func checkAutomatically() async {
        guard settings.value.checksForUpdates, !isBusy, let current else { return }
        isBusy = true
        defer { isBusy = false }
        lastCheck = Date()
        guard let update = try? await source(), update.version > current, update.version != installed, update.version != found,
              settings.value.skippedUpdate.flatMap(AppVersion.init) != update.version else { return }
        found = update.version
        speaker.say("Mint \(update.version) is available. It can be installed from the Mint menu", interrupting: false)
    }

    public func checkNow() { Task { await check() } }

    /// Also offers a version that was skipped.
    func check() async {
        guard !isBusy, let current else { return speaker.say("Already checking for updates") }
        isBusy = true
        defer { isBusy = false }
        lastCheck = Date()
        speaker.say("Checking for updates")
        let update: AvailableUpdate?
        do { update = try await source() } catch {
            return await tell("Mint could not check for updates", error.localizedDescription, nil)
        }
        guard let update, update.version > current else {
            found = nil
            return await tell("Mint is up to date", "You have Mint \(current).", nil)
        }
        if update.version == installed {
            return await tell("Mint \(update.version) is installed", "It starts the next time Mint opens.", nil)
        }
        switch await offer(update, current) {
        case .install: await install(update)
        case .skip:
            settings.value.skippedUpdate = update.version.description
            found = nil
        case .later: found = update.version
        }
    }

    private func downloadAndInstall(_ update: AvailableUpdate) async {
        let installer = UpdateInstaller(), panel = UpdateProgressWindow(version: update.version)
        let task = Task.detached { () -> URL in
            let image = try await installer.download(update) { fraction in Task { @MainActor in panel.show(fraction) } }
            try Task.checkCancellation()
            await MainActor.run { panel.showInstalling() }
            try installer.install(try installer.stage(image, version: update.version))
            return installer.installedApp
        }
        panel.onCancel = { task.cancel() }
        panel.showWindow(nil)
        speaker.say("Downloading Mint \(update.version)")
        let result = await task.result
        panel.close()
        switch result {
        case .success(let app):
            installed = update.version
            found = nil
            relaunchApp = app
            speaker.say("Mint \(update.version) is installed")
            await Self.outsideTheQueue { NSApp.terminate(nil) }
            // Still here: quitting was cancelled.
            relaunchApp = nil
            speaker.say("Mint \(update.version) starts the next time Mint opens")
        case .failure(let error):
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return speaker.say("Update cancelled") }
            await tell("The update could not be installed", error.localizedDescription, update.page)
        }
    }

    // MARK: Windows

    /// A modal window that opens from a task would hold up the main queue, and all terminals with it.
    private static func outsideTheQueue<T: Sendable>(_ work: @escaping @MainActor () -> T) async -> T {
        await withCheckedContinuation { continuation in
            RunLoop.main.perform { MainActor.assumeIsolated { continuation.resume(returning: work()) } }
        }
    }

    static func ask(_ update: AvailableUpdate, current: AppVersion) async -> UpdateChoice {
        await outsideTheQueue {
            let alert = NSAlert()
            alert.messageText = "Mint \(update.version) is available"
            alert.informativeText = "You have Mint \(current). Mint downloads the new version from GitHub, checks it and starts again. Your shells end; if programs are running, Mint asks first."
            if !update.plainNotes.isEmpty { alert.accessoryView = notesView(update.plainNotes) }
            alert.addButton(withTitle: "Install and Relaunch")
            alert.addButton(withTitle: "Skip This Version")
            alert.addButton(withTitle: "Later").keyEquivalent = "\u{1b}"
            return switch alert.runModal() {
            case .alertFirstButtonReturn: .install
            case .alertSecondButtonReturn: .skip
            default: .later
            }
        }
    }

    static func show(_ title: String, _ text: String, _ page: URL?) async {
        await outsideTheQueue {
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = text
            alert.addButton(withTitle: "OK")
            if page != nil { alert.addButton(withTitle: "Open Release Page") }
            if alert.runModal() == .alertSecondButtonReturn, let page { NSWorkspace.shared.open(page) }
        }
    }

    private static func notesView(_ notes: String) -> NSView {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 440, height: 200))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let text = NSTextView(frame: scroll.bounds)
        text.isEditable = false
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 6, height: 6)
        text.autoresizingMask = [.width]
        text.font = .systemFont(ofSize: NSFont.systemFontSize)
        text.textColor = .labelColor
        text.string = notes
        text.setAccessibilityLabel("What's new")
        scroll.documentView = text
        return scroll
    }
}

/// The download: a bar and Cancel (Escape). The terminals stay usable.
@MainActor
final class UpdateProgressWindow: NSWindowController {
    private let label = NSTextField(labelWithString: "Downloading")
    private let bar = NSProgressIndicator()
    private let cancel = NSButton(title: "Cancel", target: nil, action: nil)
    var onCancel: (() -> Void)?

    init(version: AppVersion) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "Updating to Mint \(version)"
        window.isReleasedWhenClosed = false
        bar.isIndeterminate = false
        bar.maxValue = 1
        bar.setAccessibilityLabel("Download")
        cancel.keyEquivalent = "\u{1b}"
        cancel.target = self
        cancel.action = #selector(cancelPressed)
        let stack = NSStackView(views: [label, bar, cancel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        bar.widthAnchor.constraint(equalToConstant: 380).isActive = true
        window.contentView = stack
        window.initialFirstResponder = cancel
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ fraction: Double) {
        guard cancel.isEnabled else { return }
        bar.doubleValue = fraction
        label.stringValue = "Downloading, \(Int(fraction * 100)) percent"
        bar.setAccessibilityValue("\(Int(fraction * 100)) percent")
    }

    func showInstalling() {
        cancel.isEnabled = false
        bar.isIndeterminate = true
        bar.startAnimation(nil)
        bar.setAccessibilityLabel("Installation")
        label.stringValue = "Checking and installing"
    }

    @objc private func cancelPressed() {
        cancel.isEnabled = false
        label.stringValue = "Cancelling"
        onCancel?()
    }
}
