import Accessibility
import AppKit
import MintCore
import MintReader
import MintSpeech
import MintTerminal

/// Draws the terminal and takes its keys.
@MainActor
final class TerminalView: NSView, @preconcurrency NSTextInputClient {
    let session: TerminalSession
    /// Runs the command of a key; false when the key belongs to the shell.
    var runCommand: ((KeyChord) -> Bool)?
    /// Whether a key has a command, without running it.
    var isReviewKey: ((KeyChord) -> Bool)?
    /// The review layer: only its own keys work, the shell gets none.
    var isReviewing = false {
        didSet {
            session.isReviewing = isReviewing
            needsDisplay = true
        }
    }
    /// Called when it gets the keys, also through a click or VoiceOver.
    var onFocus: (() -> Void)?
    /// "pane 2 of 3, vim"; nil when it is the only one.
    var place: (() -> String)?
    /// Set only by UI tests.
    var spokenLog: String?
    private(set) var columns = 80, rows = 24

    private var fonts: Fonts
    private var optionAsAlt: OptionAsAlt
    private var themes: (light: TerminalTheme, dark: TerminalTheme)
    private var minimumContrast: Double
    private struct ColorPair: Hashable { var text, background: TerminalEngine.RGB, isFaint: Bool }
    /// Colours made readable; programs use few, and working one out is slow.
    private var readable: [ColorPair: TerminalEngine.RGB] = [:]
    private var lines: [[TerminalEngine.FrameCell]] = []
    private var background = TerminalEngine.RGB(0, 0, 0)
    private var cursor: (row: Int, column: Int, shape: TerminalEngine.Frame.CursorShape)?
    private var cursorColor = TerminalEngine.RGB(255, 255, 255)
    private var images: [TerminalEngine.FrameImage] = []
    private var playTimer: Timer?
    private var usesLigatures: Bool
    private var shaper = TextShaper()
    private var colors: [TerminalEngine.RGB: CGColor] = [:]
    private var pictures: [UInt32: (generation: UInt64, picture: CGImage?)] = [:]
    /// The size of a cell that the engine places pictures by.
    private var pixelCell = CGSize(width: 1, height: 1)
    private var frameScheduled = false
    /// Keys whose press went to the shell, so their release does too.
    private var sentKeys: Set<UInt16> = []
    private var markedText = ""
    /// Text the input system made of the key being handled; nil outside of `keyDown`.
    private var committed: String?
    private var scrollRemainder: CGFloat = 0
    /// VoiceOver's focus while it speaks a message (see `ImmediateSpeechHost`).
    private var spokenMessage: SpokenMessageElement?

