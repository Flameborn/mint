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

    @MainActor private func waitForText(_ terminal: XCUIElement, _ text: String) {
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if (terminal.value as? String ?? "").contains(text) { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTFail("Never showed \(text): \(terminal.value ?? "")")
    }

    /// A category in the sidebar of the settings.
    @MainActor private func category(_ title: String, in window: XCUIElement) -> XCUIElement {
        window.tables["Categories"].staticTexts[title].firstMatch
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

    @MainActor func testCompletionList() throws {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/fish"))
        let terminal = launch(shell: "/opt/homebrew/bin/fish")
        waitForSpeech(terminal, "greater")
        app.typeText("git sta\t")
        waitForSpeech(terminal, "git stash, Stash away changes, 1 of 2")
        app.typeKey(.downArrow, modifierFlags: [])
        waitForSpeech(terminal, "git status, Show the working tree status, 2 of 2")
        app.typeKey(.escape, modifierFlags: [])
        waitForSpeech(terminal, "Closed")
        waitForText(terminal, "> git sta\n")
        app.typeText("\t")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        app.typeKey(.downArrow, modifierFlags: [])
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        app.typeKey(.return, modifierFlags: [])
        // Taken, not run.
        waitForText(terminal, "> git status")
        XCTAssertFalse((terminal.value as? String ?? "").contains("fatal"))
        XCTAssertEqual(spoken(terminal).last, "git status")
    }

    @MainActor func testStatusInThePromptIsNotRepeated() throws {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/fish"))
        let terminal = launch(shell: "/opt/homebrew/bin/fish")
        waitForSpeech(terminal, "greater")
        app.typeText("false\n")
        waitForSpeech(terminal, "left bracket 1 right bracket")
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertFalse(spoken(terminal).contains { $0.hasPrefix("Exit status") }, "\(spoken(terminal))")
    }

    @MainActor func testReviewLayer() throws {
        let terminal = launch()
        waitForSpeech(terminal, "percent")
        app.typeText("echo first word\n")
        waitForSpeech(terminal, "first word")
        app.typeKey("r", modifierFlags: .command)
        waitForSpeech(terminal, "Review on")
        app.typeKey(.home, modifierFlags: .control)
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.home, modifierFlags: [])
        app.typeKey(.leftArrow, modifierFlags: [])
        waitForSpeech(terminal, "Start, f")
        // Letters without a review command do nothing, not even in the shell.
        app.typeText("ul")
        app.typeKey(.escape, modifierFlags: [])
        waitForSpeech(terminal, "Review off")
        XCTAssertFalse((terminal.value as? String ?? "").contains("% ul"), "Review keys reached the shell")
    }

    @MainActor func testPasswordsSayStar() throws {
        let terminal = launch()
        waitForSpeech(terminal, "percent")
        // No digits, slashes or dots: the test runner types them on the numeric keypad, which reviews.
        app.typeText("stty -echo; read x; stty echo; echo done; false\n")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        app.typeText("xy\n")
        waitForSpeech(terminal, "done")
        waitForSpeech(terminal, "Exit status 1")
        XCTAssertEqual(spoken(terminal).filter { $0 == "star" }.count, 2, "\(spoken(terminal))")
    }

    @MainActor func testShellPopUp() throws {
        _ = launch()
        app.typeKey(",", modifierFlags: .command)
        let window = app.windows["settings"]
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        category("Terminal", in: window).click()
        let popUp = window.popUpButtons.matching(NSPredicate(format: "value BEGINSWITH 'Login shell'")).firstMatch
        XCTAssertTrue(popUp.waitForExistence(timeout: 5))
        popUp.click()
        XCTAssertTrue(app.menuItems["/bin/zsh"].waitForExistence(timeout: 5))
        app.menuItems["Custom"].click()
        XCTAssertTrue(window.textFields["Path of the shell"].waitForExistence(timeout: 5), window.debugDescription)
    }

    @MainActor func testListsOfLinksAndCommands() throws {
        let terminal = launch()
        waitForSpeech(terminal, "percent")
        app.typeText("echo mailto:me\n")
        waitForSpeech(terminal, "mailto")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        app.typeKey("l", modifierFlags: [.command, .shift])
        let list = app.windows["list"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        XCTAssertTrue(list.tables["Links"].staticTexts["mailto:me"].firstMatch.exists, list.debugDescription)
        try audit(list)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(list.waitForNonExistence(timeout: 5))
        // Symbols that the keyboard layout has on Option are typed, not sent as Alt.
        app.typeText("echo a@b\n")
        waitForText(terminal, "\na@b\n")
        // The palette runs a command by its name.
        app.typeKey("p", modifierFlags: [.command, .shift])
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        app.typeText("exit status\n")
        waitForSpeech(terminal, "Exit status 0, echo")
    }

    /// The menu of the action key on a folder that ls printed; its first item goes there.
    @MainActor func testActionMenu() throws {
        let terminal = launch()
        waitForSpeech(terminal, "percent")
        app.typeText("mkdir docs\n")
        app.typeText("ls\n")
        waitForSpeech(terminal, "docs")
        app.typeKey("r", modifierFlags: .command)
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: .shift)
        let item = app.menuItems["Go There"]
        XCTAssertTrue(item.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.menuItems["Show in the Finder"].exists && app.menuItems["Copy the Path"].exists)
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.enter, modifierFlags: [])
        waitForSpeech(terminal, "Going to docs")
    }

    @MainActor func testTriggerSettings() throws {
        _ = launch()
        app.typeKey(",", modifierFlags: .command)
        let window = app.windows["settings"]
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        category("Triggers", in: window).click()
        window.buttons["Add Trigger"].click()
        XCTAssertTrue(window.textFields["Text or pattern"].waitForExistence(timeout: 5), window.debugDescription)
        try audit(window)
        window.buttons["Remove Trigger"].click()
        XCTAssertTrue(window.textFields["Text or pattern"].waitForNonExistence(timeout: 5))
    }

    @MainActor func testSettingsPassAccessibilityAudit() throws {
        _ = launch()
        app.typeKey(",", modifierFlags: .command)
        let window = app.windows["settings"]
        XCTAssertTrue(window.steppers["Rate"].waitForExistence(timeout: 5), app.debugDescription)
        for tab in ["Voice", "Reading", "Words", "Sounds", "Triggers", "Programs", "Editor", "Look", "Terminal", "Keys"] {
            let category = category(tab, in: window)
            XCTAssertTrue(category.waitForExistence(timeout: 5), tab)
            category.click()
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

    @MainActor func testPanes() throws {
        let terminal = launch()
        waitForSpeech(terminal, "percent")
        app.typeKey("d", modifierFlags: .command)
        // Two terminals from here on, so each is asked for by its place.
        let left = app.textViews.matching(NSPredicate(format: "label CONTAINS 'pane 1 of 2'")).firstMatch
        let right = app.textViews.matching(NSPredicate(format: "label CONTAINS 'pane 2 of 2'")).firstMatch
        XCTAssertTrue(left.waitForExistence(timeout: 5) && right.exists)
        waitForSpeech(left, "Pane 2 of 2")
        XCTAssertGreaterThan(right.frame.minX, left.frame.maxX)
        waitForText(right, "%")
        app.typeText("echo Over here\n")
        waitForText(right, "\nOver here\n")
        app.typeKey(.leftArrow, modifierFlags: [.command, .control])
        waitForSpeech(left, "Pane 1 of 2")
        app.typeText("echo Back again\n")
        waitForText(left, "\nBack again\n")
        XCTAssertFalse((right.value as? String ?? "").contains("Back again"))
        try audit(app.windows.firstMatch)
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(left.waitForNonExistence(timeout: 5))
        waitForText(app.textViews["terminal"], "Over here")
    }
}
