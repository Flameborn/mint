import Foundation

/// How tmux divides a window, in cells: "b25d,80x24,0,0{40x24,0,0,0,39x24,41,0,1}".
public struct TmuxLayout: Equatable, Sendable {
    public indirect enum Shape: Equatable, Sendable {
        case pane(Int)
        case group(isRow: Bool, [TmuxLayout])
    }

    public var columns: Int
    public var rows: Int
    public var shape: Shape

    /// In reading order.
    public var panes: [(id: Int, columns: Int, rows: Int)] {
        switch shape {
        case .pane(let id): [(id, columns, rows)]
        case .group(_, let parts): parts.flatMap(\.panes)
        }
    }

    public init?(_ text: some StringProtocol) {
        // First a checksum. Everything here comes from a program, so nothing is taken for granted.
        guard let comma = text.firstIndex(of: ",") else { return nil }
        var rest = Substring(text[text.index(after: comma)...])
        guard let layout = Self.read(&rest, depth: 0), rest.isEmpty else { return nil }
        let ids = layout.panes.map(\.id)
        guard ids.count <= 200, Set(ids).count == ids.count else { return nil }
        self = layout
    }

    private init(columns: Int, rows: Int, shape: Shape) {
        self.columns = columns
        self.rows = rows
        self.shape = shape
    }

    private static func read(_ text: inout Substring, depth: Int) -> TmuxLayout? {
        func number(_ end: Character?) -> Int? {
            let digits = text.prefix { $0.isASCII && $0.isNumber }
            guard !digits.isEmpty, digits.count < 10 else { return nil }
            text.removeFirst(digits.count)
            if let end {
                guard text.first == end else { return nil }
                text.removeFirst()
            }
            return Int(digits)
        }
        guard depth < 50, let columns = number("x"), let rows = number(","), number(",") != nil, number(nil) != nil,
              (1...10_000).contains(columns), (1...10_000).contains(rows), let next = text.popFirst() else { return nil }
        if next == "," { return number(nil).map { TmuxLayout(columns: columns, rows: rows, shape: .pane($0)) } }
        guard next == "{" || next == "[" else { return nil }
        var parts: [TmuxLayout] = []
        while let part = read(&text, depth: depth + 1) {
            parts.append(part)
            switch text.popFirst() {
            case ",": continue
            case next == "{" ? "}" : "]": return parts.count < 2 ? nil : TmuxLayout(columns: columns, rows: rows, shape: .group(isRow: next == "{", parts))
            default: return nil
            }
        }
        return nil
    }
}
