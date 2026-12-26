import AppKit

/// A window with a list, a field that filters it, and buttons for what can be done with the chosen
/// row: links, commands, everything Mint can do. Return does the first of these, Escape closes.
@MainActor
final class ListPanel: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSWindowDelegate {
    struct Action {
        var title: String
        /// Gets the row's number in the list as it was given.
        var run: (Int) -> Void
    }

    private let rows: [String]
    private var shown: [Int]
    private let actions: [Action]
    private var onCancel: (() -> Void)?
    private let table = PanelTable()
    private let field = NSSearchField()
    /// Panels stay alive while they are open.
    private static var open: Set<ListPanel> = []

    /// `filterFirst` puts the focus in the field, for long lists one searches in.
    static func show(_ title: String, _ rows: [String], over parent: NSWindow?, filterFirst: Bool = false, onCancel: (() -> Void)? = nil, actions: [Action]) {
        let panel = ListPanel(title, rows, actions)
        panel.onCancel = onCancel
        open.insert(panel)
        if let parent, let window = panel.window {
            window.setFrameOrigin(NSPoint(x: parent.frame.midX - window.frame.width / 2, y: parent.frame.midY - window.frame.height / 2))
        }
        panel.showWindow(nil)
        panel.window?.makeFirstResponder(filterFirst ? panel.field : panel.table)
    }

    private init(_ title: String, _ rows: [String], _ actions: [Action]) {
        self.rows = rows
        self.actions = actions
        shown = Array(rows.indices)
        let window = PanelWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 400), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = title
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setAccessibilityIdentifier("list")

        let column = NSTableColumn(identifier: .init("text"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel(title)
        table.target = self
        table.doubleAction = #selector(runFirst)
        table.onReturn = { [weak self] in self?.runFirst() }
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        field.placeholderString = "Filter"
        field.setAccessibilityLabel("Filter")
        field.delegate = self

        let buttons = NSStackView(views: actions.enumerated().map { index, action in
            let button = NSButton(title: action.title, target: self, action: #selector(runButton(_:)))
            button.tag = index
            return button
        })
        let stack = NSStackView(views: [field, scroll, buttons])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        window.contentView = stack
        NSLayoutConstraint.activate([
            field.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24),
        ])
        table.reloadData()
        select(0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func select(_ row: Int) {
        guard shown.indices.contains(row) else { return }
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    @objc private func runButton(_ button: NSButton) { run(button.tag) }
    @objc private func runFirst() { run(0) }

    private func run(_ action: Int) {
        guard shown.indices.contains(table.selectedRow) else { return NSSound.beep() }
        let row = shown[table.selectedRow]
        onCancel = nil
        // The action works on the terminal, which has to be in front again.
        close()
        actions[action].run(row)
    }

    func windowWillClose(_ notification: Notification) {
        Self.open.remove(self)
        onCancel?()
        onCancel = nil
    }

    // MARK: Filtering

    func controlTextDidChange(_ notification: Notification) {
        let words = field.stringValue.split(separator: " ")
        shown = rows.indices.filter { i in words.allSatisfy { rows[i].localizedCaseInsensitiveContains($0) } }
        table.reloadData()
        select(0)
        NSAccessibility.post(element: table, notification: .rowCountChanged)
    }

    /// Up, Down and Return in the field work on the list.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)): window?.makeFirstResponder(table)
        case #selector(NSResponder.insertNewline(_:)): runFirst()
        case #selector(NSResponder.cancelOperation(_:)): close()
        default: return false
        }
        return true
    }

    // MARK: The table

    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? {
            let cell = NSTableCellView(), text = NSTextField(labelWithString: "")
            cell.identifier = id
            text.lineBreakMode = .byTruncatingMiddle
            text.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(text)
            cell.textField = text
            NSLayoutConstraint.activate([text.leadingAnchor.constraint(equalTo: cell.leadingAnchor), text.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
                                         text.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
            return cell
        }()
        cell.textField?.stringValue = rows[shown[row]]
        return cell
    }

    func tableView(_ tableView: NSTableView, typeSelectStringFor column: NSTableColumn?, row: Int) -> String? { rows[shown[row]] }
}

private final class PanelTable: NSTableView {
    var onReturn: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        // A table takes Return and Escape for itself.
        switch event.keyCode {
        case 0x24, 0x4C: onReturn?()
        case 0x35: window?.performClose(nil)
        default: super.keyDown(with: event)
        }
    }
}

private final class PanelWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

/// Asks for one line of text; the answer is nil after Cancel.
@MainActor
enum TextPrompt {
    static func ask(_ question: String, _ detail: String = "", text: String = "", button: String, over window: NSWindow?, _ done: @escaping (String?) -> Void) {
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = detail
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = text
        field.setAccessibilityLabel(question)
        alert.accessoryView = field
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard let window else { return done(alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil) }
        alert.beginSheetModal(for: window) { done($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
    }
}