    init(session: TerminalSession, settings: MintSettings) {
        self.session = session
        fonts = Fonts(name: settings.fontName, size: settings.fontSize)
        optionAsAlt = settings.optionAsAlt
        themes = (settings.theme(dark: false), settings.theme(dark: true))
        minimumContrast = settings.minimumContrast
        usesLigatures = settings.usesLigatures
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        // Else it paints over the panes next to it.
        clipsToBounds = true
        setFrameSize(preferredSize(columns: 100, rows: 30))
        applyAppearance()
        registerForDraggedTypes([.fileURL, .string])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func apply(_ settings: MintSettings) {
        optionAsAlt = settings.optionAsAlt
        let newThemes = (light: settings.theme(dark: false), dark: settings.theme(dark: true))
        if newThemes != themes || settings.minimumContrast != minimumContrast {
            themes = newThemes
            minimumContrast = settings.minimumContrast
            readable = [:]
            applyAppearance()
        }
        let new = Fonts(name: settings.fontName, size: settings.fontSize)
        if new.name != fonts.name || new.size != fonts.size {
            fonts = new
            shaper = TextShaper()
            updateGrid()
            redrawAll()
        }
        if settings.usesLigatures != usesLigatures {
            usesLigatures = settings.usesLigatures
            needsDisplay = true
        }
    }

    // MARK: Size

    private static let margin: CGFloat = 4

    func preferredSize(columns: Int, rows: Int) -> NSSize {
        NSSize(width: CGFloat(columns) * fonts.cell.width + 2 * Self.margin, height: CGFloat(rows) * fonts.cell.height + 2 * Self.margin)
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        updateGrid()
    }

    /// tmux decides how many columns and lines a pane has. The engine has them already.
    private(set) var hasFixedGrid = false

    func setGrid(columns: Int, rows: Int) {
        hasFixedGrid = true
        (self.columns, self.rows) = (columns, rows)
        setPixelCell()
        session.tmuxPane?.setCell(width: Int(pixelCell.width), height: Int(pixelCell.height))
        redrawAll()
    }

    /// How much room an amount of cells takes, and the other way round.
    var cell: CGSize { fonts.cell }
    static var margins: CGFloat { 2 * margin }

    private func setPixelCell() {
        let scale = window?.backingScaleFactor ?? 2
        pixelCell = CGSize(width: max(1, Int(fonts.cell.width * scale)), height: max(1, Int(fonts.cell.height * scale)))
    }

    private func updateGrid() {
        guard !hasFixedGrid else { return }
        let columns = max(2, Int((bounds.width - 2 * Self.margin) / fonts.cell.width))
        let rows = max(1, Int((bounds.height - 2 * Self.margin) / fonts.cell.height))
        guard columns != self.columns || rows != self.rows || lines.isEmpty else { return }
        self.columns = columns
        self.rows = rows
        setPixelCell()
        session.resize(columns: columns, rows: rows, cellWidth: Int(pixelCell.width), cellHeight: Int(pixelCell.height))
        redrawAll()
    }

    // MARK: Drawing

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let theme = dark ? themes.dark : themes.light
        session.engine.setColors(text: .init(theme.text), background: .init(theme.background), cursor: theme.cursor.map { .init($0) }, palette: theme.palette.map { .init($0) })
        redrawAll()
    }

    func redrawAll() {
        take(session.engine.nextFrame(all: true))
        needsDisplay = true
    }

