import Foundation
import Testing

@testable import Tastko

// MARK: - KeyboardMacroTests
@MainActor
struct KeyboardMacroTests {
    private let poster = FakeKeyboardEventPoster()
    private let keyboard: KeyboardService

    // MARK: - Initialization
    init() {
        keyboard = KeyboardService(
            targetResolver: FakeKeyboardTargetResolver(target: keyboardServiceTarget()),
            eventPoster: poster,
            canPostEvents: { true }
        )
    }

    // MARK: - Shared Chords
    @Test func recordedChordActivatesAndDeactivatesInOrderWithOneSharedModifier() throws {
        let group = try keyboard.beginMacro([
            .key(KeyStroke(.a, modifiers: .command)),
            .key(KeyStroke(.c, modifiers: .command)),
        ])
        #expect(
            poster.events == [
                .key(.leftCommand, .command, true),
                .key(.a, .command, true), .key(.c, .command, true),
            ]
        )
        try keyboard.repeatMacro(group)
        try keyboard.endMacro(group)
        try keyboard.endMacro(group)
        #expect(
            poster.events.suffix(5) == [
                .keyRepeat(.a, .command), .keyRepeat(.c, .command),
                .key(.a, .command, false), .key(.c, .command, false),
                .key(.leftCommand, [], false),
            ]
        )
        #expect(keyboard.effectiveModifiers.isEmpty)
    }

    // MARK: - Captured Modifiers
    @Test func oneShotSelectionSpansTheWholeRecordingAndPreservesLocks() throws {
        try keyboard.toggleLock(.rightShift)
        try keyboard.toggleLatch(.function)
        let group = try keyboard.beginMacro([.key(KeyStroke(.delete)), .key(KeyStroke(.return))])
        #expect(keyboard.latchedModifiers.isEmpty)
        try keyboard.endMacro(group)
        #expect(
            poster.events == [
                .key(.rightShift, .shift, true), .key(.function, [.shift, .function], true),
                .key(.forwardDelete, [.shift, .function], true),
                .key(.keypadEnter, [.shift, .function], true),
                .key(.forwardDelete, [.shift, .function], false),
                .key(.keypadEnter, [.shift, .function], false),
                .key(.function, .shift, false),
            ]
        )
        #expect(keyboard.lockedModifiers == [.rightShift])
        keyboard.releaseAll()
        #expect(poster.events.last == .key(.rightShift, [], false))
    }

    // MARK: - Modifier Events
    @Test func overlappingMomentarySidesReleaseOnlyTheOriginallyPressedSide() throws {
        let left = try keyboard.beginModifier(.leftOption)
        let right = try keyboard.beginModifier(.rightOption)
        try keyboard.endPress(left)
        #expect(poster.events == [.key(.leftOption, .option, true)])
        #expect(keyboard.heldModifiers == [.leftOption])
        try keyboard.endPress(right)
        #expect(poster.events == [.key(.leftOption, .option, true), .key(.leftOption, [], false)])
        #expect(keyboard.effectiveModifiers.isEmpty)
    }

    // MARK: - Recorded Modifier
    @Test func embeddedModifierIsMomentaryAndDoesNotAutorepeat() throws {
        let group = try keyboard.beginMacro([
            .key(KeyStroke(.rightOption)), .key(KeyStroke(.e)),
        ])
        try keyboard.repeatMacro(group)
        try keyboard.endMacro(group)
        #expect(
            poster.events == [
                .key(.rightOption, .option, true), .key(.e, .option, true),
                .keyRepeat(.e, .option), .key(.e, .option, false),
                .key(.rightOption, [], false),
            ]
        )
        #expect(keyboard.effectiveModifiers.isEmpty)
    }

    // MARK: - Literal Text
    @Test func mixedRecordingPreservesTextAndOrder() throws {
        let text = "  Mixed Case 🐈\n"
        let group = try keyboard.beginMacro([
            .text(text), .key(KeyStroke(.tab)), .text("2"),
        ])
        try keyboard.endMacro(group)
        #expect(
            poster.events == [
                .systemText(text), .key(.tab, [], true),
                .systemText("2"), .key(.tab, [], false),
            ]
        )
    }

    // MARK: - Finished Recordings
    @Test func endedTextMacroCannotRepeatAndRemainsTargeted() throws {
        let group = try keyboard.beginMacro([.text("text")])
        try keyboard.endMacro(group)
        try keyboard.repeatMacro(group)
        #expect(poster.events == [.text("text", 1234, .textElement)])
    }

    // MARK: - Macro Target Validation
    @Test func mixedRecordingChecksForSecureInputBeforePostingAnyKeys() throws {
        let service = KeyboardService(
            targetResolver: FakeKeyboardTargetResolver(
                error: AccessibilityFocusError.secureTextInput
            ),
            eventPoster: poster
        )
        #expect(throws: KeyboardServiceError.accessibility(.secureTextInput)) {
            _ = try service.beginMacro([.key(KeyStroke(.tab)), .text("test")])
        }
        #expect(poster.events.isEmpty)
    }

    // MARK: - Failure Recovery
    @Test func partialKeyDownFailureUnwindsPreviousKeysAndPreservesTheError() throws {
        poster.failingKeyPostAttempts = [3]
        #expect(throws: KeyboardServiceError.eventCreationFailed) {
            _ = try keyboard.beginMacro([
                .key(KeyStroke(.a, modifiers: .command)), .key(KeyStroke(.b)),
                .key(KeyStroke(.c)),
            ])
        }
        #expect(keyboard.lastError == .eventCreationFailed)
        #expect(keyboard.effectiveModifiers.isEmpty)
        keyboard.releaseAll()
        #expect(
            poster.events == [
                .key(.leftCommand, .command, true), .key(.a, .command, true),
                .key(.a, .command, false), .key(.leftCommand, [], false),
            ]
        )
    }

    // MARK: - Release Retry
    @Test func failedFirstKeyUpDoesNotPreventTheOtherKeyUpOrRepeatOnRetry() throws {
        let group = try keyboard.beginMacro([.key(KeyStroke(.a)), .key(KeyStroke(.b))])
        poster.failingKeyPostAttempts = [3]
        #expect(throws: KeyboardServiceError.eventCreationFailed) { try keyboard.endMacro(group) }
        #expect(poster.events.last == .key(.b, [], false))
        #expect(keyboard.lastError == .eventCreationFailed)
        try keyboard.endMacro(group)
        #expect(
            poster.events == [
                .key(.a, [], true), .key(.b, [], true), .key(.b, [], false), .key(.a, [], false),
            ]
        )
    }

    // MARK: - Session Changes
    @Test func cancelledMacroReleasesInOrderAndCannotTypeStaleText() throws {
        let group = try keyboard.beginMacro([
            .key(KeyStroke(.b)), .key(KeyStroke(.a)), .text("x"),
        ])
        keyboard.cancelPresses()
        try keyboard.repeatMacro(group)
        try keyboard.endMacro(group)
        #expect(
            poster.events == [
                .key(.b, [], true), .key(.a, [], true), .systemText("x"),
                .key(.b, [], false), .key(.a, [], false),
            ]
        )
    }

    // MARK: - Screen Lock
    @Test func screenLockBlocksMacrosAndControlsEvenWhenPasswordKeysAreEnabled() throws {
        keyboard.setScreenLocked(true, allowsInput: true)
        #expect(throws: KeyboardServiceError.self) {
            _ = try keyboard.beginMacro([.text("test")])
        }
        #expect(throws: KeyboardServiceError.self) {
            try keyboard.perform(.volumeUp)
        }
        #expect(throws: KeyboardServiceError.self) {
            _ = try keyboard.beginPress(KeyStroke(.spotlight))
        }
        #expect(throws: KeyboardServiceError.self) {
            try keyboard.tap(KeyStroke(.volumeDown))
        }
        #expect(poster.events.isEmpty)
        try keyboard.tap(KeyStroke(.a))
        #expect(poster.events.count == 2)
    }
}
