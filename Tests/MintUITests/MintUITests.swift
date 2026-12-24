import XCTest

final class MintUITests: XCTestCase {
    @MainActor private var app: XCUIApplication!

    @MainActor private func launch(shell: String = "/bin/zsh") -> XCUIElement {
        continueAfterFailure = false
        let app = XCUIApplication()
        self.app = app
        addTeardownBlock { @MainActor in app.terminate() }
        app.launchArguments = ["-MintUITest", shell, "-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        let terminal = app.textViews["terminal"]
        XCTAssertTrue(terminal.waitForExistence(timeout: 10))
        return terminal
    }

    @MainActor private func spoken(_ terminal: XCUIElement) -> [String] { (terminal.placeholderValue ?? "").components(separatedBy: "\n") }

    @MainActor private func waitForSpeech(_ terminal: XCUIElement, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if spoken(terminal).contains(where: { $0.contains(text) }) { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTFail("Never said \(text); said \(spoken(terminal))", file: file, line: line)
    }

    /// Fails on any audit issue of the window but these: SwiftUI's own pop-up buttons report "Action
    /// is missing" though VoiceOver opens them; and contrast is measured on the screen's pixels, so
    /// what another window covers or a scroll view cuts off fails without reason.
    @MainActor private func audit(_ window: XCUIElement) throws {
        try app.performAccessibilityAudit { issue in
            guard let element = issue.element else { return false }
            if issue.auditType == .action, element.elementType == .popUpButton || !element.isEnabled { return true }
            if issue.auditType == .contrast {
                func holds(_ s: any XCUIElementSnapshot) -> Bool {
                    (s.elementType == element.elementType && s.frame == element.frame) || s.children.contains(where: holds)
                }
                func cuts(_ s: any XCUIElementSnapshot) -> Bool {
                    (s.elementType == .scrollView && holds(s) && !s.frame.contains(element.frame)) || s.children.contains(where: cuts)
                }
                guard let root = try? window.snapshot() else {
                    print("AUDIT no snapshot of the window")
                    return false
                }
                if !holds(root) || cuts(root) { return true }
            }
            print("AUDIT \(issue.compactDescription) \(element.debugDescription.prefix(300))")
            return false
        }
    }

    @MainActor func testRunsCommandsAndReadsThem() throws {
        let terminal = launch()
        waitForSpeech(terminal, "percent")
        app.typeText("echo Hello; false\n")
        waitForSpeech(terminal, "Hello")
        waitForSpeech(terminal, "Exit status 1")
        XCTAssertTrue((terminal.value as? String ?? "").contains("\nHello\n"))
        app.typeKey("e", modifierFlags: .command)
        waitForSpeech(terminal, "Exit status 1, echo Hello")
        try audit(app.windows.firstMatch)
    }

    @MainActor func testFishSuggestionIsSpoken() throws {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/fish"))
        let terminal = launch(shell: "/opt/homebrew/bin/fish")
        waitForSpeech(terminal, "greater")
        app.typeText("echo unusual\n")
        waitForSpeech(terminal, "unusual")
        app.typeText("e")
        waitForSpeech(terminal, "echo unusual")
    }

    @MainActor func testReviewLayer() throws {
        let terminal = launch()
        waitForSpeech(terminal, "percent")
        app.typeText("echo first word\n")
        waitForSpeech(terminal, "first word")
        app.typeKey("r", modifierFlags: .command)
        waitForSpeech(terminal, "Review on")
        app.typeKey("u", modifierFlags: [])
        app.typeKey("l", modifierFlags: [])
        app.typeKey("k", modifierFlags: [])
        app.typeKey("k", modifierFlags: [])
        waitForSpeech(terminal, "w, o, r, d")
        app.typeKey(.escape, modifierFlags: [])
        waitForSpeech(terminal, "Review off")
        XCTAssertFalse((terminal.value as? String ?? "").contains("% ul"), "Review keys reached the shell")
    }

    @MainActor func testSettingsPassAccessibilityAudit() throws {
        _ = launch()
        app.typeKey(",", modifierFlags: .command)
        let window = app.windows["settings"]
        XCTAssertTrue(window.steppers["Rate"].waitForExistence(timeout: 5), app.debugDescription)
        for tab in ["Voice", "Reading", "Terminal", "Keys"] {
            let button = app.radioButtons[tab].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5), tab)
            button.click()
            try audit(window)
        }
    }

    @MainActor func testTabsOpenAndClose() throws {
        let terminal = launch()
        waitForSpeech(terminal, "percent")
        app.typeKey("t", modifierFlags: .command)
        XCTAssertTrue(app.tabGroups.firstMatch.waitForExistence(timeout: 5))
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(app.tabGroups.firstMatch.waitForNonExistence(timeout: 5))
    }
}