    /// Output can arrive thousands of times a second; it is drawn at most once per screen refresh.
    func screenChanged() {
        guard !frameScheduled else { return }
        frameScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 120) { [weak self] in
            guard let self else { return }
            frameScheduled = false
            take(session.engine.nextFrame())
        }
    }

    private func madeReadable(_ cells: [TerminalEngine.FrameCell]) -> [TerminalEngine.FrameCell] {
        guard minimumContrast > 1 else { return cells }
        return cells.map { cell in
            // Lines and blocks have to match the colours next to them.
            guard let first = cell.text.unicodeScalars.first?.value, first != 0x20, !(0x2500...0x259F).contains(first), !(0xE000...0xF8FF).contains(first) else { return cell }
            let pair = ColorPair(text: cell.color, background: cell.background ?? background, isFaint: cell.style.flags.contains(.faint))
            var cell = cell
            cell.style.flags.remove(.faint)
            if let known = readable[pair] {
                cell.color = known
            } else {
                // Pictures drawn with text use thousands.
                if readable.count > 20_000 { readable = [:] }
                let color = pair.isFaint ? pair.text.mixed(with: pair.background, 0.4) : pair.text
                cell.color = color.readable(on: pair.background, minimum: minimumContrast)
                readable[pair] = cell.color
            }
            return cell
        }
    }

    private func take(_ frame: TerminalEngine.Frame?) {
        guard let frame else { return }
        background = frame.background
        cursorColor = frame.cursorColor
        if frame.isFull || lines.count != frame.rowCount {
            lines = (0..<frame.rowCount).map { madeReadable(frame.rows[$0] ?? []) }
            needsDisplay = true
        } else {
            for (row, cells) in frame.rows where lines.indices.contains(row) {
                lines[row] = madeReadable(cells)
                setNeedsDisplay(rect(row: row))
            }
        }
        if let new = frame.images {
            images = new
            pictures = pictures.filter { id, _ in new.contains { $0.id == id } }
            for image in new where pictures[image.id]?.generation != image.generation {
                pictures[image.id] = (image.generation, session.engine.picture(image.id))
            }
            needsDisplay = true
            play()
        }
        if let cursor { setNeedsDisplay(rect(row: cursor.row)) }
        cursor = frame.cursor
        if let cursor { setNeedsDisplay(rect(row: cursor.row)) }
    }

    // MARK: Animations

    /// Nothing moves for those who asked macOS for that, or where nobody can see it.
    static var allowsMovement: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && AXAnimatedImagesEnabled() }
    /// For tests, whose windows are never shown.
    static var playsUnseen = false
    private var showsMovement: Bool { !images.isEmpty && (Self.playsUnseen || Self.allowsMovement && window?.occlusionState.contains(.visible) == true) }

    @objc private func play() {
        playTimer?.invalidate()
        playTimer = nil
        guard showsMovement else { return }
        let now = DispatchTime.now().uptimeNanoseconds / 1_000_000
        guard let next = session.engine.playAnimations(milliseconds: now) else { return }
        playTimer = .scheduledTimer(withTimeInterval: Double(max(next, now + 10) - now) / 1000, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.play() } }
        screenChanged()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default, shared = NSWorkspace.shared.notificationCenter
        center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        shared.removeObserver(self)
        guard let window else { return play() }
        center.addObserver(self, selector: #selector(play), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        shared.addObserver(self, selector: #selector(play), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    private func rect(row: Int) -> NSRect {
        NSRect(x: 0, y: Self.margin + CGFloat(row) * fonts.cell.height, width: bounds.width, height: fonts.cell.height)
    }

    private func rect(row: Int, column: Int, width: Int = 1) -> NSRect {
        NSRect(x: Self.margin + CGFloat(column) * fonts.cell.width, y: Self.margin + CGFloat(row) * fonts.cell.height,
               width: CGFloat(width) * fonts.cell.width, height: fonts.cell.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setFillColor(background.cg)
        context.fill(dirtyRect)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        let dirty = lines.enumerated().filter { rect(row: $0.offset).intersects(dirtyRect) }
        if images.isEmpty {
            for (index, cells) in dirty { draw(cells, row: index, in: context) }
        } else {
            drawImages(.belowBackground, in: context)
            for (index, cells) in dirty { draw(cells, row: index, text: false, in: context) }
            drawImages(.belowText, in: context)
            for (index, cells) in dirty { draw(cells, row: index, background: false, in: context) }
            drawImages(.aboveText, in: context)
        }
        drawCursor(in: context)
        drawReviewCursor(in: context)
        drawMarkedText()
    }

    private func drawImages(_ layer: TerminalEngine.FrameImage.Layer, in context: CGContext) {
        let x = fonts.cell.width / pixelCell.width, y = fonts.cell.height / pixelCell.height
        for image in images where image.layer == layer {
            guard var picture = pictures[image.id]?.picture else { continue }
            let whole = CGRect(x: 0, y: 0, width: picture.width, height: picture.height)
            if image.source != whole, !image.source.isEmpty {
                guard let part = picture.cropping(to: image.source) else { continue }
                picture = part
            }
            let corner = rect(row: image.row, column: image.column).origin
            let area = CGRect(x: corner.x + image.area.minX * x, y: corner.y + image.area.minY * y, width: image.area.width * x, height: image.area.height * y)
            // The view counts from the top, pictures from the bottom.
            context.saveGState()
            context.interpolationQuality = .high
            context.translateBy(x: area.minX, y: area.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(picture, in: CGRect(origin: .zero, size: area.size))
            context.restoreGState()
        }
    }

    private func draw(_ cells: [TerminalEngine.FrameCell], row: Int, background: Bool = true, text: Bool = true, in context: CGContext) {
        var column = 0
        while column < cells.count {
            // Runs of cells with one look are drawn at once.
            var end = column + 1
            while end < cells.count, cells[end].style == cells[column].style, cells[end].color == cells[column].color,
                  cells[end].background == cells[column].background { end += 1 }
            let look = cells[column], area = rect(row: row, column: column, width: end - column)
            if background, let color = look.background {
                context.setFillColor(known(color))
                context.fill(area)
            }
            if text, !look.style.flags.contains(.invisible) {
                context.setFillColor(look.style.flags.contains(.faint) ? known(look.color).copy(alpha: 0.6)! : known(look.color))
                drawText(cells[column..<end], area: area, in: context)
                drawLines(look.style.flags, area: area, in: context)
            }
            column = end
        }
    }

    private func drawText(_ cells: ArraySlice<TerminalEngine.FrameCell>, area: NSRect, in context: CGContext) {
        guard let flags = cells.first?.style.flags else { return }
        if usesLigatures, cells.count > 1 { return drawShaped(cells, flags, area: area, in: context) }
        let font = fonts.font(bold: flags.contains(.bold), italic: flags.contains(.italic))
        let baseline = area.minY + fonts.ascent
        var glyphs: [CGGlyph] = [], points: [CGPoint] = []
        for (offset, cell) in cells.enumerated() where !cell.text.isEmpty && cell.text != " " {
            let point = CGPoint(x: area.minX + CGFloat(offset) * fonts.cell.width, y: baseline)
            let units = Array(cell.text.utf16)
            var glyph = CGGlyph()
            if units.count == 1, CTFontGetGlyphsForCharacters(font, units, &glyph, 1) {
                glyphs.append(glyph)
                points.append(CGPoint(x: point.x, y: -point.y))
            } else {
                // Emoji, combined characters and those of other fonts.
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: cell.text, attributes: [
                    .font: font, .init(kCTForegroundColorFromContextAttributeName as String): true,
                ]))
                context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                context.textPosition = point
                CTLineDraw(line, context)
            }
        }
        draw(glyphs, at: points, font, in: context)
    }

    /// Making a colour takes longer than drawing a letter.
    private func known(_ color: TerminalEngine.RGB) -> CGColor {
        if let made = colors[color] { return made }
        if colors.count > 20_000 { colors = [:] }
        let made = color.cg
        colors[color] = made
        return made
    }

    private func draw(_ glyphs: [CGGlyph], at points: [CGPoint], _ font: CTFont, in context: CGContext) {
        guard !glyphs.isEmpty else { return }
        // It turns the points over with the glyphs. Set each time: a line drawn before leaves its place in it.
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        CTFontDrawGlyphs(font, glyphs, points, glyphs.count, context)
    }

    /// Words of plain characters are given to the font as a whole; everything else is drawn cell by cell.
    private func drawShaped(_ cells: ArraySlice<TerminalEngine.FrameCell>, _ flags: ScreenStyle.Flags, area: NSRect, in context: CGContext) {
        func isPlain(_ cell: TerminalEngine.FrameCell) -> Bool { cell.text.utf8.count == 1 && cell.text != " " }
        let isBold = flags.contains(.bold), isItalic = flags.contains(.italic), font = fonts.font(bold: isBold, italic: isItalic)
        var start = cells.startIndex, glyphs: [CGGlyph] = [], points: [CGPoint] = []
        while start < cells.endIndex {
            var end = start + 1
            if isPlain(cells[start]) { while end < cells.endIndex, isPlain(cells[end]) { end += 1 } }
            let x = area.minX + CGFloat(start - cells.startIndex) * fonts.cell.width
            if end - start > 1 {
                for glyph in shaper.glyphs(of: cells[start..<end].map(\.text).joined(), font, isBold: isBold, isItalic: isItalic) {
                    glyphs.append(glyph.glyph)
                    points.append(CGPoint(x: x + CGFloat(glyph.cell) * fonts.cell.width + glyph.shift.x, y: glyph.shift.y - area.minY - fonts.ascent))
                }
            } else {
                drawText(cells[start..<end], area: NSRect(x: x, y: area.minY, width: fonts.cell.width, height: area.height), in: context)
            }
            start = end
        }
        draw(glyphs, at: points, font, in: context)
    }

    private func drawLines(_ flags: ScreenStyle.Flags, area: NSRect, in context: CGContext) {
        if flags.contains(.underline) { context.fill(CGRect(x: area.minX, y: area.minY + fonts.ascent + 2, width: area.width, height: 1)) }
        if flags.contains(.strikethrough) { context.fill(CGRect(x: area.minX, y: area.minY + fonts.ascent * 0.68, width: area.width, height: 1)) }
        if flags.contains(.overline) { context.fill(CGRect(x: area.minX, y: area.minY, width: area.width, height: 1)) }
    }

    private func drawCursor(in context: CGContext) {
        guard let cursor, lines.indices.contains(cursor.row), markedText.isEmpty else { return }
        let cell = lines[cursor.row].indices.contains(cursor.column) ? lines[cursor.row][cursor.column] : nil
        let area = rect(row: cursor.row, column: cursor.column, width: cell?.isWide == true ? 2 : 1)
        context.setFillColor(cursorColor.cg)
        context.setStrokeColor(cursorColor.cg)
        let focused = window?.isKeyWindow == true && window?.firstResponder === self
        switch focused ? cursor.shape : .hollow {
        case .block:
            context.fill(area)
            if let cell, !cell.text.isEmpty {
                context.setFillColor((cell.background ?? background).cg)
                drawText([cell], area: area, in: context)
            }
        case .bar: context.fill(CGRect(x: area.minX, y: area.minY, width: 2, height: area.height))
        case .underline: context.fill(CGRect(x: area.minX, y: area.maxY - 2, width: area.width, height: 2))
        case .hollow: context.stroke(area.insetBy(dx: 0.5, dy: 0.5), width: 1)
        }
    }

    /// Below the review cursor, for its menu.
    var reviewCursorPoint: NSPoint {
        let position = session.review.position, visible = session.engine.visibleRows
        let area = rect(row: position.row - visible.lowerBound, column: position.column)
        return NSPoint(x: area.minX.clamped(to: 0...bounds.width), y: area.maxY.clamped(to: 0...bounds.height))
    }

    /// For people watching: a box around the character the review cursor is on.
    private func drawReviewCursor(in context: CGContext) {
        guard isReviewing else { return }
        let position = session.review.position, visible = session.engine.visibleRows
        guard visible.contains(position.row) else { return }
        context.setStrokeColor(NSColor.systemOrange.cgColor)
        context.stroke(rect(row: position.row - visible.lowerBound, column: position.column).insetBy(dx: -1, dy: 0), width: 2)
    }

    private func drawMarkedText() {
        guard !markedText.isEmpty, let cursor else { return }
        let area = rect(row: cursor.row, column: cursor.column)
        NSAttributedString(string: markedText, attributes: [.font: fonts.regular, .foregroundColor: cursorColor.ns, .backgroundColor: background.ns,
                                                            .underlineStyle: NSUnderlineStyle.single.rawValue]).draw(at: area.origin)
    }

    /// Moves the view so that the review cursor's line can be seen.
    func showReviewCursor() {
        let row = session.review.position.row, visible = session.engine.visibleRows
        if row < visible.lowerBound { session.engine.scroll(.row(row)) }
        if row >= visible.upperBound { session.engine.scroll(.row(row - visible.count + 1)) }
        take(session.engine.nextFrame())
        needsDisplay = true
    }

    // MARK: Focus

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        focusChanged(window?.isKeyWindow == true)
        onFocus?()
        return true
    }

    override func resignFirstResponder() -> Bool {
        focusChanged(false)
        return true
    }

    func focusChanged(_ focused: Bool) {
        spokenMessage = nil
        if session.isActive != focused { session.focusChanged(focused) }
        needsDisplay = true
    }

    // MARK: Keys

    /// Command keys come here before the menu bar sees them. The menu would run the same command,
    /// but VoiceOver reads a menu item's title when its key is pressed.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, window?.firstResponder === self, event.modifierFlags.contains(.command),
              let chord = KeyChord(event: event) else { return false }
        return runCommand?(chord) ?? false
    }

    override func keyDown(with event: NSEvent) {
        let chord = KeyChord(event: event)
        if markedText.isEmpty, let chord, runCommand?(chord) == true { return }
        // While reviewing, and on the keypad, a key without a command does nothing: it must not
        // end up in the shell by accident.
        if isReviewing { return }
        if let chord, case .numpad = chord.key, isReviewKey?(KeyChord(chord.key)) == true { return }
        if markedText.isEmpty, let chord, session.completionKey(chord) || session.sendReplacement(for: chord) { return }
        NSCursor.setHiddenUntilMouseMoves(true)

        let flags = event.modifierFlags
        let rightOption = flags.rawValue & UInt(NX_DEVICERALTKEYMASK) != 0
        let isAlt = flags.contains(.option) && !Self.isSymbolOfLayout(event) && (optionAsAlt == .both || (optionAsAlt == .left && !rightOption) || (optionAsAlt == .right && rightOption))
        if isAlt || flags.contains(.control) || flags.contains(.command) {
            var plain = flags
            plain.formIntersection(.shift)
            var key = TerminalKey(event: event, text: flags.contains(.control) ? nil : event.characters(byApplyingModifiers: plain))
            // The text was made without Option; the engine leaves out Alt if Option counts as used for it.
            key.consumed.remove(.option)
            send(event, key, KeyKind(chord))
            return
        }
        // Input methods and dead keys may take several keys for one text.
        let wasComposing = !markedText.isEmpty
        committed = ""
        interpretKeyEvents([event])
        let text = committed ?? ""
        committed = nil
        if !text.isEmpty {
            send(event, TerminalKey(event: event, text: text), text.count == 1 ? KeyKind(chord) : .other)
        } else if markedText.isEmpty, !wasComposing {
            send(event, TerminalKey(event: event, text: event.characters), KeyKind(chord))
        }
        needsDisplay = needsDisplay || wasComposing || !markedText.isEmpty
    }

    /// Whether the keyboard layout has an ASCII symbol on Option with this key ("@" on Option+V in
    /// some). It could not be typed at all if Option were Alt there.
    static func isSymbolOfLayout(_ event: NSEvent) -> Bool {
        let shift = event.modifierFlags.intersection(.shift)
        guard event.modifierFlags.isDisjoint(with: [.control, .command]),
              let text = event.characters(byApplyingModifiers: shift.union(.option)), text.unicodeScalars.count == 1,
              let scalar = text.unicodeScalars.first, scalar.isASCII, scalar.properties.generalCategory != .control, scalar != " " else { return false }
        return !scalar.properties.isAlphabetic && scalar.properties.numericType == nil && text != event.characters(byApplyingModifiers: shift)
    }

    private func send(_ event: NSEvent, _ key: TerminalKey, _ kind: KeyKind) {
        sentKeys.insert(event.keyCode)
        session.send(key, kind: kind)
    }

    override func keyUp(with event: NSEvent) {
        guard sentKeys.remove(event.keyCode) != nil else { return }
        session.send(TerminalKey(event: event), kind: .other)
    }

    override func flagsChanged(with event: NSEvent) {
        // Control alone silences, as it does VoiceOver.
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock) == .control { session.speaker.stop() }
    }

    /// Without this AppKit beeps for keys such as arrows that `interpretKeyEvents` made no text of.
    override func doCommand(by selector: Selector) {}

    // MARK: NSTextInputClient

    func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        markedText = ""
        if committed != nil { committed! += text } else if !text.isEmpty { session.paste(text) } // dictation, the emoji picker
        needsDisplay = true
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        markedText = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        needsDisplay = true
    }

    func unmarkText() { markedText = "" }
    func hasMarkedText() -> Bool { !markedText.isEmpty }
    func markedRange() -> NSRange { markedText.isEmpty ? NSRange(location: NSNotFound, length: 0) : NSRange(location: 0, length: markedText.utf16.count) }
    func selectedRange() -> NSRange { NSRange(location: 0, length: 0) }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func characterIndex(for point: NSPoint) -> Int { NSNotFound }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        let area = cursor.map { rect(row: $0.row, column: $0.column) } ?? .zero
        return window?.convertToScreen(convert(area, to: nil)) ?? .zero
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }

    override func scrollWheel(with event: NSEvent) {
        scrollRemainder += event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / fonts.cell.height : event.scrollingDeltaY
        let lines = Int(scrollRemainder)
        guard lines != 0 else { return }
        scrollRemainder -= CGFloat(lines)
        session.engine.scroll(.lines(-lines))
        screenChanged()
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let files = TerminalWindowController.fileNames(sender.draggingPasteboard)
        guard files.isEmpty else {
            session.paste(files)
            return true
        }
        guard let text = sender.draggingPasteboard.string(forType: .string), session.engine.usesBracketedPaste || TerminalEngine.isSafeToPaste(text) else { return false }
        session.paste(text)
        return true
    }

    // MARK: Accessibility

    /// The visible text as VoiceOver's own reading commands see it. Nothing is posted when it
    /// changes: Mint decides what is said, and VoiceOver would otherwise read over it.
    private struct VisibleText {
        var text: NSString
        var lineStarts: [Int]
    }

    private var visibleText: VisibleText {
        var text = "", starts: [Int] = []
        for row in session.engine.rows(session.engine.visibleRows) {
            starts.append(text.utf16.count)
            text += row.trimmedText + "\n"
        }
        return VisibleText(text: text as NSString, lineStarts: starts)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .textArea }
    override func accessibilityLabel() -> String? { place.map { "Terminal, " + $0() } ?? "Terminal" }
    override func accessibilityIdentifier() -> String { "terminal" }
    override func accessibilityValue() -> Any? { visibleText.text }
    override func accessibilityNumberOfCharacters() -> Int { visibleText.text.length }
    override func isAccessibilityFocused() -> Bool { window?.firstResponder === self }
    override func setAccessibilityFocused(_ focused: Bool) { if focused { window?.makeFirstResponder(self) } }
    override var accessibilityFocusedUIElement: Any? {
        nonisolated(unsafe) var focused: Any? = self
        MainActor.assumeIsolated { if let spokenMessage { focused = spokenMessage } }
        return focused
    }
    /// UI tests read here what was said (see `Speaker.recorder`).
    override func accessibilityPlaceholderValue() -> String? { spokenLog }
    override func accessibilityVisibleCharacterRange() -> NSRange { NSRange(location: 0, length: visibleText.text.length) }
    override func accessibilitySelectedText() -> String? { "" }

    override func accessibilitySelectedTextRange() -> NSRange {
        let visible = visibleText, position = session.engine.cursor
        let line = position.row - session.engine.visibleRows.lowerBound
        guard visible.lineStarts.indices.contains(line) else { return NSRange(location: visible.text.length, length: 0) }
        let end = line + 1 < visible.lineStarts.count ? visible.lineStarts[line + 1] - 1 : max(0, visible.text.length - 1)
        return NSRange(location: min(visible.lineStarts[line] + position.column, end), length: 0)
    }

    override func accessibilityInsertionPointLineNumber() -> Int { max(0, session.engine.cursor.row - session.engine.visibleRows.lowerBound) }
    override func accessibilityLine(for index: Int) -> Int { max(0, (visibleText.lineStarts.lastIndex { $0 <= index }) ?? 0) }

    override func accessibilityRange(forLine line: Int) -> NSRange {
        let visible = visibleText
        guard visible.lineStarts.indices.contains(line) else { return NSRange(location: NSNotFound, length: 0) }
        let end = line + 1 < visible.lineStarts.count ? visible.lineStarts[line + 1] : visible.text.length
        return NSRange(location: visible.lineStarts[line], length: end - visible.lineStarts[line])
    }

    override func accessibilityString(for range: NSRange) -> String? {
        let text = visibleText.text
        guard let part = range.intersection(NSRange(location: 0, length: text.length)) else { return "" }
        return text.substring(with: part)
    }

    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? { accessibilityString(for: range).map(NSAttributedString.init) }

    override func accessibilityFrame(for range: NSRange) -> NSRect {
        let line = accessibilityLine(for: range.location), start = accessibilityRange(forLine: line).location
        let area = rect(row: line, column: max(0, range.location - start), width: max(1, min(range.length, columns)))
        return window?.convertToScreen(convert(area, to: nil)) ?? .zero
    }
}

