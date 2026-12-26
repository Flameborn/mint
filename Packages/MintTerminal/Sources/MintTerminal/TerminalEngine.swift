import CGhosttyVT
import CoreGraphics
import Foundation
import MintCore
import Synchronization

/// Something the running program asked for or reported, delivered after the bytes that caused it
/// were processed.
public enum TerminalEvent: Sendable, Equatable {
    case bell
    case titleChanged(String)
    case folderChanged(String)
    case notification(title: String, body: String)
    case clipboardWrite(String)
    /// A program reports how far it is (OSC 9;4): nil without a number, and whether it failed.
    case progress(Int?, failed: Bool)
    case progressEnded
    case promptStarted
    case inputStarted
    case commandStarted(String)
    /// A picture appeared.
    case image(TerminalImage)
    /// The status is nil when the shell did not report one.
    case commandEnded(status: Int?)
}

/// A place in the whole buffer: row 0 is the oldest line still kept.
public struct ScreenPosition: Hashable, Sendable, Comparable {
    public var row: Int
    public var column: Int

    public init(row: Int, column: Int) {
        self.row = row
        self.column = column
    }

    public static func < (a: ScreenPosition, b: ScreenPosition) -> Bool { (a.row, a.column) < (b.row, b.column) }
}

/// Keeps pointing at the same text while the buffer scrolls, reflows or drops old lines.
public struct TextMark: Hashable, Sendable {
    fileprivate let id: Int
}

/// Ghostty's terminal engine behind a lock. The reader thread feeds it, the main thread draws and
/// reads from it; every call takes the lock, so nothing here may be called from an engine callback.
public final class TerminalEngine: @unchecked Sendable {
    /// What the engine's callbacks write to. Only touched while the lock is held.
    fileprivate final class Sink {
        var events: [TerminalEvent] = []
        var reply = Data()
        var allowsClipboardWrite = true
        var isDark = true
        var size = GhosttySizeReportSize(rows: 24, columns: 80, cell_width: 8, cell_height: 16)
        /// Kept alive for the engine, which reads it whenever a program asks for the version.
        let version: UnsafeMutableBufferPointer<UInt8>

        init(version text: String) {
            version = .allocate(capacity: text.utf8.count)
            _ = version.initialize(from: text.utf8)
        }

        deinit { version.deallocate() }
    }

    private let lock = NSLock()
    private let terminal: GhosttyTerminal
    private let renderState: GhosttyRenderState
    private let rowIterator: GhosttyRenderStateRowIterator
    private let rowCells: GhosttyRenderStateRowCells
    private let encoder: GhosttyKeyEncoder
    private let sink: Sink
    private var marks: [Int: GhosttyTrackedGridRef] = [:]
    private var nextMark = 0
    // Pictures
    private let imageIterator: GhosttyRenderStateImageIterator
    private let placements: GhosttyKittyGraphicsPlacementIterator
    private let filter = Mutex(InlineImageFilter())
    /// Pictures of iTerm2's protocol get IDs far from those that programs choose.
    private static let firstOwnImage: UInt32 = 0x4D69_0000
    private var ownImages = 0
    private var ownDetails: [UInt32: (name: String?, width: Int, height: Int, isAnimated: Bool)] = [:]
    private struct Placement: Hashable { var image: UInt32, id: UInt32, generation: UInt64 }
    /// Those told already, of the normal and of the alternate screen.
    private var toldPlacements: [Bool: [Placement: Int]] = [:]
    private var toldGeneration: UInt64 = 0
    private var drawnImages: UInt64 = 0

