import Carbon
import CoreGraphics

// MARK: - CGKeyboardEventPoster
@MainActor
final class CGKeyboardEventPoster: KeyboardEventPosting {
    // Distinguish our posted events from physical or other applications' input.
    nonisolated static let predictionEventTag: Int64 = 0x41_6962_6F61_7264
    private let source = CGEventSource(stateID: .combinedSessionState)
    /// Masks posted keys so physical-key feedback ignores Tastko's own events.
    private let physicalKeyboard: PhysicalKeyboardState
    private(set) var focusTap: CGEventTapLocation = .cgSessionEventTap

    // MARK: - Initialization
    init(physicalKeyboard: PhysicalKeyboardState? = nil) {
        self.physicalKeyboard = physicalKeyboard ?? .shared
    }

    // MARK: - Delivery Location
    /// Posting ordinary keys to the hardware layer makes macOS report Shift on
    /// capital letters and Fn on arrows as physically held, even across launches.
    /// Keep a recording on one session queue and use the system route only when locked.
    func setLockScreenDelivery(_ locked: Bool) {
        focusTap = locked ? .cghidEventTap : .cgSessionEventTap
    }

    // MARK: - System-Focus Text
    func postTextToSystemFocus(_ text: String) throws {
        for event in try textEvents(text) {
            event.flags = []
            post(event, keyDown: event.type == .keyDown)
        }
    }

    // MARK: - Targeted Text
    func postText(_ text: String, to target: FocusedKeyboardTarget) throws {
        for event in try textEvents(text) {
            post(event, keyDown: event.type == .keyDown, to: target.processIdentifier)
        }
    }

    // MARK: - Prediction Replacement
    func replacePrefix(_ count: Int, with text: String, to target: FocusedKeyboardTarget) throws {
        // Prepare every event before changing text, so allocation failure cannot
        // leave a partially deleted prefix. Deliver all events to the captured app.
        let textEventList = try textEvents(text)
        var events: [CGEvent] = []
        events.reserveCapacity(count * 2 + textEventList.count)
        for _ in 0..<count {
            guard
                let down = CGEvent(keyboardEventSource: source, virtualKey: 0x33, keyDown: true),
                let up = CGEvent(keyboardEventSource: source, virtualKey: 0x33, keyDown: false)
            else { throw KeyboardServiceError.eventCreationFailed }
            down.flags = []
            down.setIntegerValueField(.eventSourceUserData, value: Self.predictionEventTag)
            up.flags = []
            up.setIntegerValueField(.eventSourceUserData, value: Self.predictionEventTag)
            events.append(down)
            events.append(up)
        }
        for event in textEventList {
            event.flags = []
            events.append(event)
        }
        for event in events {
            post(event, keyDown: event.type == .keyDown, to: target.processIdentifier)
        }
    }

    // MARK: - Key Delivery
    func postKey(
        _ key: Key,
        modifiers: KeyModifiers,
        keyDown: Bool
    ) throws {
        post(try keyEvent(key, modifiers: modifiers, keyDown: keyDown), keyDown: keyDown)
    }

    // MARK: - Repeat Delivery
    func postKeyRepeat(_ key: Key, modifiers: KeyModifiers) throws {
        post(
            try keyEvent(key, modifiers: modifiers, keyDown: true, isRepeat: true),
            keyDown: true
        )
    }

    // MARK: - Tracked Delivery
    private func post(_ event: CGEvent, keyDown: Bool, to processIdentifier: pid_t? = nil) {
        let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        if let key = Key(rawValue: keyCode) {
            physicalKeyboard.recordPostedKey(key, isDown: keyDown)
        }
        let flags = event.flags
        if !flags.isEmpty {
            physicalKeyboard.recordPostedFlags(flags)
        }
        if let processIdentifier {
            event.postToPid(processIdentifier)
        }
        else {
            event.post(tap: focusTap)
        }
    }

    // MARK: - Key Events
    func keyEvent(
        _ key: Key,
        modifiers: KeyModifiers,
        keyDown: Bool,
        isRepeat: Bool = false
    ) throws -> CGEvent {
        guard
            let event = CGEvent(
                keyboardEventSource: source,
                virtualKey: key.cgKeyCode,
                keyDown: keyDown
            )
        else {
            throw KeyboardServiceError.eventCreationFailed
        }
        // Modifier keys and Caps Lock occupy contiguous key codes 0x36...0x3F.
        if key.rawValue >= 0x36 && key.rawValue <= 0x3F {
            event.type = .flagsChanged
        }
        event.flags = modifiers.union(key.intrinsicModifiers).cgEventFlags
        // CGEvent defaults to an ANSI keyboard even on ISO/JIS hardware. Match the
        // Carbon keyboard type used to translate this input source's key legends.
        event.setIntegerValueField(.keyboardEventKeyboardType, value: Int64(LMGetKbdType()))
        event.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
        event.setIntegerValueField(.eventSourceUserData, value: Self.predictionEventTag)
        return event
    }

    // MARK: - Text Events
    /// Receivers can read at most this many UTF-16 units from one keyboard event.
    static let maximumUnicodeStringLength = 20

    /// Key down and up events that type `text`, created before any is posted so a
    /// failure cannot leave the text partially typed.
    func textEvents(_ text: String) throws -> [CGEvent] {
        let chunks = Self.unicodeChunks(text)
        var events: [CGEvent] = []
        events.reserveCapacity(chunks.count * 2)
        for chunk in chunks {
            let characters = Array(chunk.utf16)
            events.append(try unicodeEvent(characters, keyDown: true))
            events.append(try unicodeEvent(characters, keyDown: false))
        }
        return events
    }

    /// Splits text into event-sized chunks without splitting a character. A single
    /// character longer than the limit stays whole.
    static func unicodeChunks(_ text: String) -> [String] {
        var chunks: [String] = []
        var chunk = ""
        var chunkUTF16Count = 0
        for character in text {
            let charUTF16Count = character.utf16.count
            if chunkUTF16Count > 0, chunkUTF16Count + charUTF16Count > maximumUnicodeStringLength {
                chunks.append(chunk)
                chunk = ""
                chunkUTF16Count = 0
            }
            chunk.append(character)
            chunkUTF16Count += charUTF16Count
        }
        if !chunk.isEmpty { chunks.append(chunk) }
        return chunks
    }

    // MARK: - Events
    private func unicodeEvent(_ characters: [UInt16], keyDown: Bool) throws -> CGEvent {
        guard
            let event = CGEvent(
                keyboardEventSource: source,
                virtualKey: 0,
                keyDown: keyDown
            )
        else {
            throw KeyboardServiceError.eventCreationFailed
        }

        event.setIntegerValueField(.eventSourceUserData, value: Self.predictionEventTag)

        // Literal strings must not inherit a shortcut from the shared event source.
        event.flags = []
        characters.withUnsafeBufferPointer { buffer in
            event.keyboardSetUnicodeString(
                stringLength: characters.count,
                unicodeString: buffer.baseAddress
            )
        }

        return event
    }
}
