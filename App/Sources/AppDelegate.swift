import AppKit
import MintCore
import MintPlugins
import MintSpeech
import MintTerminal
import MintUI
import MintUpdates

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings: SettingsStore
    private let commands = MintCommands()
    private let speaker: Speaker
    private let sounds = SoundPlayer()
    private let menu: MainMenu
    private let updates: UpdateCoordinator
    private let plugins: PluginCenter
    private let profileCommands: ProfileCommands
    private static let bundledPlugins = Bundle.main.resourceURL?.appendingPathComponent("Plugins", isDirectory: true)
    private var quick: QuickTerminal?
    private var guide: GuideWindowController?
    private var globalKeys: GlobalKeys?
    private var windows: [TerminalWindowController] = []
    private var settingsWindow: SettingsWindowController?
    private let fixture: UITestFixture?
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    override init() {
        fixture = UITestFixture.requested()
        settings = SettingsStore(defaults: fixture?.defaults ?? .standard)
        speaker = Speaker(settings: settings.value)
        BuiltinCommands.register(in: commands)
        profileCommands = ProfileCommands(commands: commands)
        profileCommands.update(settings.value.profiles)
        commands.keyOverrides = settings.value.keyBindings
        menu = MainMenu(registry: commands)
        updates = UpdateCoordinator(settings: settings, speaker: speaker, current: version)
        let support = fixture?.home ?? URL.applicationSupportDirectory.appendingPathComponent("Mint", isDirectory: true)
        plugins = PluginCenter(manager: PluginManager(support: support, bundled: Self.bundledPlugins, settings: settings), commands: commands, speaker: speaker, sounds: sounds)
        super.init()
        Automation.shared = Automation(center: plugins, commands: commands, settings: settings, openTerminal: { [weak self] in self?.openForAutomation($0) }, runInApp: { [weak self] in self?.runInApp($0) })
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        quick = QuickTerminal(speaker: speaker) { [weak self] in self?.openWindow(folder: nil, asTabOf: nil, isQuick: true) }
        // UI tests must not take keys from the whole Mac.
        if fixture == nil { globalKeys = GlobalKeys(commands: commands) { [weak self] in self?.runInApp($0) } }
        commands.onKeysChange = { [weak self] in
            guard let self else { return }
            settings.value.keyBindings = commands.keyOverrides
            updateGlobalKeys()
        }
        updateGlobalKeys()
        settings.onChange { [weak self] in self?.applySettings() }
        menu.showSettings = { [weak self] in self?.showSettings() }
        menu.runInApp = { [weak self] in self?.runInApp($0) }
        menu.updateTitle = { [updates] in updates.menuTitle }
        NSApp.mainMenu = menu.build()
        #if !DEBUG
        updates.startAutomaticChecks()
        #endif
        if fixture != nil {
            var log: [String] = []
            sounds.recorder = { _ in }
            speaker.recorder = { [weak self] text, _ in
                log.append(text)
                for window in self?.windows ?? [] { window.showSpoken(log.joined(separator: "\n")) }
            }
        }
        isReady = true
        Task { await plugins.manager.startEnabled() }
        let isHandedOver = !toOpen.isEmpty
        if isHandedOver { open(toOpen) } else { openFirstWindows() }
        toOpen = []
        NSApp.activate()
        // Not over a script or folder that another app handed over: then the next launch shows it.
        if fixture == nil, !isHandedOver, !defaults.bool(forKey: Self.guideKey) { showGuide() }
    }

    private static let guideKey = "guideShown"

    private func showGuide() {
        defaults.set(true, forKey: Self.guideKey)
        let controller = guide ?? GuideWindowController(settings: settings, commands: commands, speaker: speaker)
        guide = controller
        controller.start()
    }

    private func updateGlobalKeys() {
        for key in globalKeys?.update() ?? [] { speaker.say("\(key) cannot be used in every app", interrupting: false) }
    }

    /// `BuiltinCommands.appCommands`, which need no terminal in front.
    private func runInApp(_ id: CommandID) {
        switch id {
        case "window.new", "window.newTab": openWindow(folder: nil, asTabOf: nil)
        case "window.quick": quick?.toggle()
        case "app.checkForUpdates": updates.checkNow()
        case "app.guide": showGuide()
        default: if let profile = ProfileCommands.profile(id) { openProfile(profile, asTabOf: nil) }
        }
    }

    private func openForAutomation(_ new: Automation.NewTerminal) -> TerminalWindowController? {
        let parent = new.isTab ? (NSApp.orderedWindows.first { $0.windowController is TerminalWindowController }) : nil
        if new.folder == nil, new.command == nil, !new.staysEmpty, let profile = new.profile { return openProfile(profile, asTabOf: parent) }
        let window = openWindow(folder: new.folder, asTabOf: parent, profile: new.profile)
        if let command = new.command { window?.runAtStart(command: command) }
        return window
    }

    @discardableResult
    private func openProfile(_ id: UUID, asTabOf parent: NSWindow?) -> TerminalWindowController? {
        guard let profile = settings.value.profile(id) else { return nil }
        let start = profile.start(home: fixture?.home.path ?? NSHomeDirectory()) {
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: $0, isDirectory: &isFolder) && isFolder.boolValue
        }
        let window = openWindow(folder: start.folder, asTabOf: parent, profile: id)
        if let command = start.command { window?.runAtStart(command: command) }
        if let problem = start.problem { speaker.say(problem, interrupting: false) }
        return window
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
            openWindow(folder: nil, asTabOf: nil)?.runAtStart(script: url.path(percentEncoded: false))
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

    // MARK: The windows of last time

    /// Only folders are kept: nothing that ran is started again.
    private struct SavedWindow: Codable {
        var frame: String
        /// Of each tab.
        var panes: [PaneTree<String>]
        var selected: Int
        /// Of each tab.
        var profiles: [UUID?]?
    }

    private static let windowsKey = "windows"
    private var defaults: UserDefaults { fixture?.defaults ?? .standard }

    private func saveWindows() {
        var seen: Set<ObjectIdentifier> = [], saved: [SavedWindow] = []
        for controller in windows where !controller.isQuick {
            guard let window = controller.window, seen.insert(ObjectIdentifier(window)).inserted else { continue }
            let tabs = window.tabGroup?.windows ?? [window]
            tabs.forEach { seen.insert(ObjectIdentifier($0)) }
            // tmux keeps its own windows.
            let controllers = tabs.compactMap { $0.windowController as? TerminalWindowController }.filter { !$0.isTmux }
            guard !controllers.isEmpty else { continue }
            saved.append(SavedWindow(frame: window.frameDescriptor, panes: controllers.map(\.layout),
                                     selected: controllers.firstIndex { $0.window === window.tabGroup?.selectedWindow } ?? 0, profiles: controllers.map(\.profile)))
        }
        defaults.set(try? JSONEncoder().encode(saved), forKey: Self.windowsKey)
    }

    private func openFirstWindows() {
        let saved = settings.value.launchWindows == .last
            ? defaults.data(forKey: Self.windowsKey).flatMap { try? JSONDecoder().decode([SavedWindow].self, from: $0) } ?? [] : []
        for item in saved {
            var tabs: [NSWindow] = []
            for (index, panes) in item.panes.enumerated() {
                let profile = item.profiles.flatMap { $0.indices.contains(index) ? $0[index] : nil }
                let folder = panes.panes.first ?? ""
                guard let controller = openWindow(folder: folder.isEmpty ? nil : folder, asTabOf: tabs.last, profile: profile), let window = controller.window else { continue }
                if tabs.isEmpty { window.setFrame(from: item.frame) }
                controller.restore(panes)
                tabs.append(window)
            }
            if tabs.indices.contains(item.selected) { tabs[item.selected].makeKeyAndOrderFront(nil) }
        }
        if windows.isEmpty { openWindow(folder: nil, asTabOf: nil) }
    }

    private func applySettings() {
        profileCommands.update(settings.value.profiles)
        speaker.apply(settings.value)
        for window in windows { window.applySettings() }
    }

    /// A folder that is gone (or on a disk that is) becomes the home folder.
    private func launch(_ folder: String?, _ profile: UUID?) -> ShellLaunch {
        var isFolder: ObjCBool = false
        let folder = folder.flatMap { FileManager.default.fileExists(atPath: $0, isDirectory: &isFolder) && isFolder.boolValue ? $0 : nil }
        return fixture?.launch(folder: folder, version: version) ?? ShellLaunch(shell: settings.value.applying(settings.value.profile(profile)).shell, folder: folder, version: version, setsUpServers: settings.value.setsUpServers)
    }

    @discardableResult
    private func openWindow(folder: String?, asTabOf parent: NSWindow?, isQuick: Bool = false, profile: UUID? = nil) -> TerminalWindowController? {
        let launch = launch(folder, profile)
        do {
            let controller = try TerminalWindowController(settings: settings, commands: commands, speaker: speaker, sounds: sounds, launch: launch, version: version, plugins: plugins, profile: profile)
            prepare(controller, profile)
            if isQuick {
                controller.isQuick = true
                if fixture == nil { controller.window?.setFrameAutosaveName("QuickTerminal") }
                // It is shown by QuickTerminal.
                return controller
            }
            // The quick terminal has no tabs; a new one is a window.
            if let parent, (parent.windowController as? TerminalWindowController)?.isQuick != true, let window = controller.window { parent.addTabbedWindow(window, ordered: .above) }
            controller.showWindow(nil)
            return controller
        } catch {
            let alert = NSAlert()
            alert.messageText = "The shell could not be started"
            alert.informativeText = "\(launch.executable): \(error.localizedDescription) Check the shell in Settings, Terminal."
            alert.runModal()
            return nil
        }
    }

    /// What a window needs from the app.
    private func prepare(_ controller: TerminalWindowController, _ profile: UUID?) {
        controller.runInApp = { [weak self] in self?.runInApp($0) }
        controller.makeLaunch = { [unowned self] in self.launch($0, profile) }
        controller.openProfile = { [weak self] in self?.openProfile($0, asTabOf: $1) }
        controller.openWindow = { [weak self] folder, parent, command in
            let new = self?.openWindow(folder: folder, asTabOf: parent)
            if let command { new?.runAtStart(command: command) }
        }
        controller.onClose = { [weak self] closed in
            self?.windows.removeAll { $0 === closed }
            if closed.isQuick { self?.quick?.closed() }
        }
        controller.adoptTab = { [weak self] new, after in
            guard let self, let window = new.window else { return }
            prepare(new, new.profile)
            if let after, (after.windowController as? TerminalWindowController)?.isQuick != true { after.addTabbedWindow(window, ordered: .above) } else { window.orderFront(nil) }
        }
        windows.append(controller)
    }

    private func showSettings() {
        let controller = settingsWindow ?? SettingsWindowController(settings: settings, commands: commands, plugins: plugins.manager,
                                                                          pluginGuide: Self.bundledPlugins?.appendingPathComponent("README.md"))
        settingsWindow = controller
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { openWindow(folder: nil, asTabOf: nil) }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let running = windows.flatMap(\.runningPrograms)
        guard !running.isEmpty, fixture == nil else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = running.count == 1 ? "Quit while \(running[0]) is running?" : "Quit while \(running.count) programs are running?"
        alert.informativeText = "Quitting ends \(running.count == 1 ? "it" : "them: " + running.joined(separator: ", "))."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        saveWindows()
        quick?.forget()
        plugins.manager.stopAll()
        for window in windows { window.close() }
        if let app = updates.relaunchApp { UpdateInstaller.relaunchAfterQuit(app) }
    }
}
