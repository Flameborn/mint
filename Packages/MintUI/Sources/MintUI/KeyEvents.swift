import AppKit
import MintCore
import MintReader
import MintTerminal

extension KeyChord {
    /// Translates an AppKit key event; nil for keys Mint doesn't bind (bare modifiers).
    init?(event: NSEvent) {
        let flags = event.modifierFlags
        var mods: Modifiers = []
        if flags.contains(.command) { mods.insert(.command) }
        if flags.contains(.option) { mods.insert(.option) }
        if flags.contains(.control) { mods.insert(.control) }
        if flags.contains(.shift) { mods.insert(.shift) }

        // The numeric keypad by position, whatever the layout puts on it. Its Enter and Clear are
        // told apart from Return and Escape only by their key codes.
        if let name = Self.numpad[event.keyCode] {
            self.init(.numpad(name), mods)
            return
        }
        guard let raw = event.charactersIgnoringModifiers, let rawScalar = raw.unicodeScalars.first else { return nil }
        // charactersIgnoringModifiers still applies Shift (Shift+. gives ">"), so bind on the unshifted key.
        let isSpecialKey = (0xF700...0xF8FF).contains(rawScalar.value)
        let chars = isSpecialKey ? raw : (event.characters(byApplyingModifiers: []) ?? raw)
        guard let scalar = chars.unicodeScalars.first else { return nil }
        let key: Key
        switch Int(scalar.value) {
        case NSF1FunctionKey...NSF35FunctionKey: key = .function(Int(scalar.value) - NSF1FunctionKey + 1)
        case NSUpArrowFunctionKey: key = .up
        case NSDownArrowFunctionKey: key = .down
        case NSLeftArrowFunctionKey: key = .left
        case NSRightArrowFunctionKey: key = .right
        case NSHomeFunctionKey: key = .home
        case NSEndFunctionKey: key = .end
        case NSPageUpFunctionKey: key = .pageUp
        case NSPageDownFunctionKey: key = .pageDown
        case NSDeleteFunctionKey: key = .forwardDelete
        case 0x09, 0x19: key = .tab
        case 0x0D, 0x03: key = .enter
        case 0x7F, 0x08: key = .backspace
        case 0x1B: key = .escape
        case 0x20: key = .space
        default:
            if CharacterSet.controlCharacters.contains(scalar) { return nil }
            key = .character(chars)
        }
        self.init(key, mods)
    }

    static let numpad: [UInt16: String] = [
        0x52: "0", 0x53: "1", 0x54: "2", 0x55: "3", 0x56: "4", 0x57: "5", 0x58: "6", 0x59: "7", 0x5B: "8", 0x5C: "9",
        0x41: ".", 0x43: "*", 0x45: "+", 0x47: "clear", 0x4B: "/", 0x4C: "enter", 0x4E: "-", 0x51: "=",
    ]
}

extension TerminalKey {
    init(event: NSEvent, text: String? = nil) {
        let flags = event.modifierFlags
        var mods: Modifiers = []
        if flags.contains(.shift) { mods.insert(.shift) }
        if flags.contains(.control) { mods.insert(.control) }
        if flags.contains(.command) { mods.insert(.command) }
        if flags.contains(.capsLock) { mods.insert(.capsLock) }
        if flags.contains(.option) {
            mods.insert(.option)
            if flags.rawValue & UInt(NX_DEVICERALTKEYMASK) != 0 { mods.insert(.rightOption) }
        }
        let unshifted = event.characters(byApplyingModifiers: [])?.unicodeScalars.first
        func isPrintable(_ s: Unicode.Scalar) -> Bool { s.value >= 0x20 && s.value != 0x7F && !(0xF700...0xF8FF).contains(s.value) }
        var typed = text ?? ""
        if let first = typed.unicodeScalars.first, !isPrintable(first) { typed = "" }
        self.init(code: Self.code(macKeyCode: event.keyCode), modifiers: mods,
                  consumed: typed.isEmpty ? [] : mods.intersection([.shift, .option]), text: typed,
                  unshifted: unshifted.flatMap { isPrintable($0) ? $0 : nil },
                  isRepeat: event.type == .keyDown && event.isARepeat, isRelease: event.type == .keyUp)
    }
}

extension TerminalKey {
    /// As if the key was pressed, with Option as Alt.
    @MainActor init(chord: KeyChord) {
        var mods: Modifiers = []
        if chord.modifiers.contains(.shift) { mods.insert(.shift) }
        if chord.modifiers.contains(.control) { mods.insert(.control) }
        if chord.modifiers.contains(.command) { mods.insert(.command) }
        if chord.modifiers.contains(.option) { mods.insert(.option) }
        let mac = GlobalKeys.keyCode(chord.key).map(UInt16.init), code = mac.map(Self.code(macKeyCode:)) ?? .unidentified
        let plain: String? = switch chord.key {
        case .character(let character): character
        case .space: " "
        case .numpad(let name): name.count == 1 ? name : nil
        default: nil
        }
        guard let plain else { self.init(code: code, modifiers: mods); return }
        let isShifted = chord.modifiers.contains(.shift)
        let text = isShifted ? mac.flatMap(GlobalKeys.shiftedText) ?? plain.uppercased() : plain
        self.init(code: code, modifiers: mods, consumed: isShifted ? .shift : [], text: chord.modifiers.contains(.control) ? "" : text, unshifted: plain.unicodeScalars.first)
    }
}

extension KeyKind {
    init(_ chord: KeyChord?) {
        guard let chord else { self = .other; return }
        let byWord = chord.modifiers.contains(.option) || chord.modifiers.contains(.control)
        switch chord.key {
        case .left: self = byWord ? .wordLeft : .left
        case .right: self = byWord ? .wordRight : .right
        case .up: self = .up
        case .down: self = .down
        case .home: self = .home
        case .end: self = .end
        case .tab: self = .tab
        case .enter: self = .enter
        case .backspace: self = byWord ? .other : .backspace
        case .forwardDelete: self = .forwardDelete
        case .space, .character, .numpad: self = chord.modifiers.subtracting([.shift, .option]).isEmpty ? .character : .other
        default: self = .other
        }
    }
}
