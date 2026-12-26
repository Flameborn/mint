import AppKit
import MintCore
import MintTerminal

/// The arithmetic between tmux's cells and Mint's points. tmux has one cell between two panes; Mint has
/// a thin line there, and a margin in each pane.
@MainActor
struct TmuxRoom {
    let cell: CGSize
    let margins: Double
    let gap: Double

    /// In points, along the row or the column.
    func length(_ layout: TmuxLayout, isRow: Bool) -> Double {
        guard case .group(let direction, let parts) = layout.shape else {
            return Double(isRow ? layout.columns : layout.rows) * (isRow ? cell.width : cell.height) + margins
        }
        let all = parts.map { length($0, isRow: isRow) }
        return direction == isRow ? all.reduce(0, +) + gap * Double(parts.count - 1) : all.max() ?? 0
    }

    /// What a layout needs beside its cells: more for margins, less for the cells between panes.
    private func extra(_ layout: TmuxLayout, isRow: Bool) -> Double {
        guard case .group(let direction, let parts) = layout.shape else { return margins }
        let all = parts.map { extra($0, isRow: isRow) }
        return direction == isRow ? all.reduce(0, +) + (gap - (isRow ? cell.width : cell.height)) * Double(parts.count - 1) : all.max() ?? 0
    }

    func size(_ layout: TmuxLayout?, in room: CGSize) -> (columns: Int, rows: Int) {
        let wide = layout.map { extra($0, isRow: true) } ?? margins, high = layout.map { extra($0, isRow: false) } ?? margins
        // tmux takes no window smaller than a few cells.
        return (max(10, Int((room.width - wide) / cell.width)), max(4, Int((room.height - high) / cell.height)))
    }

    func tree<ID: Hashable>(_ layout: TmuxLayout, _ id: (Int) -> ID) -> PaneTree<ID> {
        switch layout.shape {
        case .pane(let pane): return .pane(id(pane))
        case .group(let isRow, let parts):
            let lengths = parts.map { length($0, isRow: isRow) }, whole = lengths.reduce(0, +)
            return .group(isRow: isRow, parts: zip(parts, lengths).map { .init(tree($0, id), $1 / whole) })
        }
    }
}
