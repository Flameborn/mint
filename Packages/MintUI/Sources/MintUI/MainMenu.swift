import AppKit
import MintCore

/// The menu bar, made from the command registry.
@MainActor
public final class MainMenu: NSObject, NSMenuItemValidation, NSMenuDelegate {
    private let registry: MintCommands
    public var showSettings: (() -> Void)?
    /// Runs one of `BuiltinCommands.appCommands` when no terminal is in front.
    public var runInApp: ((CommandID) -> Void)?
    /// Names the new version once one was found.
    public var updateTitle: (() -> String)?

    public init(registry: MintCommands) { self.registry = registry }

    private var controller: TerminalWindowController? { NSApp.keyWindow?.windowController as? TerminalWindowController }

    public func build() -> NSMenu {
        let bar = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = bar.addItem(withTitle: title, action: nil, keyEquivalent: ""), menu = NSMenu(title: title)
            item.submenu = menu
            return menu
        }
        let app = submenu("Mint")
        app.addItem(withTitle: "About Mint", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.delegate = self
        addCommands(of: BuiltinCommands.appMenu, to: app)
        app.addItem(.separator())
        app.addItem(withTitle: "Settings...", action: #selector(openSettings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Mint", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = app.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit Mint", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        for title in BuiltinCommands.menus {
            let menu = submenu(title)
            menu.delegate = self
            addCommands(of: title, to: menu)
        }

        let window = submenu("Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        NSApp.windowsMenu = window
        let help = submenu(BuiltinCommands.helpMenu)
        help.delegate = self
        addCommands(of: BuiltinCommands.helpMenu, to: help)
        NSApp.helpMenu = help
        return bar
    }

    private func addCommands(of title: String, to menu: NSMenu) {
        for command in registry.allCommands where command.menu == title {
            let item = menu.addItem(withTitle: command.title, action: #selector(runCommand(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = command.id
        }
        setKeys(menu)
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        guard BuiltinCommands.changingMenus.contains(menu.title) else { return setKeys(menu) }
        menu.removeAllItems()
        addCommands(of: menu.title, to: menu)
        if menu.items.isEmpty { menu.addItem(withTitle: "No Commands", action: nil, keyEquivalent: "") }
    }

    /// The keys as they are bound now. Only keys with Cmd: the others would be taken from the shell
    /// in windows that are not terminals.
    private func setKeys(_ menu: NSMenu) {
        for item in menu.items {
            guard let id = item.representedObject as? CommandID else { continue }
            let chord = registry.chords(for: id, layer: .always).first { $0.modifiers.contains(.command) }
            item.keyEquivalent = chord?.menuKey ?? ""
            item.keyEquivalentModifierMask = chord?.menuModifiers ?? []
        }
    }

    @objc private func openSettings() { showSettings?() }

    @objc private func runCommand(_ item: NSMenuItem) {
        guard let id = item.representedObject as? CommandID, let command = registry.command(id) else { return }
        if let controller { controller.run(command) } else if BuiltinCommands.isAppCommand(id) { runInApp?(id) } else if id == "window.close" { NSApp.keyWindow?.performClose(nil) } else {
            // Cmd+C, Cmd+V in the text fields of the settings.
            let selector = id == "edit.copy" ? #selector(NSText.copy(_:)) : id == "edit.paste" ? #selector(NSText.paste(_:)) : nil
            if let selector { NSApp.sendAction(selector, to: nil, from: item) }
        }
    }

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let id = item.representedObject as? CommandID else { return true }
        if id == "review.toggle" { item.state = controller?.isReviewing == true ? .on : .off }
        if id == "review.track" { item.state = controller?.settingsValue.tracksCursor == true ? .on : .off }
        if id == "speech.punctuation" { item.state = controller?.settingsValue.saysPunctuation == true ? .on : .off }
        if id == "speech.quiet" { item.state = controller?.session.isQuiet == false ? .on : .off }
        if id == "app.checkForUpdates", let updateTitle { item.title = updateTitle() }
        return controller != nil || BuiltinCommands.isAppCommand(id) || ["window.close", "edit.copy", "edit.paste"].contains(id)
    }
}

extension KeyChord {
    var menuKey: String {
        func code(_ value: Int) -> String { String(UnicodeScalar(value)!) }
        switch key {
        case .character(let c): return c
        case .up: return code(NSUpArrowFunctionKey)
        case .down: return code(NSDownArrowFunctionKey)
        case .left: return code(NSLeftArrowFunctionKey)
        case .right: return code(NSRightArrowFunctionKey)
        case .home: return code(NSHomeFunctionKey)
        case .end: return code(NSEndFunctionKey)
        case .pageUp: return code(NSPageUpFunctionKey)
        case .pageDown: return code(NSPageDownFunctionKey)
        case .function(let n): return code(NSF1FunctionKey + n - 1)
        default: return ""
        }
    }

    var menuModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        return flags
    }
}