extension TerminalView: ImmediateSpeechHost {
    func speakImmediately(_ message: String) -> Bool {
        guard window?.firstResponder === self else { return false }
        let element = SpokenMessageElement(message, parent: self)
        spokenMessage = element
        NSAccessibility.post(element: element, notification: .focusedUIElementChanged)
        return true
    }
}

/// Words as the font joins their characters ("->" as one arrow), kept as long as the font is.
final class TextShaper {
    struct Glyph: Equatable {
        var glyph: CGGlyph
        /// The cell of the word it belongs to, and how far from its start it is drawn.
        var cell: Int
        var shift: CGPoint
    }

    private struct Word: Hashable { var text: String, isBold: Bool, isItalic: Bool }
    private var known: [Word: [Glyph]] = [:]

    func glyphs(of text: String, _ font: CTFont, isBold: Bool = false, isItalic: Bool = false) -> [Glyph] {
        let word = Word(text: text, isBold: isBold, isItalic: isItalic)
        if let glyphs = known[word] { return glyphs }
        // Output can have any number of different words.
        if known.count > 5000 { known = [:] }
        var letter = CGGlyph(), advance = CGSize.zero
        CTFontGetGlyphsForCharacters(font, Array("M".utf16), &letter, 1)
        CTFontGetAdvancesForGlyphs(font, .horizontal, &letter, &advance, 1)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .ligature: 1]))
        var result: [Glyph] = []
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count), places = [CGPoint](repeating: .zero, count: count), cells = [CFIndex](repeating: 0, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &places)
            CTRunGetStringIndices(run, CFRange(), &cells)
            // Cells are whole points wide, characters of the font may not be.
            for i in 0..<count { result.append(Glyph(glyph: glyphs[i], cell: cells[i], shift: CGPoint(x: places[i].x - CGFloat(cells[i]) * advance.width, y: places[i].y))) }
        }
        known[word] = result
        return result
    }
}

