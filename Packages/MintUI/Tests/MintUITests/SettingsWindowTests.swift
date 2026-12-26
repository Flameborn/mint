import AppKit
import ApplicationServices
import MintCore
import MintSpeech
@testable import MintUI
import Testing

/// What VoiceOver finds in the settings, asked of this process as another app would ask: SwiftUI
/// makes its elements only for such a question.
@MainActor
struct SettingsWindowTests {
    private struct Element {
        var role: String, name: String, children: [Element]

        init(_ element: AXUIElement, depth: Int = 0) {
            func ask(_ attribute: String) -> CFTypeRef? {
                var value: CFTypeRef?
                return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
            }
            role = ask(kAXRoleAttribute) as? String ?? ""
            name = [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute].compactMap { ask($0) as? String }.first { !$0.isEmpty } ?? ""
            children = depth < 20 ? (ask(kAXChildrenAttribute) as? [AXUIElement] ?? []).map { Element($0, depth: depth + 1) } : []
        }

        var all: [Element] { [self] + children.flatMap(\.all) }
    }

    private func withSettings(_ body: @MainActor (SettingsWindowController, NSWindow, SettingsStore) async throws -> Void) async throws {
        let suite = "mint-settings-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        let settings = SettingsStore(defaults: defaults)
        let controller = SettingsWindowController(settings: settings, commands: MintCommands()), window = try #require(controller.window)
        defer { window.close() }
        // In the list of windows, but not to be seen.
        window.alphaValue = 0
        window.orderBack(nil)
        try await body(controller, window, settings)
    }

    /// The window once the page is there: `isReady` looks at the elements right in the window.
    private func elements(_ window: NSWindow, until isReady: ([Element]) -> Bool) async throws -> [Element] {
        var found: [Element] = []
        for _ in 0..<50 {
            var windows: CFTypeRef?
            AXUIElementCopyAttributeValue(AXUIElementCreateApplication(getpid()), kAXWindowsAttribute as CFString, &windows)
            // Other tests may have windows of their own.
            found = (windows as? [AXUIElement] ?? []).map { Element($0) }.first { $0.name == window.title }?.children ?? []
            if isReady(found) { return found }
            try await Task.sleep(for: .milliseconds(100))
        }
        Issue.record("Not found in \(found)")
        return found
    }

    @Test func thePageIsRightInTheWindowUnderItsName() async throws {
        try await withSettings { controller, window, _ in
            let table = controller.sidebar.table
            #expect(window.initialFirstResponder === table && table.accessibilityLabel() == "Categories")
            for (row, title) in ["Voice", "Reading"].enumerated() {
                table.selectRowIndexes([row], byExtendingSelection: false)
                let page = try await elements(window) { $0.contains { $0.role == "AXScrollArea" && $0.name == title } }
                #expect(page.contains { $0.role == "AXTable" && $0.name == "Categories" })
                #expect(!page.contains { ["AXGroup", "AXSplitGroup", "AXTabGroup"].contains($0.role) })
            }
        }
    }

    @Test func anAddedLanguageIsOneGroup() async throws {
        try await withSettings { _, window, settings in
            let language = try #require(SystemVoice.detectableLanguages().first)
            settings.value.languageVoices = [LanguageVoice(language: language.code, like: settings.value.voice)]
            let page = try await elements(window) { $0.flatMap(\.all).contains { $0.name.hasPrefix("Remove ") } }
            let form = try #require(page.first { $0.role == "AXScrollArea" })
            let heading = try #require(form.children.firstIndex { $0.role == "AXHeading" && $0.name == language.name })
            let group = form.children[heading + 1]
            #expect(group.role == "AXGroup" && !group.children.contains { $0.role == "AXGroup" })
            #expect(group.children.filter { $0.role == "AXIncrementor" }.map(\.name) == ["Rate", "Pitch", "Volume"])
            #expect(group.children.last?.name == "Remove \(language.name)")
        }
    }
}