    public init(columns: Int, rows: Int, scrollbackLines: Int, version: String) {
        _ = PictureDecoder.install
        var images: GhosttyRenderStateImageIterator?
        var placements: GhosttyKittyGraphicsPlacementIterator?
        var terminal: GhosttyTerminal?
        var state: GhosttyRenderState?
        var iterator: GhosttyRenderStateRowIterator?
        var cells: GhosttyRenderStateRowCells?
        var encoder: GhosttyKeyEncoder?
        guard ghostty_terminal_new(nil, &terminal, UInt16(columns), UInt16(rows)) == GHOSTTY_SUCCESS,
              ghostty_render_state_new(nil, &state) == GHOSTTY_SUCCESS,
              ghostty_render_state_row_iterator_new(nil, &iterator) == GHOSTTY_SUCCESS,
              ghostty_render_state_row_cells_new(nil, &cells) == GHOSTTY_SUCCESS,
              ghostty_render_state_image_iterator_new(nil, &images) == GHOSTTY_SUCCESS,
              ghostty_kitty_graphics_placement_iterator_new(nil, &placements) == GHOSTTY_SUCCESS,
              ghostty_key_encoder_new(nil, &encoder) == GHOSTTY_SUCCESS
        else { fatalError("The terminal engine could not be created (out of memory)") }
        self.terminal = terminal!
        renderState = state!
        rowIterator = iterator!
        rowCells = cells!
        self.encoder = encoder!
        imageIterator = images!
        self.placements = placements!
        sink = Sink(version: version)
        sink.size.rows = UInt16(rows)
        sink.size.columns = UInt16(columns)
        installCallbacks()
        setScrollback(lines: scrollbackLines)
        // A photo has some 50 MB of pixels. Reading files for a program stays off: one on a server could name any.
        var most: UInt64 = 200_000_000
        _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_KITTY_IMAGE_STORAGE_LIMIT, &most)
    }

    deinit {
        for mark in marks.values { ghostty_tracked_grid_ref_free(mark) }
        ghostty_key_encoder_free(encoder)
        ghostty_render_state_image_iterator_free(imageIterator)
        ghostty_kitty_graphics_placement_iterator_free(placements)
        ghostty_render_state_row_cells_free(rowCells)
        ghostty_render_state_row_iterator_free(rowIterator)
        ghostty_render_state_free(renderState)
        ghostty_terminal_free(terminal)
    }

    // MARK: Input from the program

    /// Processes output of the program. Returns what it caused: events, and bytes to send back.
    public func process(_ bytes: UnsafeRawBufferPointer) -> (events: [TerminalEvent], reply: Data) {
        guard bytes.count > 0 else { return ([], Data()) }
        // Decoding pictures takes time, and drawing must not wait for it.
        let pieces = filter.withLock { $0.split(bytes) }
        return lock.withLock {
            for piece in pieces {
                switch piece {
                case .bytes(let data): write(data)
                case .image(let image):
                    ownImages += 1
                    let id = Self.firstOwnImage + UInt32(ownImages % 0xFFFF)
                    ownDetails[id] = (image.name, image.width, image.height, image.movement != nil)
                    write(image.kitty(id: id, screen: (Int(sink.size.columns), Int(sink.size.rows)), cell: (Int(sink.size.cell_width), Int(sink.size.cell_height))))
                }
            }
            tellNewImages()
            return drain()
        }
    }

    @discardableResult
    public func process(_ text: String) -> (events: [TerminalEvent], reply: Data) {
        var copy = text
        return copy.withUTF8 { process(UnsafeRawBufferPointer($0)) }
    }

    private func write(_ data: Data) {
        data.withUnsafeBytes { ghostty_terminal_vt_write(terminal, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
    }

    private func drain() -> (events: [TerminalEvent], reply: Data) {
        defer {
            sink.events = []
            sink.reply = Data()
        }
        return (sink.events, sink.reply)
    }

    // MARK: Configuration

    /// Returns bytes to send to the program (some ask to be told of size changes in the stream).
    public func resize(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int) -> Data {
        lock.withLock {
            sink.size = GhosttySizeReportSize(rows: UInt16(rows), columns: UInt16(columns),
                                              cell_width: UInt32(cellWidth), cell_height: UInt32(cellHeight))
            _ = ghostty_terminal_resize(terminal, UInt16(columns), UInt16(rows), UInt32(cellWidth), UInt32(cellHeight))
            return drain().reply
        }
    }

    public func setScrollback(lines: Int) {
        lock.withLock {
            // The line limit rules; the byte limit (10 KB by default) would cut in much earlier.
            var bytes = lines == 0 ? 0 : Int.max
            var lines = lines
            _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_BYTES, &bytes)
            _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_LINES, &lines)
        }
    }

    public func setAllowsClipboardWrite(_ allowed: Bool) { lock.withLock { sink.allowsClipboardWrite = allowed } }

    public struct RGB: Hashable, Sendable {
        public var red, green, blue: UInt8
        public init(_ red: UInt8, _ green: UInt8, _ blue: UInt8) {
            self.red = red
            self.green = green
            self.blue = blue
        }
        fileprivate init(_ c: GhosttyColorRgb) { self.init(c.r, c.g, c.b) }
        fileprivate var c: GhosttyColorRgb { GhosttyColorRgb(r: red, g: green, b: blue) }
    }

    /// `palette` has 16 colours, or none for the engine's own.
    public func setColors(text: RGB, background: RGB, cursor: RGB? = nil, palette: [RGB] = []) {
        lock.withLock {
            let isDark = background.luminance < text.luminance
            if var cursor = cursor?.c {
                _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_COLOR_CURSOR, &cursor)
            } else {
                _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_COLOR_CURSOR, nil)
            }
            if palette.count == 16 {
                let steps: [UInt8] = [0, 95, 135, 175, 215, 255]
                var all: [GhosttyColorRgb] = palette.map(\.c)
                for i in 0..<216 { all.append(GhosttyColorRgb(r: steps[i / 36], g: steps[i / 6 % 6], b: steps[i % 6])) }
                for i in 0..<24 {
                    let grey = UInt8(8 + i * 10)
                    all.append(GhosttyColorRgb(r: grey, g: grey, b: grey))
                }
                all.withUnsafeBufferPointer {
                    _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_COLOR_PALETTE, $0.baseAddress)
                }
            } else {
                _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_COLOR_PALETTE, nil)
            }
            var fg = text.c, bg = background.c
            _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_COLOR_FOREGROUND, &fg)
            _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_COLOR_BACKGROUND, &bg)
            sink.isDark = isDark
        }
    }

    // MARK: State

    private func value<T: BitwiseCopyable>(_ data: GhosttyTerminalData, _ initial: T) -> T {
        var result = initial
        _ = ghostty_terminal_get(terminal, data, &result)
        return result
    }

    private func isOn(_ mode: GhosttyMode) -> Bool {
        value(GHOSTTY_TERMINAL_DATA_MODE, GhosttyTerminalModeConfig(mode: mode, value: false)).value
    }

    public var totalRows: Int { lock.withLock { value(GHOSTTY_TERMINAL_DATA_TOTAL_ROWS, 0) } }
    public var wantsFocusReports: Bool { lock.withLock { isOn(ghostty_mode_new(1004, false)) } }
    public var isAlternateScreen: Bool { lock.withLock { alternate } }

    private var alternate: Bool {
        value(GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN, GHOSTTY_TERMINAL_SCREEN_PRIMARY) == GHOSTTY_TERMINAL_SCREEN_ALTERNATE
    }

    /// The cursor in the buffer. After a character in the last column the cursor waits there;
    /// it then counts as being behind it.
    public var cursor: ScreenPosition { lock.withLock { cursorPosition } }

    private var cursorPosition: ScreenPosition {
        let total: Int = value(GHOSTTY_TERMINAL_DATA_TOTAL_ROWS, 0)
        let rows: UInt16 = value(GHOSTTY_TERMINAL_DATA_ROWS, 0)
        let x: UInt16 = value(GHOSTTY_TERMINAL_DATA_CURSOR_X, 0), y: UInt16 = value(GHOSTTY_TERMINAL_DATA_CURSOR_Y, 0)
        let waiting = value(GHOSTTY_TERMINAL_DATA_CURSOR_PENDING_WRAP, false)
        return ScreenPosition(row: total - Int(rows) + Int(y), column: Int(x) + (waiting ? 1 : 0))
    }

    // MARK: Reading text

    /// A copy of the live screen, for finding out what changed.
    public func snapshot() -> ScreenSnapshot {
        lock.withLock {
            let count: UInt16 = value(GHOSTTY_TERMINAL_DATA_ROWS, 0)
            let total: Int = value(GHOSTTY_TERMINAL_DATA_TOTAL_ROWS, 0)
            let cursor = cursorPosition
            let first = total - Int(count)
            return ScreenSnapshot(rows: (0..<Int(count)).map { readRow(first + $0) },
                                  cursorRow: cursor.row - first, cursorColumn: cursor.column, isAlternate: alternate,
                                  cursorIsVisible: value(GHOSTTY_TERMINAL_DATA_CURSOR_VISIBLE, true))
        }
    }

    /// Rows of the whole buffer, clamped to what exists.
    public func rows(_ range: Range<Int>) -> [ScreenRow] {
        lock.withLock {
            let total: Int = value(GHOSTTY_TERMINAL_DATA_TOTAL_ROWS, 0)
            return range.clamped(to: 0..<max(total, 0)).map(readRow)
        }
    }

    private func point(_ position: ScreenPosition) -> GhosttyPoint {
        var value = GhosttyPointValue()
        value.coordinate = GhosttyPointCoordinate(x: UInt16(clamping: position.column), y: UInt32(clamping: position.row))
        return GhosttyPoint(tag: GHOSTTY_POINT_TAG_SCREEN, value: value)
    }

    private func readRow(_ row: Int) -> ScreenRow {
        let columns: UInt16 = value(GHOSTTY_TERMINAL_DATA_COLS, 0)
        var ref = GhosttyGridRef()
        guard ghostty_terminal_grid_ref(terminal, point(ScreenPosition(row: row, column: 0)), &ref) == GHOSTTY_SUCCESS else {
            return ScreenRow(cells: Array(repeating: ScreenCell(), count: Int(columns)))
        }
        var raw: GhosttyRow = 0
        var wraps = false
        _ = ghostty_grid_ref_row(&ref, &raw)
        _ = ghostty_row_get(raw, GHOSTTY_ROW_DATA_WRAP, &wraps)
        var cells: [ScreenCell] = []
        cells.reserveCapacity(Int(columns))
        var styleID = GhosttyStyleId.max, style = ScreenStyle.plain
        for x in 0..<columns {
            // Cells of a row are on one page, so only the column changes.
            ref.x = x
            cells.append(readCell(&ref, &styleID, &style))
        }
        return ScreenRow(cells: cells, wraps: wraps)
    }

    private func readCell(_ ref: inout GhosttyGridRef, _ lastStyle: inout GhosttyStyleId, _ style: inout ScreenStyle) -> ScreenCell {
        var raw: GhosttyCell = 0
        guard ghostty_grid_ref_cell(&ref, &raw) == GHOSTTY_SUCCESS else { return ScreenCell() }
        var tag = GHOSTTY_CELL_CONTENT_CODEPOINT, wide = GHOSTTY_CELL_WIDE_NARROW, content = GHOSTTY_CELL_SEMANTIC_OUTPUT
        var id: GhosttyStyleId = 0
        _ = ghostty_cell_get(raw, GHOSTTY_CELL_DATA_CONTENT_TAG, &tag)
        _ = ghostty_cell_get(raw, GHOSTTY_CELL_DATA_WIDE, &wide)
        _ = ghostty_cell_get(raw, GHOSTTY_CELL_DATA_SEMANTIC_CONTENT, &content)
        _ = ghostty_cell_get(raw, GHOSTTY_CELL_DATA_STYLE_ID, &id)
        if id != lastStyle {
            lastStyle = id
            var value = GhosttyStyle()
            _ = ghostty_grid_ref_style(&ref, &value)
            style = ScreenStyle(value)
        }
        var cell = ScreenCell(style: style)
        cell.content = content == GHOSTTY_CELL_SEMANTIC_INPUT ? .input : content == GHOSTTY_CELL_SEMANTIC_PROMPT ? .prompt : .output
        cell.isWideTail = wide == GHOSTTY_CELL_WIDE_SPACER_TAIL
        switch tag {
        case GHOSTTY_CELL_CONTENT_CODEPOINT:
            var code: UInt32 = 0
            _ = ghostty_cell_get(raw, GHOSTTY_CELL_DATA_CODEPOINT, &code)
            // The characters that stand for a picture are nothing to read.
            if code != 0, code != Self.placeholder, let scalar = Unicode.Scalar(code) { cell.text = String(Character(scalar)) }
        case GHOSTTY_CELL_CONTENT_CODEPOINT_GRAPHEME:
            var codes = [UInt32](repeating: 0, count: 32), written = 0
            if ghostty_grid_ref_graphemes(&ref, &codes, codes.count, &written) == GHOSTTY_SUCCESS {
                var text = String.UnicodeScalarView()
                text.append(contentsOf: codes.prefix(written).compactMap(Unicode.Scalar.init))
                if text.first?.value != Self.placeholder { cell.text = String(text) }
            }
        case GHOSTTY_CELL_CONTENT_BG_COLOR_PALETTE:
            var index: UInt8 = 0
            _ = ghostty_cell_get(raw, GHOSTTY_CELL_DATA_COLOR_PALETTE, &index)
            cell.style.background = .palette(index)
        case GHOSTTY_CELL_CONTENT_BG_COLOR_RGB:
            var color = GhosttyColorRgb()
            _ = ghostty_cell_get(raw, GHOSTTY_CELL_DATA_COLOR_RGB, &color)
            cell.style.background = .rgb(color.r, color.g, color.b)
        default: break
        }
        return cell
    }

    /// The address of the link (OSC 8) at a position.
    public func link(at position: ScreenPosition) -> String? {
        lock.withLock {
            var ref = GhosttyGridRef()
            guard ghostty_terminal_grid_ref(terminal, point(position), &ref) == GHOSTTY_SUCCESS else { return nil }
            var length = 0
            _ = ghostty_grid_ref_hyperlink_uri(&ref, nil, 0, &length)
            guard length > 0 else { return nil }
            var buffer = [UInt8](repeating: 0, count: length)
            guard ghostty_grid_ref_hyperlink_uri(&ref, &buffer, length, &length) == GHOSTTY_SUCCESS else { return nil }
            return String(decoding: buffer.prefix(length), as: UTF8.self)
        }
    }

    // MARK: Marks

    public func mark(_ position: ScreenPosition) -> TextMark? {
        lock.withLock {
            var ref: GhosttyTrackedGridRef?
            guard ghostty_terminal_grid_ref_track(terminal, point(clamp(position)), &ref) == GHOSTTY_SUCCESS, let ref else { return nil }
            nextMark += 1
            marks[nextMark] = ref
            return TextMark(id: nextMark)
        }
    }

    /// Where the marked text is now; nil when it is gone (cleared, or older than the scrollback keeps).
    public func position(of mark: TextMark) -> ScreenPosition? {
        lock.withLock {
            var coordinate = GhosttyPointCoordinate()
            guard let ref = marks[mark.id], ghostty_tracked_grid_ref_has_value(ref),
                  ghostty_tracked_grid_ref_point(ref, GHOSTTY_POINT_TAG_SCREEN, &coordinate) == GHOSTTY_SUCCESS else { return nil }
            return ScreenPosition(row: Int(coordinate.y), column: Int(coordinate.x))
        }
    }

    public func release(_ mark: TextMark) {
        lock.withLock {
            if let ref = marks.removeValue(forKey: mark.id) { ghostty_tracked_grid_ref_free(ref) }
        }
    }

    private func clamp(_ position: ScreenPosition) -> ScreenPosition {
        let total: Int = value(GHOSTTY_TERMINAL_DATA_TOTAL_ROWS, 0), columns: UInt16 = value(GHOSTTY_TERMINAL_DATA_COLS, 0)
        return ScreenPosition(row: position.row.clamped(to: 0...max(total - 1, 0)), column: position.column.clamped(to: 0...max(Int(columns) - 1, 0)))
    }

    // MARK: Scrolling

    public enum Scroll: Sendable {
        case top, bottom, lines(Int), row(Int)
    }

    public func scroll(_ scroll: Scroll) {
        lock.withLock {
            var value = GhosttyTerminalScrollViewportValue()
            let tag: GhosttyTerminalScrollViewportTag
            switch scroll {
            case .top: tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_TOP
            case .bottom: tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_BOTTOM
            case .lines(let n):
                tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_DELTA
                value.delta = n
            case .row(let row):
                tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_ROW
                value.row = max(0, row)
            }
            _ = ghostty_terminal_scroll_viewport(terminal, GhosttyTerminalScrollViewport(tag: tag, value: value))
        }
    }

    /// The rows of the buffer the window shows.
    public var visibleRows: Range<Int> {
        lock.withLock {
            let bar = value(GHOSTTY_TERMINAL_DATA_SCROLLBAR, GhosttyTerminalScrollbar())
            return Int(bar.offset)..<Int(bar.offset + bar.len)
        }
    }

    // MARK: Drawing

    public struct FrameCell: Sendable {
        public var text: String
        public var style: ScreenStyle
        public var color: RGB
        public var background: RGB?
        public var isWide: Bool
    }

    public struct Frame: Sendable {
        public enum CursorShape: Sendable { case block, bar, underline, hollow }
        public var background: RGB
        public var columns: Int
        /// Only the rows that changed since the last frame; all of them after `redrawAll`.
        public var rows: [Int: [FrameCell]]
        public var rowCount: Int
        public var isFull: Bool
        public var cursor: (row: Int, column: Int, shape: CursorShape)?
        public var cursorColor: RGB
        /// All pictures in the window, when they changed.
        public var images: [FrameImage]?
    }

    public struct FrameImage: Sendable {
        public enum Layer: Sendable { case belowBackground, belowText, aboveText }
        public var id: UInt32
        /// Another one: the pixels may have changed.
        public var generation: UInt64
        public var layer: Layer
        /// The cell of its corner; negative when that is outside the window.
        public var row: Int
        public var column: Int
        /// In pixels of the screen, from the corner of the cell.
        public var area: CGRect
        /// The part of the picture that is shown.
        public var source: CGRect
    }

    /// What has to be drawn since the last call; nil when nothing changed.
    public func nextFrame(all: Bool = false) -> Frame? {
        lock.withLock {
            // While a program holds the frame (synchronized output), the last one stays.
            if !all, isOn(ghostty_mode_new(2026, false)) { return nil }
            guard ghostty_render_state_update(renderState, terminal) == GHOSTTY_SUCCESS else { return nil }
            var dirty = GHOSTTY_RENDER_STATE_DIRTY_FALSE
            _ = ghostty_render_state_get(renderState, GHOSTTY_RENDER_STATE_DATA_DIRTY, &dirty)
            var cursor = GhosttyRenderStateCursor()
            cursor.size = MemoryLayout<GhosttyRenderStateCursor>.size
            _ = ghostty_render_state_get(renderState, GHOSTTY_RENDER_STATE_DATA_CURSOR, &cursor)
            var colors = GhosttyRenderStateColors()
            colors.size = MemoryLayout<GhosttyRenderStateColors>.size
            _ = ghostty_render_state_get(renderState, GHOSTTY_RENDER_STATE_DATA_COLORS, &colors)
            var columns: UInt16 = 0, count: UInt16 = 0
            _ = ghostty_render_state_get(renderState, GHOSTTY_RENDER_STATE_DATA_COLS, &columns)
            _ = ghostty_render_state_get(renderState, GHOSTTY_RENDER_STATE_DATA_ROWS, &count)
            let full = all || dirty == GHOSTTY_RENDER_STATE_DIRTY_FULL
            var frame = Frame(background: RGB(colors.background), columns: Int(columns), rows: [:], rowCount: Int(count), isFull: full,
                              cursor: nil, cursorColor: RGB(colors.cursor_has_value ? colors.cursor : colors.foreground))
            if cursor.visible, cursor.viewport_has_value {
                let shape: Frame.CursorShape = switch cursor.visual_style {
                case GHOSTTY_CURSOR_STYLE_BAR: .bar
                case GHOSTTY_CURSOR_STYLE_UNDERLINE: .underline
                case GHOSTTY_CURSOR_STYLE_BLOCK_HOLLOW: .hollow
                default: .block
                }
                frame.cursor = (Int(cursor.viewport_y), Int(cursor.viewport_x), shape)
            }
            var iterator: GhosttyRenderStateRowIterator? = rowIterator
            _ = ghostty_render_state_get(renderState, GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &iterator)
            var y = 0
            while ghostty_render_state_row_iterator_next(rowIterator) {
                defer { y += 1 }
                var changed = false
                _ = ghostty_render_state_row_get(rowIterator, GHOSTTY_RENDER_STATE_ROW_DATA_DIRTY, &changed)
                if full || changed { frame.rows[y] = readFrameRow(colors: colors, columns: Int(columns)) }
            }
            var images: UInt64 = 0
            _ = ghostty_render_state_get(renderState, GHOSTTY_RENDER_STATE_DATA_IMAGE_PLACEMENTS_GENERATION, &images)
            if images != drawnImages || (all && images != 0) {
                drawnImages = images
                frame.images = readFrameImages()
            }
            _ = ghostty_render_state_clean(renderState)
            return frame
        }
    }

    private func readFrameImages() -> [FrameImage] {
        var iterator: GhosttyRenderStateImageIterator? = imageIterator
        guard ghostty_render_state_get(renderState, GHOSTTY_RENDER_STATE_DATA_IMAGE_ITERATOR, &iterator) == GHOSTTY_SUCCESS else { return [] }
        func get<T: BitwiseCopyable>(_ data: GhosttyRenderStateImageData, _ initial: T) -> T {
            var result = initial
            _ = ghostty_render_state_image_get(imageIterator, data, &result)
            return result
        }
        func number(_ data: GhosttyRenderStateImageData) -> Int { Int(get(data, UInt32(0))) }
        var result: [(z: Int32, image: FrameImage)] = []
        while ghostty_render_state_image_iterator_next(imageIterator) {
            guard get(GHOSTTY_RENDER_STATE_IMAGE_DATA_PROTOCOL, GHOSTTY_IMAGE_PROTOCOL_MAX_VALUE) == GHOSTTY_IMAGE_PROTOCOL_KITTY else { continue }
            let layer: FrameImage.Layer = switch get(GHOSTTY_RENDER_STATE_IMAGE_DATA_LAYER, GHOSTTY_IMAGE_LAYER_ABOVE_TEXT) {
            case GHOSTTY_IMAGE_LAYER_BELOW_BACKGROUND: .belowBackground
            case GHOSTTY_IMAGE_LAYER_BELOW_TEXT: .belowText
            default: .aboveText
            }
            result.append((get(GHOSTTY_RENDER_STATE_IMAGE_DATA_Z, Int32(0)), FrameImage(
                id: get(GHOSTTY_RENDER_STATE_IMAGE_DATA_IMAGE_ID, UInt32(0)), generation: get(GHOSTTY_RENDER_STATE_IMAGE_DATA_IMAGE_GENERATION, UInt64(0)), layer: layer,
                row: Int(get(GHOSTTY_RENDER_STATE_IMAGE_DATA_VIEWPORT_ROW, Int32(0))), column: Int(get(GHOSTTY_RENDER_STATE_IMAGE_DATA_VIEWPORT_COL, Int32(0))),
                area: CGRect(x: number(GHOSTTY_RENDER_STATE_IMAGE_DATA_CELL_OFFSET_X), y: number(GHOSTTY_RENDER_STATE_IMAGE_DATA_CELL_OFFSET_Y),
                             width: number(GHOSTTY_RENDER_STATE_IMAGE_DATA_PIXEL_WIDTH), height: number(GHOSTTY_RENDER_STATE_IMAGE_DATA_PIXEL_HEIGHT)),
                source: CGRect(x: number(GHOSTTY_RENDER_STATE_IMAGE_DATA_SOURCE_X), y: number(GHOSTTY_RENDER_STATE_IMAGE_DATA_SOURCE_Y),
                               width: number(GHOSTTY_RENDER_STATE_IMAGE_DATA_SOURCE_WIDTH), height: number(GHOSTTY_RENDER_STATE_IMAGE_DATA_SOURCE_HEIGHT)))))
        }
        return result.sorted { $0.z < $1.z }.map(\.image)
    }

    private func readFrameRow(colors: GhosttyRenderStateColors, columns: Int) -> [FrameCell] {
        var cells: GhosttyRenderStateRowCells? = rowCells
        _ = ghostty_render_state_row_get(rowIterator, GHOSTTY_RENDER_STATE_ROW_DATA_CELLS, &cells)
        var result: [FrameCell] = []
        result.reserveCapacity(columns)
        var codes = [UInt32](repeating: 0, count: 32)
        while ghostty_render_state_row_cells_next(rowCells) {
            var style = GhosttyStyle(), raw: GhosttyCell = 0, wide = GHOSTTY_CELL_WIDE_NARROW
            var fg = colors.foreground, bg = colors.background
            _ = ghostty_render_state_row_cells_get(rowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW, &raw)
            _ = ghostty_cell_get(raw, GHOSTTY_CELL_DATA_WIDE, &wide)
            _ = ghostty_render_state_row_cells_get(rowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_STYLE, &style)
            let hasForeground = ghostty_render_state_row_cells_get(rowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_FG_COLOR, &fg) == GHOSTTY_SUCCESS
            let hasBackground = ghostty_render_state_row_cells_get(rowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_BG_COLOR, &bg) == GHOSTTY_SUCCESS
            if !hasForeground { fg = colors.foreground }
            if !hasBackground { bg = colors.background }
            var text = ""
            codes.withUnsafeMutableBufferPointer { buffer in
                var out = GhosttyCodepointBuffer(ptr: buffer.baseAddress, cap: buffer.count, len: 0)
                _ = ghostty_render_state_row_cells_get(rowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_BUF, &out)
                for code in buffer.prefix(min(out.len, out.cap)) where code != 0 {
                    if let scalar = Unicode.Scalar(code) { text.unicodeScalars.append(scalar) }
                }
            }
            if text.unicodeScalars.first?.value == Self.placeholder { text = "" }
            let look = ScreenStyle(style)
            let inverse = look.flags.contains(.inverse)
            result.append(FrameCell(text: text, style: look, color: RGB(inverse ? bg : fg),
                                    background: inverse ? RGB(fg) : hasBackground ? RGB(bg) : nil,
                                    isWide: wide == GHOSTTY_CELL_WIDE_WIDE))
        }
        return result
    }

    // MARK: Keys and pasting

    /// The bytes a key sends, in the protocol the program asked for (Kitty's or the classic one).
    public func encode(_ key: TerminalKey, optionAsAlt: OptionAsAlt) -> Data {
        lock.withLock {
            var event: GhosttyKeyEvent?
            guard ghostty_key_event_new(nil, &event) == GHOSTTY_SUCCESS, let event else { return Data() }
            defer { ghostty_key_event_free(event) }
            // Programs that use the classic protocol expect the classic bytes of Ctrl+I, Ctrl+M and
            // Ctrl+[ (Tab, Return, Escape); the engine would send them in a newer form.
            if value(GHOSTTY_TERMINAL_DATA_KITTY_KEYBOARD_FLAGS, UInt8(0)) == 0, !value(GHOSTTY_TERMINAL_DATA_MODIFY_OTHER_KEYS_STATE_2, false),
               key.modifiers.subtracting(.capsLock) == .control, let classic = Self.classicControl[key.unshifted ?? "\0"] {
                return key.isRelease ? Data() : Data([classic])
            }
            ghostty_key_encoder_set_from_terminal(encoder, terminal)
            var option = switch optionAsAlt {
            case .none: GHOSTTY_OPTION_AS_ALT_FALSE
            case .left: GHOSTTY_OPTION_AS_ALT_LEFT
            case .right: GHOSTTY_OPTION_AS_ALT_RIGHT
            case .both: GHOSTTY_OPTION_AS_ALT_TRUE
            }
            ghostty_key_encoder_set(encoder, GHOSTTY_KEY_ENCODER_OPT_MACOS_OPTION_AS_ALT, &option)
            ghostty_key_event_set_action(event, key.isRelease ? GHOSTTY_KEY_ACTION_RELEASE : key.isRepeat ? GHOSTTY_KEY_ACTION_REPEAT : GHOSTTY_KEY_ACTION_PRESS)
            ghostty_key_event_set_key(event, GhosttyKey(rawValue: GhosttyKey.RawValue(key.code.rawValue)))
            ghostty_key_event_set_mods(event, key.modifiers.rawValue)
            ghostty_key_event_set_consumed_mods(event, key.consumed.rawValue)
            ghostty_key_event_set_unshifted_codepoint(event, key.unshifted?.value ?? 0)
            var text = key.text
            return text.withUTF8 { utf8 in
                ghostty_key_event_set_utf8(event, GhosttyString(ptr: utf8.baseAddress, len: utf8.count))
                var buffer = [UInt8](repeating: 0, count: 256), written = 0
                var result = ghostty_key_encoder_encode(encoder, event, &buffer, buffer.count, &written)
                if result == GHOSTTY_OUT_OF_SPACE {
                    buffer = [UInt8](repeating: 0, count: written)
                    result = ghostty_key_encoder_encode(encoder, event, &buffer, buffer.count, &written)
                }
                return result == GHOSTTY_SUCCESS ? Data(buffer.prefix(written)) : Data()
            }
        }
    }

    private static let classicControl: [Unicode.Scalar: UInt8] = ["i": 9, "m": 13, "[": 27]

    /// Whether pasting the text could run something by itself.
    public static func isSafeToPaste(_ text: String) -> Bool {
        text.withCString { ghostty_paste_is_safe($0, strlen($0)) }
    }

    public var usesBracketedPaste: Bool { lock.withLock { isOn(ghostty_mode_new(2004, false)) } }

    /// The bytes that paste the text, wrapped when the program asked for that and with control
    /// characters that could end the wrapping taken out.
    public func encodePaste(_ text: String) -> Data {
        lock.withLock {
            var input = text.utf8.map { CChar(bitPattern: $0) }
            let bracketed = isOn(ghostty_mode_new(2004, false))
            var buffer = [UInt8](repeating: 0, count: input.count + 64), written = 0
            var result = ghostty_paste_encode(&input, input.count, bracketed, &buffer, buffer.count, &written)
            if result == GHOSTTY_OUT_OF_SPACE {
                input = text.utf8.map { CChar(bitPattern: $0) }
                buffer = [UInt8](repeating: 0, count: written)
                result = ghostty_paste_encode(&input, input.count, bracketed, &buffer, buffer.count, &written)
            }
            return result == GHOSTTY_SUCCESS ? Data(buffer.prefix(written)) : Data()
        }
    }

    // MARK: Pictures

    /// Kitty's character for a cell of a picture, whose colour is the picture's number.
    private static let placeholder: UInt32 = 0x10EEEE

    private var graphics: GhosttyKittyGraphics? { value(GHOSTTY_TERMINAL_DATA_KITTY_GRAPHICS, nil) }

    private func imageValue<T: BitwiseCopyable>(_ image: GhosttyKittyGraphicsImage, _ data: GhosttyKittyGraphicsImageData, _ initial: T) -> T? {
        var result = initial
        return ghostty_kitty_graphics_image_get(image, data, &result) == GHOSTTY_SUCCESS ? result : nil
    }

    private func readImages() -> [(placement: Placement, image: TerminalImage)] {
        guard let graphics else { return [] }
        var iterator: GhosttyKittyGraphicsPlacementIterator? = placements
        guard ghostty_kitty_graphics_get(graphics, GHOSTTY_KITTY_GRAPHICS_DATA_PLACEMENT_ITERATOR, &iterator) == GHOSTTY_SUCCESS else { return [] }
        var result: [(Placement, TerminalImage)] = []
        while ghostty_kitty_graphics_placement_next(placements) {
            var id: UInt32 = 0, placement: UInt32 = 0
            _ = ghostty_kitty_graphics_placement_get(placements, GHOSTTY_KITTY_GRAPHICS_PLACEMENT_DATA_IMAGE_ID, &id)
            _ = ghostty_kitty_graphics_placement_get(placements, GHOSTTY_KITTY_GRAPHICS_PLACEMENT_DATA_PLACEMENT_ID, &placement)
            guard let handle = ghostty_kitty_graphics_image(graphics, id) else { continue }
            var image = TerminalImage(id: id, width: Int(imageValue(handle, GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_WIDTH, UInt32(0)) ?? 0),
                                      height: Int(imageValue(handle, GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_HEIGHT, UInt32(0)) ?? 0))
            if let own = ownDetails[id] { (image.name, image.width, image.height, image.isAnimated) = own }
            var area = GhosttySelection(), start = GhosttyPointCoordinate(), end = GhosttyPointCoordinate()
            if ghostty_kitty_graphics_placement_rect(placements, handle, terminal, &area) == GHOSTTY_SUCCESS,
               ghostty_terminal_point_from_grid_ref(terminal, &area.start, GHOSTTY_POINT_TAG_SCREEN, &start) == GHOSTTY_SUCCESS,
               ghostty_terminal_point_from_grid_ref(terminal, &area.end, GHOSTTY_POINT_TAG_SCREEN, &end) == GHOSTTY_SUCCESS, end.y >= start.y, end.x >= start.x {
                image.rows = Int(start.y)..<Int(end.y) + 1
                image.columns = Int(start.x)..<Int(end.x) + 1
            }
            result.append((Placement(image: id, id: placement, generation: imageValue(handle, GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_GENERATION, UInt64(0)) ?? 0), image))
        }
        return result
    }

    private func tellNewImages() {
        guard let graphics else { return }
        var generation: UInt64 = 0
        _ = ghostty_kitty_graphics_get(graphics, GHOSTTY_KITTY_GRAPHICS_DATA_GENERATION, &generation)
        guard generation != toldGeneration else { return }
        toldGeneration = generation
        let isAlternate = isOnAlternate
        var old = toldPlacements[isAlternate] ?? [:], now: [Placement: Int] = [:]
        for (placement, image) in readImages() {
            now[placement, default: 0] += 1
            if let count = old[placement], count > 0 { old[placement] = count - 1 } else { sink.events.append(.image(image)) }
        }
        toldPlacements[isAlternate] = now
        if ownDetails.count > 500, let graphics = self.graphics { ownDetails = ownDetails.filter { ghostty_kitty_graphics_image(graphics, $0.key) != nil } }
    }

    /// Moves animations on to the picture that is due, and says when the next one is; nil when none plays.
    /// The clock is the caller's, and must be the same one always.
    public func playAnimations(milliseconds now: UInt64) -> UInt64? {
        lock.withLock {
            guard let graphics else { return nil }
            var next: UInt64 = 0
            guard ghostty_kitty_graphics_animation_tick(graphics, now, &next) == GHOSTTY_SUCCESS else { return nil }
            var generation: UInt64 = 0
            _ = ghostty_kitty_graphics_get(graphics, GHOSTTY_KITTY_GRAPHICS_DATA_GENERATION, &generation)
            if generation != toldGeneration {
                // The same images with other pixels are not new.
                toldGeneration = generation
                toldPlacements[isOnAlternate] = Dictionary(readImages().map { ($0.placement, 1) }, uniquingKeysWith: +)
            }
            return next
        }
    }

    private var isOnAlternate: Bool { value(GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN, GHOSTTY_TERMINAL_SCREEN_PRIMARY) != GHOSTTY_TERMINAL_SCREEN_PRIMARY }

    /// All pictures of this screen and its scrollback, from top to bottom.
    public var images: [TerminalImage] {
        lock.withLock { readImages() }.map(\.image).sorted { ($0.rows?.lowerBound ?? 0, $0.columns?.lowerBound ?? 0) < ($1.rows?.lowerBound ?? 0, $1.columns?.lowerBound ?? 0) }
    }

    /// The picture at a position; without a column any in the row.
    public func image(row: Int, column: Int? = nil) -> TerminalImage? {
        lock.withLock {
            let all = readImages().map(\.image)
            guard !all.isEmpty else { return nil }
            // The last one lies on top.
            if let image = all.last(where: { $0.rows?.contains(row) == true && (column == nil || $0.columns?.contains(column!) == true) }) { return image }
            guard all.contains(where: { $0.rows == nil }) else { return nil }
            for x in column.map({ [$0] }) ?? Array(0..<Int(sink.size.columns)) {
                if let id = placeholderImage(ScreenPosition(row: row, column: x)), let image = all.first(where: { $0.id & 0xFF_FFFF == id }) { return image }
            }
            return nil
        }
    }

    private func placeholderImage(_ position: ScreenPosition) -> UInt32? {
        var ref = GhosttyGridRef(), raw: GhosttyCell = 0, code: UInt32 = 0, style = GhosttyStyle()
        guard ghostty_terminal_grid_ref(terminal, point(position), &ref) == GHOSTTY_SUCCESS, ghostty_grid_ref_cell(&ref, &raw) == GHOSTTY_SUCCESS,
              ghostty_cell_get(raw, GHOSTTY_CELL_DATA_CODEPOINT, &code) == GHOSTTY_SUCCESS, code == Self.placeholder,
              ghostty_grid_ref_style(&ref, &style) == GHOSTTY_SUCCESS else { return nil }
        switch ScreenColor(style.fg_color) {
        case .palette(let index): return UInt32(index)
        case .rgb(let r, let g, let b): return UInt32(r) << 16 | UInt32(g) << 8 | UInt32(b)
        default: return nil
        }
    }

    /// The pixels of a picture, or nil when it is gone.
    public func picture(_ id: UInt32) -> CGImage? {
        let copy: (data: Data, width: Int, height: Int, format: GhosttyKittyImageFormat)? = lock.withLock {
            guard let graphics, let image = ghostty_kitty_graphics_image(graphics, id), let pixels = imageValue(image, GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_PIXELS, GhosttyString()),
                  let bytes = pixels.ptr, let width = imageValue(image, GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_WIDTH, UInt32(0)),
                  let height = imageValue(image, GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_HEIGHT, UInt32(0)),
                  let format = imageValue(image, GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_FORMAT, GHOSTTY_KITTY_IMAGE_FORMAT_RGBA) else { return nil }
            return (Data(bytes: bytes, count: pixels.len), Int(width), Int(height), format)
        }
        guard let copy, copy.width > 0, copy.height > 0 else { return nil }
        var data = copy.data
        var size = 4, space = PictureDecoder.space, alpha = CGImageAlphaInfo.last
        switch copy.format {
        case GHOSTTY_KITTY_IMAGE_FORMAT_RGB: (size, alpha) = (3, .none)
        case GHOSTTY_KITTY_IMAGE_FORMAT_GRAY: (size, space, alpha) = (1, CGColorSpaceCreateDeviceGray(), .none)
        case GHOSTTY_KITTY_IMAGE_FORMAT_GRAY_ALPHA:
            data = Data(stride(from: 0, to: data.count - 1, by: 2).flatMap { [data[$0], data[$0], data[$0], data[$0 + 1]] })
        default: break
        }
        guard data.count >= copy.width * copy.height * size, let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: copy.width, height: copy.height, bitsPerComponent: 8, bitsPerPixel: size * 8, bytesPerRow: copy.width * size, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // MARK: Callbacks

    private func installCallbacks() {
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_USERDATA, Unmanaged.passUnretained(sink).toOpaque())
        func set<F>(_ option: GhosttyTerminalOption, _ function: F) {
            ghostty_terminal_set(terminal, option, unsafeBitCast(function, to: UnsafeRawPointer.self))
        }
        let writePty: GhosttyTerminalWritePtyFn = { _, data, bytes, count in
            if let bytes { sinkOf(data).reply.append(bytes, count: count) }
        }
        set(GHOSTTY_TERMINAL_OPT_WRITE_PTY, writePty)
        let bell: GhosttyTerminalBellFn = { _, data in sinkOf(data).events.append(.bell) }
        set(GHOSTTY_TERMINAL_OPT_BELL, bell)
        let title: GhosttyTerminalTitleChangedFn = { terminal, data in
            var value = GhosttyString()
            _ = ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_TITLE, &value)
            sinkOf(data).events.append(.titleChanged(String(value)))
        }
        set(GHOSTTY_TERMINAL_OPT_TITLE_CHANGED, title)
        let folder: GhosttyTerminalPwdChangedFn = { terminal, data in
            var value = GhosttyString()
            _ = ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_PWD, &value)
            sinkOf(data).events.append(.folderChanged(String(value)))
        }
        set(GHOSTTY_TERMINAL_OPT_PWD_CHANGED, folder)
        let notification: GhosttyTerminalDesktopNotificationFn = { _, data, note in
            guard let note = note?.pointee else { return }
            sinkOf(data).events.append(.notification(title: String(note.title), body: String(note.body)))
        }
        set(GHOSTTY_TERMINAL_OPT_DESKTOP_NOTIFICATION, notification)
        let prompt: GhosttyTerminalSemanticPromptFn = { _, data, event in
            guard let event = event?.pointee else { return }
            switch event.kind {
            case GHOSTTY_SEMANTIC_PROMPT_PROMPT_START where event.prompt_kind == GHOSTTY_SEMANTIC_PROMPT_PROMPT_PRIMARY:
                sinkOf(data).events.append(.promptStarted)
            case GHOSTTY_SEMANTIC_PROMPT_INPUT_START: sinkOf(data).events.append(.inputStarted)
            case GHOSTTY_SEMANTIC_PROMPT_OUTPUT_START: sinkOf(data).events.append(.commandStarted(String(event.command)))
            case GHOSTTY_SEMANTIC_PROMPT_COMMAND_END:
                sinkOf(data).events.append(.commandEnded(status: event.has_exit_code ? Int(event.exit_code) : nil))
            default: break
            }
        }
        set(GHOSTTY_TERMINAL_OPT_SEMANTIC_PROMPT, prompt)
        let progress: GhosttyTerminalProgressReportFn = { _, data, report in
            guard let report = report?.pointee else { return }
            sinkOf(data).events.append(report.state == GHOSTTY_TERMINAL_PROGRESS_STATE_REMOVE ? .progressEnded
                : .progress(report.progress < 0 ? nil : Int(report.progress), failed: report.state == GHOSTTY_TERMINAL_PROGRESS_STATE_ERROR))
        }
        set(GHOSTTY_TERMINAL_OPT_PROGRESS_REPORT, progress)
        // Programs may set the clipboard (OSC 52) when the user allows it. Reading it is never
        // answered with its contents: any program, also one on a server, could ask.
        let clipboard: GhosttyTerminalClipboardWriteFn = { _, data, write in
            guard let write, let reply = write.pointee.reply else { return }
            let sink = sinkOf(data)
            var result = GHOSTTY_CLIPBOARD_WRITE_RESULT_DENIED
            if sink.allowsClipboardWrite {
                let contents = UnsafeBufferPointer(start: write.pointee.contents, count: write.pointee.contents_len)
                if let text = contents.first(where: { $0.mime.len == 0 || String($0.mime).hasPrefix("text/plain") }) {
                    sink.events.append(.clipboardWrite(String(text.data)))
                    result = GHOSTTY_CLIPBOARD_WRITE_RESULT_SUCCESS
                } else {
                    result = GHOSTTY_CLIPBOARD_WRITE_RESULT_UNSUPPORTED
                }
            }
            var answer = GhosttyClipboardWriteReply(size: MemoryLayout<GhosttyClipboardWriteReply>.size, result: result, remember: false)
            reply(write, &answer)
        }
        set(GHOSTTY_TERMINAL_OPT_CLIPBOARD_WRITE, clipboard)
        let size: GhosttyTerminalSizeFn = { _, data, out in
            out?.pointee = sinkOf(data).size
            return true
        }
        set(GHOSTTY_TERMINAL_OPT_SIZE, size)
        let scheme: GhosttyTerminalColorSchemeFn = { _, data, out in
            out?.pointee = sinkOf(data).isDark ? GHOSTTY_COLOR_SCHEME_DARK : GHOSTTY_COLOR_SCHEME_LIGHT
            return true
        }
        set(GHOSTTY_TERMINAL_OPT_COLOR_SCHEME, scheme)
        let version: GhosttyTerminalXtversionFn = { _, data in
            let text = sinkOf(data).version
            return GhosttyString(ptr: text.baseAddress, len: text.count)
        }
        set(GHOSTTY_TERMINAL_OPT_XTVERSION, version)
        var name = "xterm-256color"
        name.withUTF8 {
            var value = GhosttyString(ptr: $0.baseAddress, len: $0.count)
            _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_TERMINFO_NAME, &value)
        }
    }
}