/// The font in its four styles, and the size of a cell.
struct Fonts {
    let name: String, size: Double
    let regular: NSFont
    let cell: CGSize
    let ascent: CGFloat
    private let all: [CTFont]

    init(name: String, size: Double) {
        self.name = name
        self.size = size
        let regular = NSFont(name: name, size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        self.regular = regular
        let manager = NSFontManager.shared
        let bold = manager.convert(regular, toHaveTrait: .boldFontMask)
        all = [regular, bold, manager.convert(regular, toHaveTrait: .italicFontMask), manager.convert(bold, toHaveTrait: .italicFontMask)]
        var glyph = CGGlyph(), advance = CGSize.zero
        CTFontGetGlyphsForCharacters(regular, Array("M".utf16), &glyph, 1)
        CTFontGetAdvancesForGlyphs(regular, .horizontal, &glyph, &advance, 1)
        ascent = CTFontGetAscent(regular).rounded(.up)
        cell = CGSize(width: max(1, advance.width.rounded()), height: max(1, ascent + (CTFontGetDescent(regular) + CTFontGetLeading(regular)).rounded(.up)))
    }

    func font(bold: Bool, italic: Bool) -> CTFont { all[(bold ? 1 : 0) + (italic ? 2 : 0)] }
}

extension TerminalEngine.RGB {
    var cg: CGColor { CGColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1) }
    var ns: NSColor { NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1) }
}
