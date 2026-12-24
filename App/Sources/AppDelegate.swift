import AppKit
import MintCore
import MintSpeech
import MintTerminal
import MintUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings: SettingsStore
    private let commands = MintCommands()
    private let speaker: Speaker
    private let sounds = SoundPlayer()
    private let menu: MainMenu
    private var windows: [TerminalWindowController] = []
    private var settingsWindow: SettingsWindowController?
    private let fixture: UITestFixture?
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    override init() {
        fixture = UITestFixture.requested()
        settings = SettingsStore(defaults: fixture?.defaults ?? .standard)
        speaker = Speaker(settings: settings.value)
        BuiltinCommands.register(in: commands)
        commands.keyOverrides = settings.value.keyBindings
        menu = MainMenu(registry: commands)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        commands.onKeysChange = { [settings, commands] in settings.value.keyBindings = commands.keyOverrides }
        settings.onChange { [weak self] in self?.applySettings() }
        menu.showSettings = { [weak self] in self?.showSettings() }
        menu.newWindow = { [weak self] in self?.openWindow(folder: nil, asTabOf: nil) }
        NSApp.mainMenu = menu.build()
        if fixture != nil {
            var log: [String] = []
            sounds.recorder = { _ in }
            speaker.recorder = { [weak self] text, _ in
                log.append(text)
                for window in self?.windows ?? [] { window.showSpoken(log.joined(separator: "\n")) }
            }
        }
        isReady = true
        if foldersToOpen.isEmpty { foldersToOpen = [nil] }
        for folder in foldersToOpen { openWindow(folder: folder, asTabOf: nil) }
        NSApp.activate()
    }

    private var isReady = false
    private var foldersToOpen: [String?] = []

    /// Folders handed over by Basil's Open Terminal, the Finder or `open -a Mint`: a window in each.
    /// Of a file it is the folder it is in; nothing is ever run.
    func application(_ application: NSApplication, open urls: [URL]) {
        let folders = urls.filter(\.isFileURL).map { url in
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            return (isFolder ? url : url.deletingLastPathComponent()).path(percentEncoded: false)
        }
        if isReady { for folder in folders { openWindow(folder: folder, asTabOf: nil) } } else { foldersToOpen += folders }
    }

    private func applySettings() {
        speaker.apply(settings.value)
        for window in windows { window.applySettings() }
    }

    private func openWindow(folder: String?, asTabOf parent: NSWindow?) {
        let launch = fixture?.launch(folder: folder, version: version) ?? ShellLaunch(shell: settings.value.shell, folder: folder, version: version)
        do {
            let controller = try TerminalWindowController(settings: settings, commands: commands, speaker: speaker, sounds: sounds, launch: launch, version: version)
            controller.openWindow = { [weak self] in self?.openWindow(folder: $0, asTabOf: $1) }
            controller.onClose = { [weak self] closed in self?.windows.removeAll { $0 === closed } }
            windows.append(controller)
            if let parent, let window = controller.window { parent.addTabbedWindow(window, ordered: .above) }
            controller.showWindow(nil)
        } catch {
            let alert = NSAlert()
            alert.messageText = "The shell could not be started"
            alert.informativeText = "\(launch.executable): \(error.localizedDescription) Check the shell in Settings, Terminal."
            alert.runModal()
        }
    }

    private func showSettings() {
        let controller = settingsWindow ?? SettingsWindowController(settings: settings, commands: commands)
        settingsWindow = controller
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { openWindow(folder: nil, asTabOf: nil) }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let running = windows.compactMap(\.runningProgram)
        guard !running.isEmpty, fixture == nil else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = running.count == 1 ? "Quit while \(running[0]) is running?" : "Quit while \(running.count) programs are running?"
        alert.informativeText = "Quitting ends \(running.count == 1 ? "it" : "them: " + running.joined(separator: ", "))."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        for window in windows { window.close() }
    }
}
