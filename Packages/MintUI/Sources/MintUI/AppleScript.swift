import AppKit

// The names in `App/Resources/Mint.sdef` lead here. Cocoa calls all of this on the main thread.

extension NSApplication {
    @objc nonisolated var mintTerminals: [ScriptTerminal] { MainActor.assumeIsolated { (Automation.shared?.sessions ?? []).map { ScriptTerminal(number: $0.id) } } }
    @objc nonisolated var mintCurrentTerminal: ScriptTerminal? { MainActor.assumeIsolated { Automation.shared?.front.map { ScriptTerminal(number: $0) } } }
    @objc nonisolated func valueInMintTerminals(withUniqueID id: Any) -> ScriptTerminal? {
        let number = (id as? NSNumber)?.intValue
        return mintTerminals.first { $0.number == number }
    }
}

/// A terminal as scripts see it.
@objc(MintScriptTerminal)
final class ScriptTerminal: NSObject, Sendable {
    let number: Int
    init(number: Int) { self.number = number }

    private func detail(_ detail: Automation.Detail) -> String { MainActor.assumeIsolated { (try? Automation.shared?.detail(detail, of: number)) ?? "" } }
    @objc var uniqueID: Int { number }
    @objc var name: String { detail(.title) }
    @objc var folder: String { detail(.folder) }
    @objc var program: String { detail(.program) }
    @objc var screenText: String { detail(.screen) }
    @objc var lastCommand: String { detail(.command) }
    @objc var lastOutput: String { detail(.output) }
    /// Nil is AppleScript's "missing value".
    @objc var lastStatus: NSNumber? { Int(detail(.status)).map { NSNumber(value: $0) } }
    @objc var isBusy: Bool { MainActor.assumeIsolated { (try? Automation.shared?.session(number).pluginInfo.command) != nil } }

    override var objectSpecifier: NSScriptObjectSpecifier? {
        guard let app = NSScriptClassDescription(for: NSApplication.self) else { return nil }
        return NSUniqueIDSpecifier(containerClassDescription: app, containerSpecifier: nil, key: "mintTerminals", uniqueID: number)
    }
}

/// The commands of the dictionary.
class ScriptCommand: NSScriptCommand {
    private struct Unchecked<Value>: @unchecked Sendable { let value: Value }

    @MainActor func perform(_ mint: Automation) throws -> Any? { nil }

    final override func performDefaultImplementation() -> Any? {
        let command = Unchecked(value: self)
        return MainActor.assumeIsolated {
            Unchecked(value: command.value.attempt {
                guard let mint = Automation.shared else { throw Automation.Problem("Mint is not ready") }
                return try command.value.perform(mint)
            })
        }.value
    }

    private func attempt(_ run: () throws -> Any?) -> Any? {
        do { return try run() } catch {
            scriptErrorNumber = Int(errAEEventFailed)
            scriptErrorString = error.localizedDescription
            return nil
        }
    }

    /// Suspends the script, not Mint, until there is a result.
    @MainActor final func later(_ run: @escaping @MainActor () async throws -> String) {
        let command = Unchecked(value: self)
        suspendExecution()
        Task { @MainActor in
            let result: Swift.Result<String, any Error>
            do { result = .success(try await run()) } catch { result = .failure(error) }
            command.value.resumeExecution(withResult: command.value.attempt { try result.get() })
        }
    }

    final func argument<Value>(_ name: String) -> Value? { evaluatedArguments?[name] as? Value }

    /// Nil when none was named; a problem when it is gone.
    final func terminal() throws -> Int? {
        guard arguments?["Terminal"] != nil else { return nil }
        guard let terminal: ScriptTerminal = argument("Terminal") else { throw Automation.Problem("That terminal is closed") }
        return terminal.number
    }

    final func text() throws -> String {
        guard let text = directParameter as? String else { throw Automation.Problem("The text is missing") }
        return text
    }

    @MainActor final func newTerminal(_ mint: Automation) throws -> Automation.NewTerminal {
        let profile: String? = argument("Profile")
        return Automation.NewTerminal(folder: argument("Folder"), profile: try profile.map(mint.profile(named:)))
    }
}

@objc(MintDoScriptCommand)
final class DoScriptCommand: ScriptCommand {
    override func perform(_ mint: Automation) throws -> Any? {
        let command = try text(), waits = argument("Waiting") ?? false
        if let id = try terminal() {
            if waits {
                later { try await mint.runAndWait(command, in: id).output }
                return nil
            }
            try mint.run(command, in: id)
            return ScriptTerminal(number: id)
        }
        if waits {
            later { try await mint.runAndWait(command, in: Automation.NewTerminal()).output }
            return nil
        }
        return ScriptTerminal(number: try mint.open(Automation.NewTerminal(command: command)))
    }
}

@objc(MintCreateWindowCommand)
final class CreateWindowCommand: ScriptCommand {
    override func perform(_ mint: Automation) throws -> Any? { ScriptTerminal(number: try mint.open(newTerminal(mint))) }
}

@objc(MintCreateTabCommand)
final class CreateTabCommand: ScriptCommand {
    override func perform(_ mint: Automation) throws -> Any? {
        var new = try newTerminal(mint)
        new.isTab = true
        return ScriptTerminal(number: try mint.open(new))
    }
}

@objc(MintTypeTextCommand)
final class TypeTextCommand: ScriptCommand {
    override func perform(_ mint: Automation) throws -> Any? {
        try mint.type(text(), in: terminal(), submits: argument("Submitting") ?? false)
        return nil
    }
}

@objc(MintPerformCommand)
final class PerformCommand: ScriptCommand {
    override func perform(_ mint: Automation) throws -> Any? {
        try mint.perform(text())
        return nil
    }
}