private func sinkOf(_ data: UnsafeMutableRawPointer?) -> TerminalEngine.Sink {
    Unmanaged<TerminalEngine.Sink>.fromOpaque(data!).takeUnretainedValue()
}

extension String {
    fileprivate init(_ value: GhosttyString) {
        self.init(decoding: UnsafeBufferPointer(start: value.ptr, count: value.ptr == nil ? 0 : value.len), as: UTF8.self)
    }
}

extension ScreenColor {
    fileprivate init(_ color: GhosttyStyleColor) {
        switch UInt32(color.tag) {
        case GHOSTTY_STYLE_COLOR_PALETTE.rawValue: self = .palette(color.value.palette)
        case GHOSTTY_STYLE_COLOR_RGB.rawValue: self = .rgb(color.value.rgb.r, color.value.rgb.g, color.value.rgb.b)
        default: self = .standard
        }
    }
}

extension ScreenStyle {
    fileprivate init(_ style: GhosttyStyle) {
        // The engine's first eight flags are in Mint's order; the underline kind follows them.
        var flags = Flags(rawValue: style.flags & 0xFF)
        if style.flags & 0x700 != 0 { flags.insert(.underline) }
        self.init(text: ScreenColor(style.fg_color), background: ScreenColor(style.bg_color), flags: flags)
    }
}
