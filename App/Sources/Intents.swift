import AppIntents
import MintUI
import UniformTypeIdentifiers

// The actions that Shortcuts, Spotlight and Siri offer. They are in the app itself because macOS looks for them there.

@MainActor
private func mint() throws -> Automation {
    guard let mint = Automation.shared else { throw Automation.Problem("Mint is not ready") }
    return mint
}

struct ProfileEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Profile"
    static let defaultQuery = ProfileQuery()
    let id: UUID
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct ProfileQuery: EnumerableEntityQuery {
    @MainActor func allEntities() async throws -> [ProfileEntity] { try mint().profiles.map { ProfileEntity(id: $0.id, name: $0.name) } }
    func entities(for ids: [UUID]) async throws -> [ProfileEntity] { try await allEntities().filter { ids.contains($0.id) } }
    func suggestedEntities() async throws -> [ProfileEntity] { try await allEntities() }
}

struct MintCommandEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Mint Command"
    static let defaultQuery = MintCommandQuery()
    let id: String
    let title: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

struct MintCommandQuery: EntityStringQuery {
    @MainActor private func all() throws -> [MintCommandEntity] { try mint().allCommands.map { MintCommandEntity(id: $0.id, title: $0.title) } }
    func entities(for ids: [String]) async throws -> [MintCommandEntity] { try await all().filter { ids.contains($0.id) } }
    func entities(matching text: String) async throws -> [MintCommandEntity] { try await all().filter { $0.title.localizedCaseInsensitiveContains(text) } }
    func suggestedEntities() async throws -> [MintCommandEntity] { try await all() }
}

enum RunPlace: String, AppEnum {
    case front, window, tab
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Place"
    static let caseDisplayRepresentations: [RunPlace: DisplayRepresentation] = [.front: "the terminal used last", .window: "a new window", .tab: "a new tab"]
}

struct RunCommandIntent: AppIntent {
    static let title: LocalizedStringResource = "Run Command"
    static let description = IntentDescription("Runs a command in Mint and gives back what it printed.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Command") var command: String
    @Parameter(title: "Run In", default: .front) var place: RunPlace
    @Parameter(title: "Folder", description: "For a new window or tab.", supportedContentTypes: [.folder]) var folder: IntentFile?
    @Parameter(title: "Wait Until It Ends", default: true) var waits: Bool
    @Parameter(title: "Stop the Shortcut If It Fails", default: true) var stops: Bool

    static var parameterSummary: some ParameterSummary {
        When(\.$place, .equalTo, .front) {
            Summary("Run \(\.$command) in \(\.$place)") {
                \.$waits
                \.$stops
            }
        } otherwise: {
            Summary("Run \(\.$command) in \(\.$place)") {
                \.$folder
                \.$waits
                \.$stops
            }
        }
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let mint = try mint()
        var new = Automation.NewTerminal(folder: folder?.fileURL?.path(percentEncoded: false), isTab: place == .tab)
        guard waits else {
            if place == .front { try mint.run(command, in: nil) } else {
                new.command = command
                try mint.open(new)
            }
            return .result(value: "")
        }
        let result = place == .front ? try await mint.runAndWait(command, in: nil) : try await mint.runAndWait(command, in: new)
        if stops, let status = result.status, status != 0 { throw Automation.Problem("The command ended with exit status \(status)") }
        return .result(value: result.output)
    }
}

struct OpenTerminalIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Terminal"
    static let description = IntentDescription("Opens a window or tab in Mint, in a folder or with a profile.")
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Folder", supportedContentTypes: [.folder]) var folder: IntentFile?
    @Parameter(title: "Profile") var profile: ProfileEntity?
    @Parameter(title: "As a Tab", default: false) var isTab: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Open a terminal in \(\.$folder)") {
            \.$profile
            \.$isTab
        }
    }

    @MainActor func perform() async throws -> some IntentResult {
        try mint().open(Automation.NewTerminal(folder: folder?.fileURL?.path(percentEncoded: false), profile: profile?.id, isTab: isTab))
        return .result()
    }
}

enum TerminalDetail: String, AppEnum {
    case output, command, status, screen, folder, program, title
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Detail"
    static let caseDisplayRepresentations: [TerminalDetail: DisplayRepresentation] = [
        .output: "last output", .command: "last command", .status: "last exit status", .screen: "text on the screen", .folder: "folder", .program: "program", .title: "title",
    ]
}

struct GetFromTerminalIntent: AppIntent {
    static let title: LocalizedStringResource = "Get from Terminal"
    static let description = IntentDescription("Gets the last output, the exit status, the folder and more from the terminal used last.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Detail", default: .output) var detail: TerminalDetail
    static var parameterSummary: some ParameterSummary { Summary("Get the \(\.$detail) from the terminal used last") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try mint().detail(Automation.Detail(rawValue: detail.rawValue) ?? .output, of: nil))
    }
}

struct TypeTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Type Text in Terminal"
    static let description = IntentDescription("Types text in the terminal used last. Never at a password prompt.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Text") var text: String
    @Parameter(title: "Press Return", description: "To answer a program that runs.", default: false) var submits: Bool
    static var parameterSummary: some ParameterSummary { Summary("Type \(\.$text) in the terminal used last") { \.$submits } }

    @MainActor func perform() async throws -> some IntentResult {
        try mint().type(text, in: nil, submits: submits)
        return .result()
    }
}

struct MintCommandIntent: AppIntent {
    static let title: LocalizedStringResource = "Do Mint Command"
    static let description = IntentDescription("Does any command from Mint's menus, reviewing included.")
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Command") var command: MintCommandEntity
    static var parameterSummary: some ParameterSummary { Summary("Do \(\.$command) in Mint") }

    @MainActor func perform() async throws -> some IntentResult {
        try mint().perform(command.id)
        return .result()
    }
}

struct MintShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenTerminalIntent(), phrases: ["Open a terminal in \(.applicationName)", "Open a \(.applicationName) terminal"], shortTitle: "Open Terminal", systemImageName: "terminal")
        AppShortcut(intent: GetFromTerminalIntent(), phrases: ["Get the last output from \(.applicationName)"], shortTitle: "Get Last Output", systemImageName: "text.alignleft")
    }
}
