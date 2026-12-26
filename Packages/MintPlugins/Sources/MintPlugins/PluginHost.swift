import Foundation

/// Mint's side of plugins: the terminals, speech, dialogs and commands. Terminals are named by number.
@MainActor
public protocol PluginHost: AnyObject {
    /// The terminal in front, or the one used last.
    var frontTerminal: Int? { get }
    /// nil when it is gone.
    func terminal(_ id: Int) -> (any PluginTerminal)?
    func say(_ text: String, interrupting: Bool)
    func play(sound: String)
    func notify(_ title: String, _ text: String)
    var clipboardText: String? { get set }
    func ask(_ dialog: PluginDialog, terminal: Int?) async -> PluginDialogAnswer
    /// Returns the keys that were not given to the command because another one has them.
    func register(_ command: PluginCommand) -> [String]
    func unregister(_ commands: [String])
    /// A plugin began or stopped to listen: sessions read what they need for that.
    func listeningChanged()
}

/// One terminal, as plugins see it.
@MainActor
public protocol PluginTerminal: AnyObject {
    var pluginInfo: PluginTerminalInfo { get }
    /// The lines the window shows.
    var pluginScreen: [String] { get }
    /// What the last command printed.
    var pluginOutput: [String] { get }
    /// The line the review cursor is on.
    var pluginLine: String { get }
    /// What is typed at the prompt.
    var pluginInput: String { get }
    var pluginHistory: [PluginCommandRun] { get }
    // Each returns what stands in the way, or nil when it was done.
    func pluginType(_ text: String) -> String?
    func pluginAnswer(_ text: String) -> String?
    /// Runs a command for the plugin `id`. `ended` is called once with its result, or with nil when it did
    /// not start or the terminal went away; not when there is a problem.
    func pluginRun(_ command: String, by id: String, ended: (@MainActor (PluginCommandRun?) -> Void)?) -> String?
}

public struct PluginTerminalInfo: Sendable {
    public var folder: String?
    public var title: String
    /// The program in front, the shell when none runs.
    public var program: String
    /// The command that runs, if one does.
    public var command: String?
    public var isOnServer: Bool

    public init(folder: String?, title: String, program: String, command: String?, isOnServer: Bool) {
        self.folder = folder
        self.title = title
        self.program = program
        self.command = command
        self.isOnServer = isOnServer
    }
}

public struct PluginCommandRun: Sendable {
    public var command: String
    public var status: Int?
    public var seconds: Double
    public var folder: String?
    /// The id of the plugin that ran it.
    public var plugin: String?
    public var output: [String]?

    public init(command: String, status: Int?, seconds: Double, folder: String?, plugin: String? = nil, output: [String]? = nil) {
        self.command = command
        self.status = status
        self.seconds = seconds
        self.folder = folder
        self.plugin = plugin
        self.output = output
    }

    var lua: LuaValue {
        .record(["command": .string(command), "status": status.map { .number(Double($0)) } ?? .nil, "seconds": .number(seconds),
                 "folder": folder.map(LuaValue.string) ?? .nil, "plugin": plugin.map(LuaValue.string) ?? .nil,
                 "output": output.map { .array($0.map(LuaValue.string)) } ?? .nil].filter { !$0.value.isNil })
    }
}

/// A line that is about to be read, for the plugins' readers.
public struct PluginLine: Sendable {
    public var text: String
    /// "output" or "prompt".
    public var kind: String
    public var command: String?
    public var program: String

    public init(text: String, kind: String, command: String?, program: String) {
        self.text = text
        self.kind = kind
        self.command = command
        self.program = program
    }
}

/// A command of a plugin, for the registry.
public struct PluginCommand {
    public var id: String
    public var title: String
    public var keys: [String]
    /// Keys of the review layer.
    public var reviewKeys: [String]
    /// Gets the terminal's number.
    public var run: @MainActor (Int) -> Void
}

public enum PluginEvent: Sendable {
    /// Lines that a program printed.
    case lines([String])
    case start(command: String, folder: String?, plugin: String?)
    case finish(PluginCommandRun)

    var name: String {
        switch self {
        case .lines: "line"
        case .start: "start"
        case .finish: "finish"
        }
    }

    var items: [LuaValue] {
        switch self {
        case .lines(let lines): lines.map { .record(["text": .string($0)]) }
        case .start(let command, let folder, let plugin):
            [.record(["command": .string(command), "folder": folder.map(LuaValue.string) ?? .nil, "plugin": plugin.map(LuaValue.string) ?? .nil].filter { !$0.value.isNil })]
        case .finish(let run): [run.lua]
        }
    }
}

/// A question a plugin asks.
public enum PluginDialog: Sendable, Equatable {
    /// A text field, prefilled with `text`.
    case text(plugin: String, message: String, text: String)
    case confirm(plugin: String, message: String, button: String)
    case choose(plugin: String, message: String, options: [String])
    /// Asked when a plugin is turned on.
    case permissions(plugin: String, permissions: [PluginPermission])
}

public enum PluginDialogAnswer: Sendable, Equatable {
    case cancelled
    case text(String)
    case confirmed
    case chosen(Int)
}
