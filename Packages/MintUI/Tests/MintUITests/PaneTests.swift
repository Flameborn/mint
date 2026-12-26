import AppKit
import MintCore
@testable import MintUI
import Testing

/// Panes with real shells, in a window that is never shown.
@MainActor
struct PaneTests {
    private func run(_ id: CommandID, _ live: LiveSession) {
        let commands = MintCommands()
        BuiltinCommands.register(in: commands)
        live.window.run(commands.command(id)!)
    }

    @Test func splittingMovingAndClosing() async throws {
        try await LiveSession.run { live in
            let window = live.window, first = window.active, width = first.terminal.columns, height = first.terminal.rows
            run("pane.left", live)
            #expect(live.said.last == "Only one pane" && first.terminal.accessibilityLabel() == "Terminal")

            run("pane.splitRight", live)
            let right = window.active
            #expect(window.panes.count == 2 && right !== first && live.said.last?.hasPrefix("Pane 2 of 2, ") == true)
            #expect(window.window?.firstResponder === right.terminal)
            #expect(first.terminal.columns < width / 2 + 1 && right.terminal.columns < width / 2 + 1 && right.terminal.rows >= height - 1)
            right.session.isActive = true
            try await live.wait("a prompt on the right") { right.session.isAtPromptForTests }

            run("pane.splitDown", live)
            let below = window.active
            #expect(below.terminal.rows < height / 2 + 1 && window.panes.count == 3)
            below.session.isActive = true
            try await live.wait("a prompt below") { below.session.isAtPromptForTests }
            run("pane.up", live)
            #expect(window.active === right)
            run("pane.left", live)
            #expect(window.active === first && live.said.last?.hasPrefix("Pane 1 of 3, ") == true)
            #expect(first.terminal.accessibilityLabel()?.hasPrefix("Terminal, pane 1 of 3, ") == true)
            run("pane.left", live)
            #expect(live.said.last == "No pane there" && window.active === first)
            run("pane.previous", live)
            #expect(window.active === below)
            run("pane.next", live)
            #expect(window.active === first)

            // The shell got the new size.
            let columns = first.terminal.columns
            run("pane.edgeRight", live)
            #expect(first.terminal.columns > columns && live.said.last == "\(first.terminal.columns) columns")
            first.session.isActive = true
            #expect(first.session.run("echo $COLUMNS wide") == nil)
            try await live.wait("the width") { live.said.contains("\(first.terminal.columns) wide") }
            run("pane.edgeUp", live)
            #expect(live.said.last == "Nothing to move there")

            // One at a time.
            run("pane.only", live)
            #expect(first.terminal.columns == width && right.terminal.isHidden && below.terminal.isHidden)
            run("pane.right", live)
            #expect(window.active === right && !right.terminal.isHidden && first.terminal.isHidden)
            run("pane.only", live)
            #expect(!first.terminal.isHidden && !below.terminal.isHidden)

            // By a click, and what a shell that ends leaves.
            window.window?.makeFirstResponder(below.terminal)
            #expect(window.active === below)
            #expect(below.session.run("exit") == nil)
            try await live.wait("the end of the pane") { window.panes.count == 2 }
            #expect(window.active === right && live.said.last?.hasPrefix("Closed, pane 2 of 2, ") == true)
            // One that ends elsewhere does not take the focus.
            #expect(first.session.run("exit") == nil)
            try await live.wait("the end of the first") { window.panes.count == 1 }
            #expect(window.active === right && right.terminal.columns == width && right.terminal.accessibilityLabel() == "Terminal")
        }
    }

    @Test func aRunningProgramIsAskedAbout() async throws {
        try await LiveSession.run { live in
            run("pane.splitRight", live)
            let pane = live.window.active
            pane.session.isActive = true
            try await live.wait("a prompt") { pane.session.isAtPromptForTests }
            #expect(pane.session.run("sleep 30") == nil)
            try await live.wait("sleep") { live.window.runningPrograms == ["sleep"] }
            live.window.window?.makeFirstResponder(live.window.panes[0].terminal)
            #expect(live.window.windowShouldClose(live.window.window!) == false)
            if let sheet = live.window.window?.attachedSheet { live.window.window?.endSheet(sheet) }
            #expect(live.window.panes.count == 2)
        }
    }

    @Test func resultsStayWithTheirPane() async throws {
        try await LiveSession.run { live in
            let window = live.window, first = window.active
            var seen: [TerminalPane] = []
            let run = window.inThisPane { (window: TerminalWindowController, _: Int) in seen.append(window.active) }
            window.split(isRow: true)
            run(1)
            #expect(seen.first === first && window.active === first)
            window.goToPane(.right)
            let gone = window.inThisPane { (window: TerminalWindowController, _: Int) in seen.append(window.active) }
            window.closePane()
            try await live.wait("one pane") { window.panes.count == 1 }
            gone(1)
            #expect(seen.count == 1)
        }
    }

    /// Each pane draws only in its own place, with the line around the active one left visible.
    @Test func panesDoNotPaintOverEachOther() async throws {
        try await LiveSession.run { live in
            let window = live.window
            window.split(isRow: true)
            window.split(isRow: false)
            // A shell that starts clears the lines below its prompt.
            try await live.wait("all prompts") { window.panes.allSatisfy { $0.session.reader.line.isMarked } }
            for pane in window.panes { pane.session.engine.process("\u{1b}[41m\u{1b}[2J") }
            window.goToPane(.left)
            for pane in window.panes { pane.terminal.redrawAll() }
            let view = window.window!.contentView!, image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: image)
            if let file = ProcessInfo.processInfo.environment["MINT_DRAW"] { try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file)) }
            let scale = Double(image.pixelsWide) / view.bounds.width
            func color(_ x: Double, _ y: Double) -> NSColor? { image.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB) }
            for pane in window.panes {
                let color = try #require(color(pane.terminal.frame.midX, pane.terminal.frame.midY))
                #expect(color.redComponent > color.blueComponent + 0.2, "\(color)")
            }
            let first = window.active.terminal.frame
            let line = try #require(color(first.maxX + 1, first.midY)), inside = try #require(color(first.midX, first.midY))
            #expect(abs(line.redComponent - inside.redComponent) + abs(line.blueComponent - inside.blueComponent) > 0.2, "\(line)")
        }
    }

    @Test func layoutsComeBack() async throws {
        try await LiveSession.run { live in
            let folder = live.home.appendingPathComponent("other")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var saved = PaneTree.pane(live.home.path)
            saved = .group(isRow: true, parts: [.init(saved, 0.7), .init(.group(isRow: false, parts: [.init(.pane(folder.path), 0.5), .init(.pane(""), 0.5)]), 0.3)])
            live.window.restore(saved)
            #expect(live.window.panes.count == 3 && live.window.active === live.window.panes[0])
            try await live.wait("the folders") { live.window.layout.panes.allSatisfy { !$0.isEmpty } }
            #expect(live.window.layout.panes.map { ($0 as NSString).lastPathComponent } == [live.home.lastPathComponent, "other", live.home.lastPathComponent])
            guard case .group(true, let parts) = live.window.layout else { return #expect(Bool(false)) }
            #expect(parts.map(\.share) == [0.7, 0.3])
        }
    }
}

private extension TerminalSession {
    /// `run` says what is in the way; an empty command changes nothing.
    var isAtPromptForTests: Bool { localFolder != nil && !engine.rows(0..<engine.totalRows).allSatisfy { $0.trimmedText.isEmpty } }
}
