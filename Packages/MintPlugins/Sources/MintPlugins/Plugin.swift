import Foundation
import Synchronization

/// A loaded plugin: its Lua state and what it registered, so that turning it off takes all of it away.
///
/// Every Mint function a plugin calls arrives in `handle` on the plugin's own queue. Work for the main
/// actor waits there without holding the queue (`APIResult.wait`).
final class Plugin: Sendable {
    let manifest: PluginManifest
    private let folder: URL
    private let granted: Set<PluginPermission>
    private let host: WeakHost
    private let onLog: @Sendable (String) -> Void
    private let store: PluginStore
    private let session: URLSession
    private let runtime: LuaRuntime
    /// "reader", "line", "start" and "finish", as far as the plugin asked for them.
    private let listens = Mutex<Set<String>>([])
    private let commands = Mutex<[String]>([])
    /// Readers that did not answer in time, one after the other.
    private let late = Mutex(0)

    /// The host lives on the main actor and is only used there.
    private final class WeakHost: @unchecked Sendable {
        weak var value: (any PluginHost)?
        init(_ value: (any PluginHost)?) { self.value = value }
    }

    /// What the runtime calls; it exists before the plugin does.
    private final class Target: @unchecked Sendable { weak var plugin: Plugin? }

    private static let functions = ["info", "log", "module", "command", "listen", "front", "terminal", "say", "sound", "ask", "confirm", "choose",
                                    "clipboard", "copy", "notify", "sleep", "shell", "http", "storeGet", "storeSet", "jsonEncode", "jsonDecode"]

    init(manifest: PluginManifest, folder: URL, granted: Set<PluginPermission>, host: (any PluginHost)?, dataFolder: URL,
         session: URLSessionConfiguration = .ephemeral, log: @escaping @Sendable (String) -> Void) throws {
        self.manifest = manifest
        self.folder = folder
        self.granted = granted
        self.host = WeakHost(host)
        onLog = log
        store = PluginStore(file: dataFolder.appendingPathComponent(manifest.id + ".json"))
        self.session = URLSession(configuration: session)
        let target = Target()
        let info = LuaValue.record(["id": .string(manifest.id), "name": .string(manifest.name), "version": .string(manifest.version)])
        runtime = try LuaRuntime(name: manifest.name, folder: folder, functions: Self.functions, log: log) { name, args in
            // The prelude asks for it while it loads.
            if name == "info" { return .values([info]) }
            return target.plugin?.handle(name, args) ?? .failure("the plugin was turned off")
        }
        target.plugin = self
    }

    /// Runs the plugin's main file.
    func start() async throws { try await runtime.run(file: folder.appendingPathComponent(manifest.entry)) }

    /// Takes away what the plugin registered and closes its Lua state.
    @MainActor func stop() {
        host.value?.unregister(commands.withLock { $0 })
        listens.withLock { $0 = [] }
        session.invalidateAndCancel()
        runtime.close()
        host.value?.listeningChanged()
    }

    func listens(to event: String) -> Bool { listens.withLock { $0.contains(event) } }

    // MARK: From Mint to the plugin

    /// nil: did not answer in time. Else what each line becomes; nil in it is silence.
    func read(_ lines: [PluginLine], timeout: TimeInterval) -> [String?]? {
        let values = LuaValue.array(lines.map {
            .record(["text": .string($0.text), "kind": .string($0.kind), "command": $0.command.map(LuaValue.string) ?? .nil, "program": .string($0.program)].filter { !$0.value.isNil })
        })
        guard let answer = runtime.callNow(runtime.reader, [values], timeout: timeout) else {
            late.withLock { $0 += 1 }
            return nil
        }
        late.withLock { $0 = 0 }
        switch answer {
        case .failure(let error):
            report(error, while: "reading a line")
            return lines.map(\.text)
        case .success(let values):
            if values.count > 1, let problem = values[1].string { report(PluginError(message: problem), while: "reading a line") }
            let results = values.first?.list ?? []
            return lines.enumerated().map { index, line in
                guard results.indices.contains(index) else { return line.text }
                return results[index].bool == false ? nil : results[index].string ?? line.text
            }
        }
    }

