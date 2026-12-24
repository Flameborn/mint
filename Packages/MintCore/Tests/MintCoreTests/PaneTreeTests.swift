import Foundation
@testable import MintCore
import Testing

struct PaneTreeTests {
    private let area = CGRect(x: 0, y: 0, width: 1000, height: 600)

    /// 1 on the left, 2 over 3 on the right.
    private var tree: PaneTree<Int> {
        var t = PaneTree.pane(1)
        t.split(1, isRow: true, new: 2)
        t.split(2, isRow: false, new: 3)
        return t
    }

    @Test func panesFillTheWindow() {
        let frames = tree.frames(in: area, gap: 10)
        #expect(tree.panes == [1, 2, 3])
        #expect(frames.panes == [1: CGRect(x: 0, y: 0, width: 495, height: 600), 2: CGRect(x: 505, y: 0, width: 495, height: 295), 3: CGRect(x: 505, y: 305, width: 495, height: 295)])
        #expect(frames.dividers.map(\.isRow) == [true, false] || frames.dividers.map(\.isRow) == [false, true])
        // A third in the same row does not nest.
        var row = PaneTree.pane(1)
        row.split(1, isRow: true, new: 2)
        row.split(1, isRow: true, new: 3)
        guard case .group(true, let parts) = row else { return #expect(Bool(false)) }
        #expect(row.panes == [1, 3, 2] && parts.map(\.share) == [0.25, 0.25, 0.5])
    }

    @Test func neighbours() {
        #expect(tree.neighbor(of: 1, .right) == 2 && tree.neighbor(of: 2, .left) == 1 && tree.neighbor(of: 3, .left) == 1)
        #expect(tree.neighbor(of: 2, .down) == 3 && tree.neighbor(of: 3, .up) == 2)
        #expect(tree.neighbor(of: 1, .left) == nil && tree.neighbor(of: 1, .down) == nil && tree.neighbor(of: 3, .right) == nil)
        #expect(tree.neighbor(of: 2, .up) == nil)
    }

    @Test func removing() {
        #expect(tree.removing(1) == .group(isRow: false, parts: [.init(.pane(2), 0.5), .init(.pane(3), 0.5)]))
        #expect(tree.removing(3) == .group(isRow: true, parts: [.init(.pane(1), 0.5), .init(.pane(2), 0.5)]))
        #expect(PaneTree.pane(1).removing(1) == nil)
        // Taking 5 away leaves a row in a row, which becomes one.
        var t = tree
        t.split(3, isRow: true, new: 4)
        guard case .group(true, let parts)? = t.removing(2) else { return #expect(Bool(false)) }
        #expect(parts.map(\.tree.panes) == [[1], [3], [4]] && parts.map(\.share) == [0.5, 0.25, 0.25])
    }

    @Test func dividersMoveAndKeepARest() {
        var t = tree
        let inner = t.divider(of: 3, isRow: false)!, outer = t.divider(of: 3, isRow: true)!
        #expect(inner.path == [1] && inner.index == 0 && outer.path == [] && outer.index == 0)
        #expect(PaneTree.pane(1).divider(of: 1, isRow: true) == nil)
        t.move(outer.path, outer.index, by: 0.1)
        t.move(inner.path, inner.index, by: -5)
        let frames = t.frames(in: area, gap: 0).panes
        #expect(frames[1]?.width == 600 && frames[2]?.height == 30 && frames[3]?.height == 570)
        t.move([7], 3, by: 1)
        #expect(t.panes == [1, 2, 3])
    }

    @Test func canBeSaved() throws {
        let saved = tree.map { $0 == 2 ? "" : "/folder \($0)" }
        #expect(try JSONDecoder().decode(PaneTree<String>.self, from: JSONEncoder().encode(saved)) == saved)
    }
}
