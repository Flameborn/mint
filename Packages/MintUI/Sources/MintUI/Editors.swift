import AppKit
import MintCore
import MintReader

/// A text editor that can open a file at a line. `{file}` and `{line}` in the arguments are filled in.
struct EditorApp: Identifiable {
    let id: String
    let name: String
    let bundleID: String
    /// Inside the app.
    let executable: String
    let arguments: [String]
}

@MainActor
enum Editors {
    /// Runs at the prompt of the terminal, for editors such as vim.
    static let inTerminal = "terminal"
    /// The user's own command, run without a terminal.
    static let custom = "custom"

    private(set) static var all: [EditorApp] = [
        EditorApp(id: "vscode", name: "Visual Studio Code", bundleID: "com.microsoft.VSCode", executable: "Contents/Resources/app/bin/code", arguments: ["-g", "{file}:{line}"]),
        EditorApp(id: "cursor", name: "Cursor", bundleID: "com.todesktop.230313mzl4w4u92", executable: "Contents/Resources/app/bin/cursor", arguments: ["-g", "{file}:{line}"]),
        EditorApp(id: "zed", name: "Zed", bundleID: "dev.zed.Zed", executable: "Contents/MacOS/cli", arguments: ["{file}:{line}"]),
        EditorApp(id: "sublime", name: "Sublime Text", bundleID: "com.sublimetext.4", executable: "Contents/SharedSupport/bin/subl", arguments: ["{file}:{line}"]),
        EditorApp(id: "bbedit", name: "BBEdit", bundleID: "com.barebones.bbedit", executable: "Contents/Helpers/bbedit_tool", arguments: ["+{line}", "{file}"]),
        EditorApp(id: "textmate", name: "TextMate", bundleID: "com.macromates.TextMate", executable: "Contents/MacOS/mate", arguments: ["--async", "--line", "{line}", "{file}"]),
        EditorApp(id: "xcode", name: "Xcode", bundleID: "com.apple.dt.Xcode", executable: "Contents/Developer/usr/bin/xed", arguments: ["--line", "{line}", "{file}"]),
    ]

    static func register(_ editor: EditorApp) {
        all.removeAll { $0.id == editor.id }
        all.append(editor)
    }

    static func url(_ editor: EditorApp) -> URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: editor.bundleID) }

    /// The chosen editor's name; nil when none is set or it is gone.
    static func name(_ settings: MintSettings) -> String? {
        switch settings.editor {
        case inTerminal, custom: settings.editorCommand.isEmpty ? nil : ActionFinder.words(settings.editorCommand).first.map { ($0 as NSString).lastPathComponent }
        default: all.first { $0.id == settings.editor && url($0) != nil }?.name
        }
    }

    /// The user's command with the file's name quoted for a shell.
    static func command(_ template: String, file: String, line: Int?) -> String {
        let hasFile = template.contains("{file}")
        return (hasFile ? template : template + " {file}").replacingOccurrences(of: "{line}", with: String(line ?? 1))
            .replacingOccurrences(of: "{file}", with: ShellQuoting.escape(file))
    }

    /// Starts the editor outside the terminal; false when it could not be started.
    static func open(_ file: String, line: Int?, _ settings: MintSettings) -> Bool {
        let process = Process()
        if settings.editor == custom {
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", command(settings.editorCommand, file: file, line: line)]
            var environment = ProcessInfo.processInfo.environment
            environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin")
            process.environment = environment
        } else {
            guard let editor = all.first(where: { $0.id == settings.editor }), let app = url(editor) else { return false }
            process.executableURL = app.appendingPathComponent(editor.executable)
            process.arguments = editor.arguments.map { $0.replacingOccurrences(of: "{line}", with: String(line ?? 1)).replacingOccurrences(of: "{file}", with: file) }
        }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        return true
    }
}