    /// It keeps the speech waiting: three times in a row are enough.
    var isTooSlow: Bool { late.withLock { $0 >= 3 } }

    func send(_ event: PluginEvent, terminal: Int) {
        guard listens(to: event.name) else { return }
        run(runtime.eventRunner, [.string(event.name), .number(Double(terminal)), .array(event.items)], doing: "handling \(event.name)")
    }

    private func run(_ function: Int32, _ arguments: [LuaValue], doing: String) {
        Task {
            do { _ = try await runtime.call(function, arguments) } catch { report(error, while: doing) }
        }
    }

    /// The last error said, which is not said again and again for every line.
    private let lastProblem = Mutex("")

    /// An error of the plugin's code: in its log, and said.
    private func report(_ error: any Error, while doing: String) {
        guard !runtime.isStopped else { return }
        let text = (error as? PluginError)?.message ?? error.localizedDescription
        onLog("Error \(doing): \(text)")
        let first = text.split(separator: "\n").first.map(String.init) ?? text
        guard lastProblem.withLock({ defer { $0 = first }; return $0 != first }) else { return }
        Task { @MainActor in host.value?.say("Plugin \(manifest.name), error: \(first)", interrupting: false) }
    }

    // MARK: From the plugin to Mint

    /// On the main actor, with the host.
    private func onMain(_ work: @escaping @MainActor @Sendable (any PluginHost) async -> APIResult) -> APIResult {
        .wait { @MainActor [host, runtime] in
            // Turned off meanwhile: nothing it wanted happens any more.
            guard !runtime.isStopped else { return .failure("the plugin was turned off") }
            guard let host = host.value else { return .failure("Mint has no window for this") }
            return await work(host)
        }
    }

    private func handle(_ name: String, _ a: [LuaValue]) -> APIResult {
        let first = a.first ?? .nil, second = a.count > 1 ? a[1] : .nil, plugin = manifest.name
        do {
            switch name {
            case "log":
                onLog(first.string ?? "")
                return .values([])
            case "module": return module(first.string ?? "")
            case "jsonEncode": return .values([.string(try PluginJSON.encode(first))])
            case "jsonDecode":
                guard let data = first.data else { return .failure("mint.json.decode needs text") }
                return .values([try PluginJSON.decode(data)])
            case "storeGet": return .values([store.get(first.string ?? "")])
            case "storeSet":
                guard let key = first.string, !key.isEmpty else { return .failure("mint.store.set needs a name") }
                try store.set(key, second)
                return .values([])
            case "listen":
                listens.withLock { _ = $0.insert(first.string ?? "") }
                Task { @MainActor [host] in host.value?.listeningChanged() }
                return .values([])
            case "command": return command(first)
            case "sleep":
                guard let seconds = first.number, seconds >= 0, seconds.isFinite else { return .failure("mint.sleep needs a number of seconds") }
                return .wait {
                    try? await Task.sleep(for: .seconds(min(seconds, 86400)))
                    return .values([])
                }
            case "shell": return shell(first, second)
            case "http": return http(first)
            case "front":
                return onMain { host in host.frontTerminal.map { .values([.number(Double($0))]) } ?? .failure("no terminal is open") }
            case "terminal":
                guard let id = first.number.map(Int.init), let function = second.string else { return .failure("not a terminal") }
                return terminal(id, function, a.count > 2 ? a[2] : .nil, a.count > 3 ? a[3] : .nil)
            case "say":
                guard let text = first.string else { return .failure("mint.say needs text") }
                // Said in order with what the plugin does next, but without waiting, so that it works everywhere.
                Task { @MainActor [host] in host.value?.say(text, interrupting: second["interrupt"].bool == true) }
                return .values([])
            case "sound":
                guard let sound = first.string else { return .failure("mint.sound needs the name of a sound") }
                Task { @MainActor [host] in host.value?.play(sound: sound) }
                return .values([])
            case "notify":
                guard let text = first.string else { return .failure("mint.notify needs text") }
                Task { @MainActor [host] in host.value?.notify(plugin, text) }
                return .values([])
            case "clipboard": return onMain { .values([$0.clipboardText.map(LuaValue.string) ?? .nil]) }
            case "copy":
                guard let text = first.string else { return .failure("mint.copy needs text") }
                return onMain {
                    $0.clipboardText = text
                    return .values([])
                }
            case "ask":
                return onMain { host in
                    let answer = await host.ask(.text(plugin: plugin, message: first.string ?? "", text: second.string ?? ""), terminal: host.frontTerminal)
                    if case .text(let text) = answer { return .values([.string(text)]) }
                    return .values([.nil])
                }
            case "confirm":
                return onMain { host in
                    .values([.bool(await host.ask(.confirm(plugin: plugin, message: first.string ?? "", button: second.string ?? "OK"), terminal: host.frontTerminal) == .confirmed)])
                }
            case "choose":
                let options = second.list.compactMap(\.string)
                guard !options.isEmpty else { return .failure("mint.choose needs a list of options") }
                return onMain { host in
                    let answer = await host.ask(.choose(plugin: plugin, message: first.string ?? "", options: options), terminal: host.frontTerminal)
                    if case .chosen(let index) = answer { return .values([.number(Double(index + 1))]) }
                    return .values([.nil])
                }
            default: return .failure("mint has no \(name)")
            }
        } catch {
            return .failure((error as? PluginError)?.message ?? error.localizedDescription)
        }
    }

