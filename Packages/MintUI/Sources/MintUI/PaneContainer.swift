import AppKit
import MintCore

/// One shell in a window.
@MainActor
final class TerminalPane {
    let session: TerminalSession
    let terminal: TerminalView

    init(session: TerminalSession, terminal: TerminalView) {
        self.session = session
        self.terminal = terminal
    }

    /// The program or the folder, to tell panes apart.
    var name: String {
        session.foregroundProgram ?? session.localFolder.map { ($0 as NSString).lastPathComponent }.flatMap { $0.isEmpty ? nil : $0 } ?? "shell"
    }
}

/// Puts the panes of a window where the layout says, and lets the mouse move the lines between them.
@MainActor
final class PaneContainer: NSView {
    private(set) var tree: PaneTree<ObjectIdentifier>?
    private var views: [ObjectIdentifier: TerminalView] = [:]
    private var active: ObjectIdentifier?
    private var showsOnlyActive = false
    private var dividers: [PaneTree<ObjectIdentifier>.Divider] = []
    private var dragged: PaneTree<ObjectIdentifier>.Divider?
    var onMove: ((PaneTree<ObjectIdentifier>, _ divider: PaneTree<ObjectIdentifier>.Divider, _ distance: Double) -> Void)?
    var onResize: (() -> Void)?
    static let gap = 6.0, edge = 2.0

    override var isFlipped: Bool { true }

    func show(_ tree: PaneTree<ObjectIdentifier>, _ views: [ObjectIdentifier: TerminalView], active: ObjectIdentifier, onlyActive: Bool) {
        for (id, view) in self.views where views[id] == nil { view.removeFromSuperview() }
        // In reading order, which is also the order for VoiceOver.
        for id in tree.panes { if let view = views[id], view.superview !== self { addSubview(view) } }
        self.tree = tree
        self.views = views
        self.active = active
        showsOnlyActive = onlyActive
        place()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        place()
        onResize?()
    }

    private func place() {
        guard let tree else { return }
        let isOne = views.count == 1 || showsOnlyActive
        let frames = tree.frames(in: isOne ? bounds : bounds.insetBy(dx: Self.edge, dy: Self.edge), gap: Self.gap)
        dividers = isOne ? [] : frames.dividers
        for (id, view) in views {
            view.isHidden = isOne && id != active
            if let frame = isOne ? (id == active ? bounds : nil) : frames.panes[id], view.frame != frame { view.frame = frame }
        }
        setAccessibilityChildren(tree.panes.compactMap { views[$0] }.filter { !$0.isHidden })
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    /// A line around the active pane; its cursor is filled, those of the others are hollow.
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        // The colour of separators lets what is below shine through.
        NSColor.separatorColor.setFill()
        bounds.fill(using: .sourceOver)
        guard !dividers.isEmpty, let active, let view = views[active] else { return }
        NSColor.controlAccentColor.setFill()
        view.frame.insetBy(dx: -Self.edge, dy: -Self.edge).fill()
    }

    // MARK: Mouse

    override func resetCursorRects() {
        for divider in dividers { addCursorRect(divider.frame, cursor: divider.isRow ? .resizeLeftRight : .resizeUpDown) }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        dragged = dividers.first { $0.frame.contains(point) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragged, let now = dividers.first(where: { $0.path == dragged.path && $0.index == dragged.index }), now.length > 0, var tree else { return }
        let point = convert(event.locationInWindow, from: nil)
        let distance = now.isRow ? point.x - now.frame.midX : point.y - now.frame.midY
        tree.move(now.path, now.index, by: distance / now.length)
        onMove?(tree, now, distance)
    }

    override func mouseUp(with event: NSEvent) { dragged = nil }
}
