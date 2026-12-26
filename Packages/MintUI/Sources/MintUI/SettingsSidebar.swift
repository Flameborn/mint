import AppKit
import SwiftUI

/// A category of the settings.
struct SettingsPage {
    let title: String
    let view: AnyView
}

@MainActor
@Observable
final class SettingsChoice {
    let pages: [SettingsPage]
    var index = 0

    init(pages: [SettingsPage]) {
        self.pages = pages
    }
}

/// The page chosen in the sidebar.
struct ChosenSettings: View {
    let choice: SettingsChoice

    var body: some View {
        let page = choice.pages[choice.index]
        page.view
            .id(choice.index)
            .environment(\.settingsTitle, page.title)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension EnvironmentValues {
    /// The title of the settings page that is shown, for its scroll area.
    @Entry var settingsTitle = ""
}

extension View {
    /// The form of a settings page. Its scroll area is named after the page, so VoiceOver does not
    /// say a bare "scroll area".
    func settingsForm() -> some View { modifier(SettingsFormStyle()) }
}

private struct SettingsFormStyle: ViewModifier {
    @Environment(\.settingsTitle) private var title

    func body(content: Content) -> some View {
        content.formStyle(.grouped).accessibilityLabel(title)
    }
}

/// Hosts SwiftUI without a group around it, which VoiceOver would have to enter first.
final class UngroupedHostingView<Content: View>: NSHostingView<Content> {
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityRole() -> NSAccessibility.Role? { nil }
}

final class UngroupedHostingController<Content: View>: NSViewController {
    private let rootView: Content

    init(rootView: Content) {
        self.rootView = rootView
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() { view = UngroupedHostingView(rootView: rootView) }
}

/// The categories: an AppKit table, because VoiceOver gives it the keyboard focus when it enters it,
/// so that Up and Down work at once. A SwiftUI list takes the focus only from a click or VO+Space.
final class SettingsSidebar: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let choice: SettingsChoice
    let table: NSTableView = SidebarTable()

    init(choice: SettingsChoice) {
        self.choice = choice
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let column = NSTableColumn(identifier: .init("category"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = 26
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.allowsEmptySelection = false
        // Opaque: on the translucent material of sidebars the contrast of text is not certain.
        table.backgroundColor = .textBackgroundColor
        table.focusRingType = .none
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Categories")
        table.setAccessibilityIdentifier("settings.categories")

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.backgroundColor = .textBackgroundColor
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        // The table speaks for itself; its scroll area would only be one more stop.
        scroll.setAccessibilityElement(false)
        view = scroll
        table.reloadData()
        table.selectRowIndexes([choice.index], byExtendingSelection: false)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { choice.pages.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? SidebarCell ?? SidebarCell(identifier: id)
        cell.textField?.stringValue = choice.pages[row].title
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { SidebarRow() }

    func tableView(_ tableView: NSTableView, typeSelectStringFor column: NSTableColumn?, row: Int) -> String? { choice.pages[row].title }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard choice.pages.indices.contains(table.selectedRow), choice.index != table.selectedRow else { return }
        choice.index = table.selectedRow
    }
}

private final class SidebarTable: NSTableView {
    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        // A table takes Escape for itself.
        if event.keyCode == 0x35 { window?.performClose(nil) } else { super.keyDown(with: event) }
    }
}

private final class SidebarCell: NSTableCellView {
    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        let text = NSTextField(labelWithString: "")
        text.lineBreakMode = .byTruncatingTail
        text.translatesAutoresizingMaskIntoConstraints = false
        addSubview(text)
        textField = text
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            text.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { textField?.textColor = backgroundStyle == .emphasized ? .textBackgroundColor : .labelColor }
    }
}

/// Draws the chosen category itself: white on the accent colour of macOS has too little contrast.
private final class SidebarRow: NSTableRowView {
    private static let fill = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.6, green: 0.78, blue: 1, alpha: 1) : NSColor(srgbRed: 0, green: 0.28, blue: 0.62, alpha: 1)
    }

    // Without this, accessibility reports the rows as disabled.
    override func isAccessibilityEnabled() -> Bool { true }

    /// The same while the focus is in the page.
    override var isEmphasized: Bool {
        get { true }
        set {}
    }

    override func drawSelection(in dirtyRect: NSRect) {
        Self.fill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }
}
