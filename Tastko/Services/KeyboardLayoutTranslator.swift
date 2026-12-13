import Carbon
import Observation

// MARK: - KeyboardKeyLabel
nonisolated struct KeyboardKeyLabel: Equatable {
    let title: String
    let isDeadKey: Bool
}

// MARK: - KeyboardLayoutTranslator
@Observable
@MainActor
final class KeyboardLayoutTranslator {
    private var layoutData: CFData?
    @ObservationIgnored private var sourceID: String?
    private var keyboardType: UInt32 = 0
    @ObservationIgnored private var cache: [KeyStroke: KeyboardKeyLabel?] = [:]

    // MARK: - Source
    func refresh() {
        setSource(
            TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
            keyboardType: UInt32(LMGetKbdType())
        )
    }

    func setSource(_ source: TISInputSource?, keyboardType: UInt32) {
        let id = source.flatMap { source in
            TISGetInputSourceProperty(source, kTISPropertyInputSourceID).map {
                Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String
            }
        }
        let data = source.flatMap { source in
            TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData).map {
                Unmanaged<CFData>.fromOpaque($0).takeUnretainedValue()
            }
        }
        let sameData: Bool
        if let lhs = data, let rhs = layoutData {
            sameData = lhs === rhs || (id != nil && id == sourceID) || lhs == rhs
        }
        else {
            sameData = data == nil && layoutData == nil
        }
        guard id != sourceID || self.keyboardType != keyboardType || !sameData else {
            return
        }
        cache.removeAll(keepingCapacity: true)
        sourceID = id
        layoutData = data
        self.keyboardType = keyboardType
    }

    // MARK: - Labels
    func label(for stroke: KeyStroke) -> KeyboardKeyLabel? {
        guard Self.isPrintable(stroke.key),
            stroke.modifiers.intersection([.command, .control, .function]).isEmpty
        else { return nil }
        // Cached labels must still observe layout changes.
        guard let layoutData else { return nil }
        let keyboardType = keyboardType
        let cacheKey = KeyStroke(
            stroke.key,
            modifiers: stroke.modifiers.intersection([.shift, .option, .capsLock])
        )
        if let cached = cache[cacheKey] { return cached }
        guard let bytes = CFDataGetBytePtr(layoutData) else { return nil }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var flags = 0
        if cacheKey.modifiers.contains(.shift) { flags |= shiftKey }
        if cacheKey.modifiers.contains(.option) { flags |= optionKey }
        if cacheKey.modifiers.contains(.capsLock) { flags |= alphaLock }
        let modifierKeyState = UInt32(flags >> 8)
        let result: KeyboardKeyLabel? = withUnsafeTemporaryAllocation(
            of: UniChar.self,
            capacity: 32
        ) { buffer in
            var state: UInt32 = 0
            var length = 0
            // Display translation is independent of the receiving editor's composition state.
            let status = UCKeyTranslate(
                layout,
                cacheKey.key.rawValue,
                UInt16(kUCKeyActionDisplay),
                modifierKeyState,
                keyboardType,
                OptionBits(kUCKeyTranslateNoDeadKeysMask),
                &state,
                buffer.count,
                &length,
                buffer.baseAddress
            )
            guard status == noErr, length > 0, let baseAddress = buffer.baseAddress else {
                return nil
            }
            let title = String(utf16CodeUnits: baseAddress, count: length)
            guard !title.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
            else { return nil }
            state = 0
            length = 0
            let downStatus = UCKeyTranslate(
                layout,
                cacheKey.key.rawValue,
                UInt16(kUCKeyActionDown),
                modifierKeyState,
                keyboardType,
                0,
                &state,
                buffer.count,
                &length,
                buffer.baseAddress
            )
            return KeyboardKeyLabel(
                title: title,
                isDeadKey: downStatus == noErr && state != 0 && length == 0
            )
        }
        cache[cacheKey] = result
        return result
    }

    // MARK: - Printable Keys
    nonisolated static func isPrintable(_ key: Key) -> Bool {
        if key.rawValue <= Key.grave.rawValue {
            return key != .return && key != .tab && key != .space
        }
        switch key {
        case .keypadDecimal, .keypadMultiply, .keypadPlus, .keypadDivide, .keypadMinus,
            .keypadEquals, .keypad0, .keypad1, .keypad2, .keypad3, .keypad4, .keypad5,
            .keypad6, .keypad7, .keypad8, .keypad9, .jisYen, .jisUnderscore,
            .jisKeypadComma:
            return true
        default:
            return false
        }
    }
}
