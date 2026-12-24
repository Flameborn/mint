import CoreGraphics

/// How the panes of a window are laid out: a pane, or a row or column of parts that are laid out in turn.
public indirect enum PaneTree<ID: Hashable> {
    case pane(ID)
    case group(isRow: Bool, parts: [Part])

    public struct Part {
        public var tree: PaneTree
        /// Of the group's length; all of a group add up to 1.
        public var share: Double
        public init(_ tree: PaneTree, _ share: Double) { self.tree = tree; self.share = share }
    }

    public enum Direction: Sendable { case left, right, up, down }

    /// The line between two parts of a group, which can be moved.
    public struct Divider: Equatable {
        public var frame: CGRect
        /// Which part to take from the top to get to the group.
        public var path: [Int]
        /// Between this part and the next.
        public var index: Int
        public var isRow: Bool
        /// Of the group, without the gaps.
        public var length: Double
    }

    /// In reading order.
    public var panes: [ID] {
        switch self {
        case .pane(let id): [id]
        case .group(_, let parts): parts.flatMap(\.tree.panes)
        }
    }

    public func map<Other: Hashable>(_ change: (ID) throws -> Other) rethrows -> PaneTree<Other> {
        switch self {
        case .pane(let id): .pane(try change(id))
        case .group(let isRow, let parts): .group(isRow: isRow, parts: try parts.map { .init(try $0.tree.map(change), $0.share) })
        }
    }

    // MARK: Changing

    /// `new` gets half of the room of `id`, to its right or below it.
    public mutating func split(_ id: ID, isRow: Bool, new: ID) {
        switch self {
        case .pane(let own):
            if own == id { self = .group(isRow: isRow, parts: [Part(self, 0.5), Part(.pane(new), 0.5)]) }
        case .group(let direction, var parts):
            // In a group of the same direction it becomes one more part, so that dividers stay simple.
            if direction == isRow, let index = parts.firstIndex(where: { if case .pane(id) = $0.tree { true } else { false } }) {
                parts[index].share /= 2
                parts.insert(Part(.pane(new), parts[index].share), at: index + 1)
            } else {
                for index in parts.indices { parts[index].tree.split(id, isRow: isRow, new: new) }
            }
            self = .group(isRow: direction, parts: parts)
        }
    }

    /// The parts next to it get its room. Nil when it was the last.
    public func removing(_ id: ID) -> PaneTree? {
        switch self {
        case .pane(let own): return own == id ? nil : self
        case .group(let isRow, let parts):
            var left: [Part] = [], free = 0.0
            for part in parts {
                if let tree = part.tree.removing(id) {
                    // What is left of a group in the same direction joins this one.
                    if case .group(isRow, let inner) = tree { left += inner.map { Part($0.tree, $0.share * part.share) } } else { left.append(Part(tree, part.share)) }
                } else { free += part.share }
            }
            if left.count < 2 { return left.first?.tree }
            return .group(isRow: isRow, parts: left.map { Part($0.tree, $0.share / (1 - free)) })
        }
    }

    /// No part gets smaller than this.
    private static var least: Double { 0.05 }

    /// Moves a divider by a share of its group.
    public mutating func move(_ path: [Int], _ index: Int, by share: Double) {
        guard case .group(let isRow, var parts) = self else { return }
        if let first = path.first {
            guard parts.indices.contains(first) else { return }
            parts[first].tree.move(Array(path.dropFirst()), index, by: share)
        } else {
            guard index >= 0, index + 1 < parts.count else { return }
            let low = min(0, Self.least - parts[index].share), high = max(0, parts[index + 1].share - Self.least)
            let share = min(max(share, low), high)
            parts[index].share += share
            parts[index + 1].share -= share
        }
        self = .group(isRow: isRow, parts: parts)
    }

    /// The divider that a pane has on its right (or bottom), else on its left (or top).
    public func divider(of id: ID, isRow: Bool) -> (path: [Int], index: Int)? {
        guard case .group(let direction, let parts) = self, let at = parts.firstIndex(where: { $0.tree.panes.contains(id) }) else { return nil }
        // The nearest one, so further in first.
        if let inner = parts[at].tree.divider(of: id, isRow: isRow) { return ([at] + inner.path, inner.index) }
        return direction == isRow ? ([], at + 1 < parts.count ? at : at - 1) : nil
    }

    // MARK: Places

    /// Where everything is; y grows downwards.
    public func frames(in area: CGRect, gap: Double) -> (panes: [ID: CGRect], dividers: [Divider]) {
        var panes: [ID: CGRect] = [:], dividers: [Divider] = []
        place(in: area, gap, [], &panes, &dividers)
        return (panes, dividers)
    }

    private func place(in area: CGRect, _ gap: Double, _ path: [Int], _ panes: inout [ID: CGRect], _ dividers: inout [Divider]) {
        switch self {
        case .pane(let id): panes[id] = area
        case .group(let isRow, let parts):
            let whole = isRow ? area.width : area.height, length = max(0, whole - gap * Double(parts.count - 1))
            var start = isRow ? area.minX : area.minY, shares = 0.0
            let first = start
            for (index, part) in parts.enumerated() {
                shares += part.share
                // From the sum, so that rounding does not add up; the last one takes what is left.
                let end = index == parts.count - 1 ? first + whole : (first + length * shares + gap * Double(index)).rounded()
                let size = max(0, end - start)
                part.tree.place(in: isRow ? CGRect(x: start, y: area.minY, width: size, height: area.height) : CGRect(x: area.minX, y: start, width: area.width, height: size),
                                gap, path + [index], &panes, &dividers)
                if index < parts.count - 1 {
                    dividers.append(Divider(frame: isRow ? CGRect(x: end, y: area.minY, width: gap, height: area.height) : CGRect(x: area.minX, y: end, width: area.width, height: gap),
                                            path: path, index: index, isRow: isRow, length: length))
                }
                start = end + gap
            }
        }
    }

    /// The pane next to `id` on that side: the nearest, and of several the one across from its middle.
    public func neighbor(of id: ID, _ direction: Direction) -> ID? {
        let frames = frames(in: CGRect(x: 0, y: 0, width: 10_000, height: 10_000), gap: 0).panes
        guard let own = frames[id] else { return nil }
        let isRow = direction == .left || direction == .right
        func distance(_ other: CGRect) -> Double {
            switch direction {
            case .left: own.minX - other.maxX
            case .right: other.minX - own.maxX
            case .up: own.minY - other.maxY
            case .down: other.minY - own.maxY
            }
        }
        func aside(_ other: CGRect) -> Double {
            let middle = isRow ? own.midY : own.midX, low = isRow ? other.minY : other.minX, high = isRow ? other.maxY : other.maxX
            return max(low - middle, middle - high, 0)
        }
        // In reading order, so that the answer is always the same one.
        return panes.filter { $0 != id && distance(frames[$0]!) >= -1 }.min {
            let a = frames[$0]!, b = frames[$1]!
            return (aside(a), distance(a)) < (aside(b), distance(b))
        }
    }
}

extension PaneTree: Equatable {}
extension PaneTree.Part: Equatable {}
extension PaneTree: Sendable where ID: Sendable {}
extension PaneTree.Part: Sendable where ID: Sendable {}
extension PaneTree: Codable where ID: Codable {}
extension PaneTree.Part: Codable where ID: Codable {}