    private func terminal(_ id: Int, _ function: String, _ argument: LuaValue, _ options: LuaValue) -> APIResult {
        let types = ["type", "run", "answer"].contains(function)
        if types {
            guard granted.contains(.type) else { return needs(.type, "terminal:\(function)") }
            guard argument.string != nil else { return .failure("terminal:\(function) needs text") }
        }
        let plugin = manifest.id, text = argument.string ?? "", waits = options["wait"].bool == true
        return onMain { host in
            guard let terminal = host.terminal(id) else { return .failure("the terminal is closed") }
            func done(_ problem: String?) -> APIResult { .values(problem.map { [.nil, .string($0)] } ?? [.bool(true)]) }
            func list(_ lines: [String]) -> APIResult { .values([.array(lines.map(LuaValue.string))]) }
            switch function {
            case "info":
                let info = terminal.pluginInfo
                return .values([.record(["folder": info.folder.map(LuaValue.string) ?? .nil, "title": .string(info.title), "program": .string(info.program),
                                         "command": info.command.map(LuaValue.string) ?? .nil, "server": .bool(info.isOnServer)].filter { !$0.value.isNil })])
            case "screen": return list(terminal.pluginScreen)
            case "output": return list(terminal.pluginOutput)
            case "line": return .values([.string(terminal.pluginLine)])
            case "input": return .values([.string(terminal.pluginInput)])
            case "history": return .values([.array(terminal.pluginHistory.map(\.lua))])
            case "type": return done(terminal.pluginType(text))
            case "answer": return done(terminal.pluginAnswer(text))
            case "run" where waits:
                return await withCheckedContinuation { continuation in
                    let problem = terminal.pluginRun(text, by: plugin) { run in
                        continuation.resume(returning: run.map { .values([$0.lua]) } ?? done("The command did not start, or the terminal was closed"))
                    }
                    if let problem { continuation.resume(returning: done(problem)) }
                }
            case "run": return done(terminal.pluginRun(text, by: plugin, ended: nil))
            default: return .failure("terminals have no \(function)")
            }
        }
    }

    private func needs(_ permission: PluginPermission, _ function: String) -> APIResult {
        .failure("\(function) needs the \(permission.rawValue) permission (\"permissions\": [\"\(permission.rawValue)\"] in plugin.json)")
    }

    private func command(_ spec: LuaValue) -> APIResult {
        guard let id = spec["id"].string, id.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil else {
            return .failure("mint.command needs an id of letters, digits, dots, dashes and underscores")
        }
        guard let title = spec["title"].string, !title.isEmpty, let run = spec["run"].function else { return .failure("mint.command needs a title and run, a function") }
        let full = "plugin.\(manifest.id).\(id)", keys = spec["keys"].list.compactMap(\.string), review = spec["review"].list.compactMap(\.string)
        let isNew = commands.withLock { all in
            defer { if !all.contains(full) { all.append(full) } }
            return !all.contains(full)
        }
        guard isNew else { return .failure("the plugin has a command \(id) already") }
        return onMain { [weak self] host in
            let refused = host.register(PluginCommand(id: full, title: title, keys: keys, reviewKeys: review) { terminal in
                self?.run(run, [.number(Double(terminal))], doing: "running \(title)")
            })
            for key in refused { self?.onLog("The key \(key) is not free, so \(title) does not have it") }
            return .values([])
        }
    }

