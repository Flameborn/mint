import CoreGraphics
import Foundation

/// A picture on the screen or in the scrollback.
public struct TerminalImage: Sendable, Equatable {
    public var id: UInt32
    /// Only iTerm2's protocol tells one.
    public var name: String?
    /// In pixels.
    public var width: Int
    public var height: Int
    /// It moves. Known only of iTerm2's protocol.
    public var isAnimated = false
    /// The cells it covers, in rows of the whole buffer; nil when it stands where its placeholder characters are.
    public var rows: Range<Int>?
    public var columns: Range<Int>?

    public init(id: UInt32, name: String? = nil, width: Int, height: Int, rows: Range<Int>? = nil, columns: Range<Int>? = nil) {
        self.id = id
        self.name = name
        self.width = width
        self.height = height
        self.rows = rows
        self.columns = columns
    }

    /// "Image, photo.png, 800 by 600", "Animated image, cat.gif, 200 by 100".
    public var title: String { ([isAnimated ? "Animated image" : "Image", name].compactMap(\.self) + ["\(width) by \(height)"]).joined(separator: ", ") }
}
