import Foundation
import MintCore

/// An area with a background of its own, such as a dialog drawn over the rest of a program, that
/// holds an item in yet another background. Inside it, the panel's background highlights nothing.
struct Panel: Equatable {
    struct Ground: Equatable {
        var color: ScreenColor
        var isInverse: Bool

        init(_ style: ScreenStyle) {
            color = style.background
            isInverse = style.flags.contains(.inverse)
        }
    }

    private struct Stretch {
        var columns: Range<Int>
        var ground: Ground
    }

    var region: ScreenRegion
    var ground: Ground

    /// The smallest one around a place.
    static func around(row: Int, column: Int, in panels: [Panel]) -> Panel? {
        panels.filter { $0.region.contains(row: row, column: column) }
            .min { $0.region.rows.count * $0.region.columns.count < $1.region.rows.count * $1.region.columns.count }
    }

    /// Found by their items: right above or below one, the panel's background goes on over at least
    /// the item's width, and there is more of it than of the item's.
    static func all(in screen: ScreenSnapshot, plain: ScreenColor) -> [Panel] {
        let rows = screen.rows.map { stretches($0, plain) }
        var result: [Panel] = []
        for (row, items) in rows.enumerated() {
            for item in items {
                for next in [row - 1, row + 1] {
                    guard let panel = rows[safe: next]?.first(where: {
                        $0.ground != item.ground && $0.columns.lowerBound <= item.columns.lowerBound && $0.columns.upperBound >= item.columns.upperBound
                    }), item.columns.count * 2 >= panel.columns.count,
                    !result.contains(where: { $0.ground == panel.ground && $0.region.columns == panel.columns && $0.region.rows.contains(row) }) else { continue }
                    /// How much of the panel's width has this background in a row.
                    func width(_ ground: Ground, _ row: Int) -> Int {
                        rows[row].filter { $0.ground == ground }.reduce(0) { $0 + $1.columns.clamped(to: panel.columns).count }
                    }
                    func belongs(_ row: Int) -> Bool { rows.indices.contains(row) && (width(panel.ground, row) > 0 || width(item.ground, row) > 0) }
                    var top = min(row, next), bottom = max(row, next) + 1
                    while belongs(top - 1) { top -= 1 }
                    while belongs(bottom) { bottom += 1 }
                    let own = (top..<bottom).count { width(panel.ground, $0) * 2 > panel.columns.count }
                    let others = (top..<bottom).count { width(item.ground, $0) * 2 >= item.columns.count }
                    guard own >= 3, own > others else { continue }
                    result.append(Panel(region: ScreenRegion(rows: top..<bottom, columns: panel.columns), ground: panel.ground))
                }
            }
        }
        return result
    }

    /// The parts of a row that have one background other than the plain one.
    private static func stretches(_ row: ScreenRow, _ plain: ScreenColor) -> [Stretch] {
        var result: [Stretch] = []
        for (column, cell) in row.cells.enumerated() where cell.style.isHighlighted(on: plain) {
            let ground = Ground(cell.style)
            if let last = result.last, last.columns.upperBound == column, last.ground == ground {
                result[result.count - 1].columns = last.columns.lowerBound..<column + 1
            } else {
                result.append(Stretch(columns: column..<column + 1, ground: ground))
            }
        }
        return result
    }
}

extension ScreenSnapshot {
    /// The panel with the cursor in it, such as an open dialog.
    var panelAtCursor: Panel? {
        guard cursorIsVisible else { return nil }
        return Panel.around(row: cursorRow, column: cursorColumn, in: Panel.all(in: self, plain: plainBackground))
    }
}
