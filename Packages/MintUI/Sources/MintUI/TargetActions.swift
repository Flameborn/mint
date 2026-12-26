import AppKit
import MintCore
import MintReader

/// Something the action key or its menu can do with what the review cursor is on. The first in the
/// list that has a title for a target is what the key does; the menu shows all that have one.
@MainActor
struct TargetAction {
    let id: String
    /// Nil where the action does not fit.
    let title: (ActionTarget, MintSettings) -> String?
    /// Returns what to say; empty says nothing.
    let run: (ActionTarget, TerminalWindowController) -> String
}

@MainActor
enum TargetActions {
    private(set) static var all: [TargetAction] = builtin

    static func register(_ action: TargetAction) {
        all.removeAll { $0.id == action.id }
        all.append(action)
    }

    static func fitting(_ target: ActionTarget, _ settings: MintSettings) -> [(action: TargetAction, title: String)] {
        all.compactMap { action in action.title(target, settings).map { (action, $0) } }
    }

    private static func path(_ target: ActionTarget) -> String? {
        switch target {
        case .folder(let path), .file(let path, _): path
        default: nil
        }
    }

    /// The target as text for the prompt or the clipboard.
    private static func text(_ target: ActionTarget) -> String {
        switch target {
        case .address(let url): url.absoluteString
        case .folder(let path), .file(let path, _), .serverFolder(let path), .serverFile(let path, _): path
        case .command(let text), .commit(let text): text
        }
    }

    private static let builtin: [TargetAction] = [
        // What the key does, by kind.
        TargetAction(id: "address.open") { target, _ in
            if case .address = target { "Open" } else { nil }
        } run: { target, _ in
            guard case .address(let url) = target else { return "" }
            return LinkOpener.open(url)
        },
        TargetAction(id: "folder.go") { target, _ in
            switch target {
            case .folder, .serverFolder: "Go There"
            default: nil
            }
        } run: { target, window in
            let path = text(target)
            return window.session.run("cd " + ShellQuoting.escape(path)) ?? "Going to \((path as NSString).lastPathComponent)"
        },
        TargetAction(id: "file.line") { target, settings in
            guard case .file(_, let line?) = target, let name = Editors.name(settings) else { return nil }
            return "Open Line \(line) in \(name)"
        } run: { edit($0, $1) },
        TargetAction(id: "file.open") { target, _ in
            guard case .file(let path, _) = target else { return nil }
            return LinkOpener.runs(path) ? "Show in the Finder, Because It Would Run" : "Open"
        } run: { target, _ in path(target).map { LinkOpener.open(file: $0) } ?? "" },
        TargetAction(id: "server.open") { target, settings in
            guard case .serverFile(_, let line) = target else { return nil }
            if let line, let name = Editors.name(settings) {
                return settings.editor == Editors.inTerminal ? "Open Line \(line) in \(name) on the Server" : "Open a Copy at Line \(line) in \(name)"
            }
            return "Open a Copy"
        } run: { target, window in
            guard case .serverFile(let path, let line) = target else { return "" }
            if line != nil, window.settingsValue.editor == Editors.inTerminal { return edit(.file(path: path, line: line), window) }
            return ServerFiles.open(path, line: line, window)
        },
        TargetAction(id: "command.type") { target, _ in
            if case .command = target { "Type Again, Without Running" } else { nil }
        } run: { type(text($0), $1) },
        TargetAction(id: "commit.show") { target, _ in
            if case .commit = target { "Show Commit" } else { nil }
        } run: { target, window in window.session.run("git show " + text(target)) ?? "" },

        // More, for the menu.
        TargetAction(id: "file.edit") { target, settings in
            guard case .file(_, nil) = target, let name = Editors.name(settings) else { return nil }
            return "Open in \(name)"
        } run: { edit($0, $1) },
        TargetAction(id: "command.run") { target, _ in
            if case .command = target { "Run Again" } else { nil }
        } run: { target, window in window.session.run(text(target)) ?? "" },
        TargetAction(id: "folder.tab") { target, _ in
            if case .folder = target { "Open in a New Tab" } else { nil }
        } run: { target, window in
            window.openWindow?(text(target), window.window, nil)
            return ""
        },
        TargetAction(id: "file.go") { target, _ in
            switch target {
            case .file, .serverFile: "Go to Its Folder"
            default: nil
            }
        } run: { target, window in
            let folder = (text(target) as NSString).deletingLastPathComponent
            return window.session.run("cd " + ShellQuoting.escape(folder)) ?? "Going to \((folder as NSString).lastPathComponent)"
        },
        TargetAction(id: "server.edit") { target, settings in
            guard case .serverFile = target else { return nil }
            return "Edit on the Server with \(settings.editor == Editors.inTerminal ? Editors.name(settings) ?? "vi" : "vi")"
        } run: { target, window in
            guard case .serverFile(let path, let line) = target else { return "" }
            let own = window.settingsValue.editor == Editors.inTerminal ? window.settingsValue.editorCommand : ""
            return window.session.run(Editors.command(own.isEmpty ? "vi +{line} {file}" : own, file: path, line: line)) ?? ""
        },
        TargetAction(id: "server.save") { target, _ in
            if case .serverFile = target { "Copy to Downloads" } else { nil }
        } run: { target, window in ServerFiles.save(text(target), window) },
        TargetAction(id: "path.basil") { target, _ in
            path(target) != nil && Basil.app != nil ? "Show in Basil" : nil
        } run: { target, window in
            Basil.show(text(target)) { window.session.speaker.say($0) }
            return ""
        },
        TargetAction(id: "path.finder") { target, _ in
            path(target) != nil ? "Show in the Finder" : nil
        } run: { target, _ in
            LinkOpener.revealer(URL(fileURLWithPath: text(target)))
            return ""
        },
        TargetAction(id: "text.type") { target, _ in
            switch target {
            case .command: nil
            case .folder, .file, .serverFolder, .serverFile: "Type the Path"
            default: "Type It"
            }
        } run: { target, window in
            // An address can hold signs that mean something to the shell.
            type(ShellQuoting.escape(text(target)), window)
        },
        TargetAction(id: "text.copy") { target, _ in
            switch target {
            case .folder, .file, .serverFolder, .serverFile: "Copy the Path"
            default: "Copy"
            }
        } run: { target, window in
            window.copy(text(target), "Copied")
            return ""
        },
    ]

