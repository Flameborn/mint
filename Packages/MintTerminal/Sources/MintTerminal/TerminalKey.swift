import Foundation

/// A key press as the encoder needs it, independent of AppKit.
public struct TerminalKey: Sendable {
    public struct Modifiers: OptionSet, Sendable {
        public let rawValue: UInt16
        public init(rawValue: UInt16) { self.rawValue = rawValue }
        public static let shift = Modifiers(rawValue: 1 << 0)
        public static let control = Modifiers(rawValue: 1 << 1)
        public static let option = Modifiers(rawValue: 1 << 2)
        public static let command = Modifiers(rawValue: 1 << 3)
        public static let capsLock = Modifiers(rawValue: 1 << 4)
        /// Together with `option`: the right one.
        public static let rightOption = Modifiers(rawValue: 1 << 8)
    }

    /// The engine's number of a physical key (GhosttyKey).
    public struct Code: Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let unidentified = Code(rawValue: 0)
    }

    public var code: Code
    public var modifiers: Modifiers
    /// Modifiers that already went into `text` (Shift in "A", Option in "@").
    public var consumed: Modifiers
    public var text: String
    /// The character without any modifier.
    public var unshifted: Unicode.Scalar?
    public var isRepeat: Bool
    public var isRelease: Bool

    public init(code: Code, modifiers: Modifiers = [], consumed: Modifiers = [], text: String = "",
                unshifted: Unicode.Scalar? = nil, isRepeat: Bool = false, isRelease: Bool = false) {
        self.code = code
        self.modifiers = modifiers
        self.consumed = consumed
        self.text = text
        self.unshifted = unshifted
        self.isRepeat = isRepeat
        self.isRelease = isRelease
    }

    /// The physical key of a Mac virtual key code (Carbon's kVK_ values).
    public static func code(macKeyCode: UInt16) -> Code { Code(rawValue: macKeys[macKeyCode] ?? 0) }

    /// kVK code: GhosttyKey value (ghostty/vt/key/event.h; the values are part of its stable ABI).
    private static let macKeys: [UInt16: Int] = [
        0x00: 20, 0x0B: 21, 0x08: 22, 0x02: 23, 0x0E: 24, 0x03: 25, 0x05: 26, 0x04: 27, 0x22: 28, 0x26: 29, // A-J
        0x28: 30, 0x25: 31, 0x2E: 32, 0x2D: 33, 0x1F: 34, 0x23: 35, 0x0C: 36, 0x0F: 37, 0x01: 38, 0x11: 39, // K-T
        0x20: 40, 0x09: 41, 0x0D: 42, 0x07: 43, 0x10: 44, 0x06: 45, // U-Z
        0x1D: 6, 0x12: 7, 0x13: 8, 0x14: 9, 0x15: 10, 0x17: 11, 0x16: 12, 0x1A: 13, 0x1C: 14, 0x19: 15, // 0-9
        0x32: 1, 0x2A: 2, 0x21: 3, 0x1E: 4, 0x2B: 5, 0x18: 16, 0x0A: 17, 0x5E: 18, 0x5D: 19, // ` \ [ ] , = and ISO, JIS keys
        0x1B: 46, 0x2F: 47, 0x27: 48, 0x29: 49, 0x2C: 50, // - . ' ; /
        0x33: 53, 0x24: 58, 0x31: 63, 0x30: 64, 0x35: 120, // Backspace Return Space Tab Escape
        0x75: 68, 0x77: 69, 0x72: 72, 0x73: 71, 0x79: 73, 0x74: 74, // Delete End Insert (Help) Home PageDown PageUp
        0x7D: 75, 0x7B: 76, 0x7C: 77, 0x7E: 78, // arrows
        0x52: 80, 0x53: 81, 0x54: 82, 0x55: 83, 0x56: 84, 0x57: 85, 0x58: 86, 0x59: 87, 0x5B: 88, 0x5C: 89, // numpad 0-9
        0x45: 90, 0x47: 92, 0x5F: 94, 0x41: 95, 0x4B: 96, 0x4C: 97, 0x51: 98, 0x43: 104, 0x4E: 107, // numpad + clear , . / enter = * -
        0x7A: 121, 0x78: 122, 0x63: 123, 0x76: 124, 0x60: 125, 0x61: 126, 0x62: 127, 0x64: 128, 0x65: 129, 0x6D: 130, // F1-F10
        0x67: 131, 0x6F: 132, 0x69: 133, 0x6B: 134, 0x71: 135, 0x6A: 136, 0x40: 137, 0x4F: 138, 0x50: 139, 0x5A: 140, // F11-F20
    ]
}
