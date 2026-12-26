import AppKit
import Foundation
import MintCore
@testable import MintUI
import Testing

/// What VoiceOver finds in the settings window.
@MainActor struct SettingsTests {
    /// A named group is one more to go into before the controls, so names belong to the controls.
    @Test func controlsHaveTheNamesAndGroupsHaveNone() async throws {
        let suite = "SettingsTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // SwiftUI makes its elements only once an assistive app says that it is there, as VoiceOver does.
        let announce = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        try #require(NSApplication.shared.responds(to: announce))
        _ = NSApplication.shared.perform(announce, with: true, with: "AXEnhancedUserInterface")
        let controller = SettingsWindowController(settings: SettingsStore(defaults: defaults), commands: MintCommands())
        let window = try #require(controller.window)
        window.orderFront(nil)
        defer { window.close() }
        let tabs = try #require(window.contentViewController as? NSTabViewController)
        for (index, tab) in tabs.tabViewItems.enumerated() {
            tabs.selectedTabViewItemIndex = index
            var found: [(role: String, label: String)] = []
            for _ in 0..<50 where found.count < 4 {
                try await Task.sleep(for: .milliseconds(100))
                found = elements(in: tabs.tabView)
            }
            #expect(found.count >= 4, "\(tab.label) is empty")
            #expect(found.filter { $0.role == "AXGroup" && !$0.label.isEmpty }.map(\.label) == [], "\(tab.label)")
            if tab.label == "Sounds" {
                for event in FeedbackEvent.allCases {
                    #expect(found.contains { $0 == ("AXPopUpButton", "\(event.title), sound") }, "\(found)")
                    #expect(found.contains { $0 == ("AXTextField", "\(event.title), words") }, "\(found)")
                }
            }
        }
    }

    private func elements(in element: Any) -> [(role: String, label: String)] {
        guard let object = element as? NSObject else { return [] }
        // SwiftUI's elements answer the methods without conforming to the protocol.
        func get(_ name: String) -> Any? {
            let selector = NSSelectorFromString(name)
            return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
        }
        let children = get("accessibilityChildren") as? [Any] ?? []
        return [(get("accessibilityRole") as? String ?? "", get("accessibilityLabel") as? String ?? "")] + children.flatMap(elements)
    }
}
