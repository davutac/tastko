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
    private var deadKeyState: UInt32 = 0
    var isComposing: Bool { deadKeyState != 0 }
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
        resetComposition()
        sourceID = id
        layoutData = data
        self.keyboardType = keyboardType
    }

    // MARK: - Labels
    func label(for stroke: KeyStroke) -> KeyboardKeyLabel? {
        guard Self.isPrintable(stroke.key),
            stroke.modifiers.intersection([.command, .control, .function]).isEmpty
        else { return nil }
        // A cache hit must still observe input-source and composition changes.
        guard let layoutData else { return nil }
        let keyboardType = keyboardType
        let state = deadKeyState
        let key = KeyStroke(
            stroke.key,
            modifiers: stroke.modifiers.intersection([.shift, .option, .capsLock])
        )
        if let cached = cache[key] { return cached }
        guard
            let display = KeyboardLayoutTranslation.translate(
                key,
                layoutData: layoutData,
                keyboardType: keyboardType,
                display: true
            ), !display.text.isEmpty,
            let down = KeyboardLayoutTranslation.translate(
                key,
                layoutData: layoutData,
                keyboardType: keyboardType,
                state: state
            )
        else { return nil }
        // Preview only a single composed character. For unsupported combinations macOS
        // emits the spacing accent followed by the original letter.
        let title = state != 0 && down.text.count == 1 ? down.text : display.text
        let label = KeyboardKeyLabel(title: title, isDeadKey: down.isComposing)
        cache[key] = label
        return label
    }

    // MARK: - Accent Composition
    /// Advance only after successful delivery. Looking up the legend of a possible next
    /// key must never consume the pending accent in the receiving application.
    func didPost(_ stroke: KeyStroke) {
        guard let layoutData, Self.isPrintable(stroke.key),
            stroke.modifiers.intersection([.command, .control, .function]).isEmpty,
            let result = KeyboardLayoutTranslation.translate(
                stroke,
                layoutData: layoutData,
                keyboardType: keyboardType,
                state: deadKeyState
            ), result.isComposing
        else {
            resetComposition()
            return
        }
        if deadKeyState != result.state {
            cache.removeAll(keepingCapacity: true)
            deadKeyState = result.state
        }
    }

    // MARK: - Composition Reset
    func resetComposition() {
        guard isComposing else { return }
        cache.removeAll(keepingCapacity: true)
        deadKeyState = 0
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

// MARK: - KeyboardLayoutTranslation
/// Key legends and the prediction buffer use the same keyboard type and Carbon flags.
nonisolated struct KeyboardLayoutTranslation {
    let text: String
    let state: UInt32
    var isComposing: Bool { text.isEmpty && state != 0 }

    // MARK: - Native Translation
    static func translate(
        _ stroke: KeyStroke,
        layoutData: CFData,
        keyboardType: UInt32,
        state: UInt32 = 0,
        display: Bool = false
    ) -> Self? {
        guard let bytes = CFDataGetBytePtr(layoutData) else { return nil }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var flags = 0
        if stroke.modifiers.contains(.shift) { flags |= shiftKey }
        if stroke.modifiers.contains(.option) { flags |= optionKey }
        if stroke.modifiers.contains(.capsLock) { flags |= alphaLock }
        var state = state
        return withUnsafeTemporaryAllocation(of: UniChar.self, capacity: 32) { buffer in
            var length = 0
            let status = UCKeyTranslate(
                layout,
                stroke.key.rawValue,
                UInt16(display ? kUCKeyActionDisplay : kUCKeyActionDown),
                UInt32(flags >> 8),
                keyboardType,
                display ? OptionBits(kUCKeyTranslateNoDeadKeysMask) : 0,
                &state,
                buffer.count,
                &length,
                buffer.baseAddress
            )
            guard status == noErr, let address = buffer.baseAddress else { return nil }
            let text = String(utf16CodeUnits: address, count: length)
            guard
                !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
            else { return nil }
            return Self(text: text, state: state)
        }
    }
}
