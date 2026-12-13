import Carbon

// MARK: - PredictionKeyTranslator
nonisolated struct PredictionKeyTranslator {
    private var deadKeyState: UInt32 = 0
    private(set) var isComposing = false

    // MARK: - Input Source Identity
    static func inputSourceID() -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
            let value = TISGetInputSourceProperty(source, kTISPropertyInputSourceID)
        else { return nil }
        return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
    }

    // MARK: - Posted Key Translation
    mutating func edit(for stroke: KeyStroke) -> PredictionTypingEdit {
        edit(for: stroke, source: TISCopyCurrentKeyboardInputSource()?.takeRetainedValue())
    }

    mutating func edit(for stroke: KeyStroke, source: TISInputSource?) -> PredictionTypingEdit {
        guard stroke.modifiers.intersection([.command, .control, .function]).isEmpty
        else {
            reset()
            return .reset
        }
        switch stroke.key {
        case .leftShift, .rightShift, .capsLock: return .unchanged
        case .delete:
            guard !isComposing, !stroke.modifiers.contains(.option) else {
                reset()
                return .reset
            }
            return .backspace
        default: break
        }
        // Only translate printable keys. Navigation, submission, and shortcuts
        // end the session, because their effect on the editor is unknown.
        guard stroke.key == .space || KeyboardLayoutTranslator.isPrintable(stroke.key),
            let source,
            let rawLayout = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else {
            // Input methods without a Unicode layout cannot be reconstructed here.
            reset()
            return .reset
        }
        let data = Unmanaged<CFData>.fromOpaque(rawLayout).takeUnretainedValue()
        guard
            let result = KeyboardLayoutTranslation.translate(
                stroke,
                layoutData: data,
                keyboardType: UInt32(LMGetKbdType()),
                state: deadKeyState
            )
        else {
            reset()
            return .reset
        }
        deadKeyState = result.state
        isComposing = result.isComposing
        if isComposing { return .unchanged }
        return result.text.isEmpty ? .reset : .insert(result.text)
    }

    // MARK: - Reset
    mutating func reset() {
        deadKeyState = 0
        isComposing = false
    }
}
