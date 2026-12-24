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
        if toOpen.isEmpty { openWindow(folder: nil, asTabOf: nil) } else { open(toOpen) }
        toOpen = []
        NSApp.activate()
    }

    private var isReady = false
    private var toOpen: [URL] = []

    /// What other apps hand over (documented in docs/other-apps.md): a folder gets a window in it, a
    /// script (.command or .tool) a window that runs it, any other file a window in its folder.
    func application(_ application: NSApplication, open urls: [URL]) {
        if isReady { open(urls.filter(\.isFileURL)) } else { toOpen += urls.filter(\.isFileURL) }
    }

    private func open(_ urls: [URL]) {
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isExecutableKey, .quarantinePropertiesKey])
            if values?.isDirectory == true {
                openWindow(folder: url.path(percentEncoded: false), asTabOf: nil)
                continue
            }
            let isScript = ["command", "tool"].contains(url.pathExtension.lowercased()) && values?.isExecutable == true
            let folder = url.deletingLastPathComponent().path(percentEncoded: false)
            guard isScript, values?.quarantineProperties == nil || confirms(url) else {
                openWindow(folder: folder, asTabOf: nil)
                continue
            }
            openWindow(folder: nil, asTabOf: nil, running: url.path(percentEncoded: false))
        }
    }

    /// macOS marks what was downloaded; that must not run by being opened.
    private func confirms(_ script: URL) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Run \(script.lastPathComponent)?"
        alert.informativeText = "This script was downloaded. It can do anything you can do. Without running it, Mint opens its folder."
        alert.addButton(withTitle: "Do Not Run")
        alert.addButton(withTitle: "Run")
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func applySettings() {
        speaker.apply(settings.value)
        for window in windows { window.applySettings() }
    }

    private func openWindow(folder: String?, asTabOf parent: NSWindow?, running script: String? = nil) {
        let launch = fixture?.launch(folder: folder, version: version) ?? ShellLaunch(shell: settings.value.shell, folder: folder, version: version)
        do {
            let controller = try TerminalWindowController(settings: settings, commands: commands, speaker: speaker, sounds: sounds, launch: launch, version: version)
            controller.openWindow = { [weak self] in self?.openWindow(folder: $0, asTabOf: $1) }
            controller.onClose = { [weak self] closed in self?.windows.removeAll { $0 === closed } }
            if let script { controller.runAtStart(script) }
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