    private static func edit(_ target: ActionTarget, _ window: TerminalWindowController) -> String {
        guard case .file(let path, let line) = target else { return "" }
        let settings = window.settingsValue
        if settings.editor == Editors.inTerminal { return window.session.run(Editors.command(settings.editorCommand, file: path, line: line)) ?? "" }
        return Editors.open(path, line: line, settings) ? "Opening" : "The editor could not be started"
    }

    /// Text at the prompt is there to go on with, so the review layer is left.
    static func type(_ text: String, _ window: TerminalWindowController) -> String {
        if let problem = window.session.insertText(text) { return problem }
        window.isReviewing = false
        if window.settingsValue.tracksCursor { window.session.review.reset() }
        return ""
    }
}

/// Files of a server, brought to this Mac to be opened.
@MainActor
enum ServerFiles {
    /// Larger files are only copied when asked for.
    static let mostToOpen = 100_000_000

    static func open(_ path: String, line: Int?, _ window: TerminalWindowController) -> String {
        guard let channel = window.session.serverChannel else { return "The connection is over" }
        let name = name(path), speaker = window.session.speaker, settings = window.settingsValue
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Mint copies/\(UUID().uuidString)")
        Task {
            guard let size = await channel.size(of: path) else { return speaker.say("\(name) cannot be read") }
            guard size <= mostToOpen else { return speaker.say("\(name) has \(size / 1_000_000) megabytes. Copy it to Downloads from the menu") }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let file = folder.appendingPathComponent(name)
            guard await channel.copy(path, to: file) else { return speaker.say("\(name) could not be copied") }
            if line != nil, Editors.name(settings) != nil, settings.editor != Editors.inTerminal {
                speaker.say(Editors.open(file.path, line: line, settings) ? "Opening a copy" : "The editor could not be started")
            } else {
                let answer = LinkOpener.open(file: file.path)
                speaker.say(answer == "Opening" ? "Opening a copy" : answer)
            }
        }
        return ""
    }

    static func save(_ path: String, _ window: TerminalWindowController, to downloads: URL = .downloadsDirectory) -> String {
        guard let channel = window.session.serverChannel else { return "The connection is over" }
        let name = name(path), speaker = window.session.speaker
        // Nothing is replaced: "a.txt", "a 2.txt".
        var file = downloads.appendingPathComponent(name), number = 2
        while FileManager.default.fileExists(atPath: file.path) {
            let base = (name as NSString).deletingPathExtension, type = (name as NSString).pathExtension
            file = downloads.appendingPathComponent("\(base) \(number)" + (type.isEmpty ? "" : "." + type))
            number += 1
        }
        Task { [file] in speaker.say(await channel.copy(path, to: file) ? "\(file.lastPathComponent) is in \(downloads.lastPathComponent)" : "\(name) could not be copied", interrupting: false) }
        return "Copying \(name)"
    }

    private static func name(_ path: String) -> String {
        let name = (path as NSString).lastPathComponent.filter { !$0.unicodeScalars.contains { $0.properties.generalCategory == .control } }
        return name.isEmpty || name == "/" ? "file" : name
    }
}

/// The file manager Basil, Mint's sister app.
@MainActor
enum Basil {
    static var app: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.flameborn.basil") }

