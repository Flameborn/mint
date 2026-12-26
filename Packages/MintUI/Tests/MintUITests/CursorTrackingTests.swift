import Foundation
import MintCore
@testable import MintUI
import Testing

@MainActor
struct CursorTrackingTests {
    private func toggle(_ live: LiveSession, _ reviewing: Bool = false) throws {
        let chord = try #require(KeyChord(parsing: reviewing ? "O" : "Cmd+Option+R"))
        let commands = MintCommands()
        BuiltinCommands.register(in: commands)
        let command = try #require(commands.command(for: chord, reviewing: reviewing))
        #expect(command.id == "review.track")
        live.window.run(command)
        // The app does this for all windows when a setting changes.
        live.window.applySettings()
    }

    @Test func onItGoesAlongWithOutput() async throws {
        try await LiveSession.run { live in
            let session = live.session
            session.type("echo first; until [ -e go ]; do sleep 0.02; done; echo second")
            try await live.wait("the first line") { live.said.contains("first") }
            live.window.isReviewing = true
            _ = session.review.moveToTop()
            #expect(session.review.position.row == 0 && session.review.isPlaced)
            try Data().write(to: live.home.appendingPathComponent("go"))
            try await live.wait("the second line") { live.said.contains("second") }
            #expect(!session.review.isPlaced && session.review.position == session.engine.cursor)
        }
    }

    @Test func offItStaysWhereItWasPut() async throws {
        try await LiveSession.run { live in
            let session = live.session
            try toggle(live)
            #expect(live.said.last == "Cursor tracking off" && !live.window.settingsValue.tracksCursor)
            session.type("echo first")
            try await live.wait("the first line") { live.said.contains("first") }
            _ = session.review.moveToTop()
            let line = session.review.plainLine
            // Typing and output both leave it, and so does the end of the review layer.
            session.type("echo second")
            try await live.wait("the second line") { live.said.contains("second") }
            #expect(session.review.isPlaced)
            #expect(session.review.position.row == 0)
            #expect(session.review.plainLine == line)
            try toggle(live, true)
            #expect(live.said.last?.hasPrefix("Cursor tracking on") == true)
            #expect(!session.review.isPlaced && session.review.position == session.engine.cursor)
        }
    }

    @Test func aSelectionIsNotBrokenOff() async throws {
        try await LiveSession.run { live in
            let session = live.session
            session.type("echo first; until [ -e go ]; do sleep 0.02; done; echo second")
            try await live.wait("the first line") { live.said.contains("first") }
            _ = session.review.moveToTop()
            session.review.startSelection()
            try Data().write(to: live.home.appendingPathComponent("go"))
            try await live.wait("the second line") { live.said.contains("second") }
            #expect(session.review.isPlaced && session.review.position.row == 0)
        }
    }

    /// The oldest lines go, so the cursor's row keeps its number.
    @Test func itGoesAlongWhenTheScrollbackIsFull() async throws {
        var s = MintSettings()
        s.scrollbackLines = 0
        try await LiveSession.run(s) { live in
            let session = live.session
            session.type("seq 100; echo first; until [ -e go ]; do sleep 0.02; done; echo second; until [ -e on ]; do sleep 0.02; done")
            try await live.wait("the first line") { live.said.contains("first") }
            let row = session.engine.cursor.row
            _ = session.review.moveLine(-1)
            #expect(session.review.plainLine == "first")
            try Data().write(to: live.home.appendingPathComponent("go"))
            try await live.wait("the second line") { live.said.contains("second") }
            #expect(session.engine.cursor.row == row && !session.review.isPlaced)
        }
    }
}