    /// A .lua file of the plugin, for require.
    private func module(_ name: String) -> APIResult {
        guard name.range(of: #"^[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)*$"#, options: .regularExpression) != nil else { return .failure("\"\(name)\" is not a module's name") }
        let path = name.replacingOccurrences(of: ".", with: "/") + ".lua"
        let file = folder.appendingPathComponent(path).resolvingSymlinksInPath()
        // Links must not lead out of the plugin's folder.
        guard file.path.hasPrefix(folder.resolvingSymlinksInPath().path + "/"), let text = try? String(contentsOf: file, encoding: .utf8) else {
            return .failure("the plugin has no file \(path)")
        }
        return .values([.string(text), .string("@" + path)])
    }

    // MARK: Shell and network

    private func shell(_ command: LuaValue, _ options: LuaValue) -> APIResult {
        guard granted.contains(.shell) else { return needs(.shell, "mint.shell") }
        guard let command = command.string, !command.isEmpty else { return .failure("mint.shell needs a command") }
        let given = options["folder"].string, input = options["input"].data
        return .wait { [host] in
            var folder = given
            // Where the user is.
            if folder == nil { folder = await MainActor.run { host.value.flatMap { host in host.frontTerminal.flatMap(host.terminal)?.pluginInfo.folder } } }
            let directory = folder
            return await withCheckedContinuation { continuation in
                DispatchQueue.global().async { continuation.resume(returning: Self.runShell(command, in: directory, input: input)) }
            }
        }
    }

    private static func runShell(_ command: String, in folder: String?, input: Data?) -> APIResult {
        let process = Process(), output = Pipe(), stdin = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        if let folder { process.currentDirectoryURL = URL(fileURLWithPath: folder) }
        // Apps start without the folders of Homebrew.
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = (environment["PATH"].map { $0 + ":" } ?? "") + "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        process.environment = environment
        process.standardOutput = output
        process.standardError = output
        process.standardInput = input == nil ? FileHandle.nullDevice : stdin
        do { try process.run() } catch { return .failure("the command could not start: \(error.localizedDescription)") }
        if let input {
            Thread.detachNewThread {
                // A command that does not read its input must not end Mint.
                _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                try? stdin.fileHandleForWriting.write(contentsOf: input)
                try? stdin.fileHandleForWriting.close()
            }
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return .values([.record(["status": .number(Double(process.terminationStatus)), "output": String(data: data, encoding: .utf8).map(LuaValue.string) ?? .bytes(data)])])
    }

    private func http(_ spec: LuaValue) -> APIResult {
        guard granted.contains(.network) else { return needs(.network, "mint.http") }
        guard let address = spec["url"].string ?? spec.string, let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            return .failure("mint.http needs an http or https url")
        }
        var request = URLRequest(url: url)
        request.httpMethod = spec["method"].string?.uppercased() ?? "GET"
        for (name, value) in spec["headers"].fields { if let text = value.string { request.setValue(text, forHTTPHeaderField: name) } }
        request.httpBody = spec["body"].data
        request.timeoutInterval = spec["timeout"].number ?? 60
        return .wait { [session, request] in
            do {
                let (data, response) = try await session.data(for: request)
                let http = response as? HTTPURLResponse
                var headers: [String: LuaValue] = [:]
                for (name, value) in http?.allHeaderFields ?? [:] {
                    if let name = name as? String, let value = value as? String { headers[name.lowercased()] = .string(value) }
                }
                return .values([.record(["status": .number(Double(http?.statusCode ?? 0)), "headers": .record(headers),
                                         "body": String(data: data, encoding: .utf8).map(LuaValue.string) ?? .bytes(data)])])
            } catch {
                return .failure(error.localizedDescription)
            }
        }
    }
}