    /// Its SFTP connections, read from its settings. Not with another home folder, which is a test's.
    static func servers(home: URL) -> [SSHHost] {
        guard home.standardizedFileURL.path == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path,
              let settings = UserDefaults(suiteName: "com.flameborn.basil")?.data(forKey: "basil.settings") else { return [] }
        return BasilServers.read(settings, home: home)
    }

    /// Its active pane goes to the folder, or to the file in its folder. `failed` gets what to say.
    static func show(_ path: String, failed: @escaping @MainActor (String) -> Void) {
        guard let app else { return failed("Basil is not installed") }
        // Versions before this was added have no document types.
        guard Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleDocumentTypes") != nil else { return failed("This version of Basil cannot show it, a newer one is needed") }
        NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: app, configuration: .init()) { _, error in
            if error != nil { Task { @MainActor in failed("Basil could not show it") } }
        }
    }
}

extension TerminalWindowController {
    /// The action key: opens or goes to what the review cursor is on, or to the only thing in its line.
    func act() {
        session.actionsAtReview(inThisPane { $0.act($1) })
    }

    private static let noAnswer = "The server did not tell what is here"

    private func act(_ found: (here: FoundAction?, all: [FoundAction])?) {
        guard let (here, all) = found else { return session.speaker.say(Self.noAnswer) }
        if let target = here ?? (all.count == 1 ? all[0] : nil) { return perform(target) }
        guard !all.isEmpty else { return session.speaker.say("Nothing to open here") }
        // Several, and the cursor on none: ask, not guess.
        popUp(all.compactMap { found in
            TargetActions.fitting(found.target, settingsValue).first.map { MenuEntry("\(label(found)), \($0.title)") { [weak self] in self?.perform(found) } }
        })
    }

    private func perform(_ found: FoundAction) {
        guard let first = TargetActions.fitting(found.target, settingsValue).first else { return }
        run(first.action, found)
    }

    private func run(_ action: TargetAction, _ found: FoundAction) {
        let answer = action.run(found.target, self)
        if !answer.isEmpty { session.speaker.say(answer) }
    }

    private func label(_ found: FoundAction) -> String { found.text.count > 60 ? found.text.prefix(60) + "..." : found.text }

    private func entries(_ found: FoundAction) -> [MenuEntry] {
        TargetActions.fitting(found.target, settingsValue).map { fit in MenuEntry(fit.title) { [weak self] in self?.run(fit.action, found) } }
    }

    /// Everything that can be done here, always with the word and the line as text.
    func showActions() {
        // Without an answer from a server the words can still be used.
        session.actionsAtReview(inThisPane { $0.showActions($1?.here, $1?.all ?? []) })
    }

    private func showActions(_ here: FoundAction?, _ all: [FoundAction]) {
        var menu: [MenuEntry] = []
        if let target = here ?? (all.count == 1 ? all[0] : nil) { menu = entries(target) } else {
            menu = all.map { found in MenuEntry(label(found), children: entries(found)) }
        }
        let word = session.review.plainWord, line = session.review.plainLine
        if !word.isEmpty {
            menu.append(MenuEntry("Type the Word") { [weak self] in
                guard let self else { return }
                let answer = TargetActions.type(ShellQuoting.escape(word), self)
                if !answer.isEmpty { session.speaker.say(answer) }
            })
            menu.append(MenuEntry("Copy the Word") { [weak self] in self?.copy(word, "Copied") })
        }
        if !line.isEmpty { menu.append(MenuEntry("Copy the Line") { [weak self] in self?.copy(line, "Copied") }) }
        guard !menu.isEmpty else { return session.speaker.say("Nothing here") }
        popUp(menu)
    }

    private func popUp(_ entries: [MenuEntry]) {
        terminal.showReviewCursor()
        // Not inside the key's own handling: the menu runs a loop of its own until it closes.
        DispatchQueue.main.async { [self] in
            MenuEntry.menu(entries).popUp(positioning: nil, at: terminal.reviewCursorPoint, in: terminal)
        }
    }
}

@MainActor
private final class MenuEntry: NSObject {
    let title: String
    let children: [MenuEntry]
    private let action: () -> Void

    init(_ title: String, children: [MenuEntry] = [], _ action: @escaping () -> Void = {}) {
        self.title = title
        self.children = children
        self.action = action
    }

    @objc func choose() { action() }

    static func menu(_ entries: [MenuEntry]) -> NSMenu {
        let menu = NSMenu(title: "Actions")
        for entry in entries {
            let item = NSMenuItem(title: entry.title, action: #selector(choose), keyEquivalent: "")
            item.target = entry
            // An item does not keep its target.
            item.representedObject = entry
            if !entry.children.isEmpty { item.submenu = self.menu(entry.children) }
            menu.addItem(item)
        }
        return menu
    }
}
