import Carbon.HIToolbox
import MintCore

/// The keys that work while another app is in front (`KeyLayer.everywhere`). macOS keeps them from
/// the app that has the keys; no permission is needed.
@MainActor
public final class GlobalKeys {
    private let commands: MintCommands
    private let run: (CommandID) -> Void
    private var registered: [(key: EventHotKeyRef, command: CommandID)?] = []
    private var handler: EventHandlerRef?
    private var observer: (any NSObjectProtocol)?

    public init(commands: MintCommands, run: @escaping (CommandID) -> Void) {
        self.commands = commands
        self.run = run
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var id = EventHotKeyID()
            guard let context, GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                                 MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr else { return OSStatus(eventNotHandledErr) }
            let keys = Unmanaged<GlobalKeys>.fromOpaque(context).takeUnretainedValue(), number = Int(id.id)
            MainActor.assumeIsolated {
                if keys.registered.indices.contains(number), let command = keys.registered[number]?.command { keys.run(command) }
            }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        // A key is meant by what it types, so its place changes with the layout.
        observer = DistributedNotificationCenter.default().addObserver(forName: .init(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.update() }
        }
    }

    isolated deinit {
        removeAll()
        if let handler { RemoveEventHandler(handler) }
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
    }

    /// Takes the keys as they are bound now, and returns those macOS refused.
    @discardableResult
    public func update() -> [KeyChord] {
        removeAll()
        var refused: [KeyChord] = []
        for command in commands.allCommands where command.worksEverywhere {
            for chord in commands.chords(for: command.id, layer: .everywhere) {
                var key: EventHotKeyRef?
                if Self.isAllowed(chord), let code = Self.keyCode(chord.key),
                   RegisterEventHotKey(code, Self.modifiers(chord.modifiers), EventHotKeyID(signature: 0x4D49_4E54, id: UInt32(registered.count)),
                                       GetApplicationEventTarget(), 0, &key) == noErr, let key {
                    registered.append((key, command.id))
                } else {
                    refused.append(chord)
                }
            }
        }
        return refused
    }

    private func removeAll() {
        for case let item? in registered { UnregisterEventHotKey(item.key) }
        registered = []
    }

    /// A bare letter would be taken away from the whole Mac.
    static func isAllowed(_ chord: KeyChord) -> Bool {
        if case .function = chord.key { return true }
        return !chord.modifiers.isDisjoint(with: [.command, .control, .option])
    }

    static func modifiers(_ modifiers: KeyChord.Modifiers) -> UInt32 {
        var flags = 0
        if modifiers.contains(.command) { flags |= cmdKey }
        if modifiers.contains(.option) { flags |= optionKey }
        if modifiers.contains(.control) { flags |= controlKey }
        if modifiers.contains(.shift) { flags |= shiftKey }
        return UInt32(flags)
    }

    /// Where a key is. Characters are looked up in the layout in use, then in the one macOS uses for
    /// Latin letters when that has none (Greek, Russian).
    static func keyCode(_ key: KeyChord.Key) -> UInt32? {
        if case .character(let character) = key {
            // Each is taken once: a lazy list would run this again and release the layout too often.
            let current = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()
            if let code = current.flatMap({ keyCode(typing: character, in: $0) }) { return code }
            let latin = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()
            return latin.flatMap { keyCode(typing: character, in: $0) }
        }
        if case .numpad(let name) = key { return KeyChord.numpad.first { $0.value == name }.map { UInt32($0.key) } }
        let code: Int? = switch key {
        case .tab: kVK_Tab
        case .enter: kVK_Return
        case .backspace: kVK_Delete
        case .forwardDelete: kVK_ForwardDelete
        case .space: kVK_Space
        case .escape: kVK_Escape
        case .up: kVK_UpArrow
        case .down: kVK_DownArrow
        case .left: kVK_LeftArrow
        case .right: kVK_RightArrow
        case .home: kVK_Home
        case .end: kVK_End
        case .pageUp: kVK_PageUp
        case .pageDown: kVK_PageDown
        case .function(let n): functionKeys.indices.contains(n - 1) ? functionKeys[n - 1] : nil
        case .character, .numpad: nil
        }
        return code.map(UInt32.init)
    }

    private static let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                                       kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]

    /// What a key types with Shift in the layout in use.
    static func shiftedText(_ code: UInt16) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(), let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData),
              let bytes = CFDataGetBytePtr(Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()) else { return nil }
        return bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { layout in
            var dead: UInt32 = 0, count = 0, text = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), UInt32(shiftKey >> 8), UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, text.count, &count, &text)
            return status == noErr && count > 0 ? String(utf16CodeUnits: text, count: count) : nil
        }
    }

    static func keyCode(typing character: String, in source: TISInputSource) -> UInt32? {
        guard let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        return bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { layout in
            (UInt16(0)..<128).first { code in
                guard KeyChord.numpad[code] == nil else { return false }
                var dead: UInt32 = 0, count = 0, text = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                            &dead, text.count, &count, &text)
                return status == noErr && count > 0 && String(utf16CodeUnits: text, count: count).lowercased() == character
            }
        }.map(UInt32.init)
    }
}
