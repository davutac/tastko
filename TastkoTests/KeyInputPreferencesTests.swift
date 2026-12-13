import CoreGraphics
import Foundation
import Testing

@testable import Tastko

// MARK: - KeyInputPreferencesTests
struct KeyInputPreferencesTests {
    // MARK: - Pointer Preferences
    @Test func followsMacOSUntilOverridden() {
        for mouseUp in [false, true] {
            for acceptRight in [false, true] {
                let current = KeyPointerOptions.resolve(
                    activation: .system,
                    rightClick: .system,
                    systemMouseOption: mouseUp ? 1 : 0,
                    systemRightClick: acceptRight
                )
                #expect(current.enterOnRelease == mouseUp)
                #expect(current.rightClick == (acceptRight ? .leftClick : nil))
            }
        }
        let shifted = KeyPointerOptions.resolve(
            activation: .mouseDown,
            rightClick: .shifted,
            systemMouseOption: 1,
            systemRightClick: true
        )
        #expect(!shifted.enterOnRelease)
        #expect(shifted.rightClick == .rightClick)
        let disabled = KeyPointerOptions.resolve(
            activation: .mouseUp,
            rightClick: .disabled,
            systemMouseOption: 0,
            systemRightClick: true
        )
        #expect(disabled.enterOnRelease)
        #expect(disabled.rightClick == nil)
    }

    // MARK: - Dwell
    @Test func movementRestartsDwellAndEachVisitActivatesOnlyOnce() {
        var dwell = KeyDwellState.idle
        let now = Date()
        let later = now.addingTimeInterval(0.1)
        dwell.move(to: .zero, at: now, tolerance: 5)
        dwell.move(to: CGPoint(x: 3, y: 4), at: later, tolerance: 5)
        #expect(dwell.start == now)
        dwell.move(to: CGPoint(x: 4, y: 4), at: later, tolerance: 5)
        #expect(dwell.start == later)
        #expect(dwell.complete(startedAt: now) == false)
        #expect(dwell.complete(startedAt: later) == true)
        dwell.move(to: .zero, at: later, tolerance: 5)
        #expect(dwell == .selected)
        #expect(dwell.complete(startedAt: later) == false)
        dwell = .idle
        dwell.move(to: .zero, at: now, tolerance: 5)
        #expect(dwell.complete(startedAt: now) == true)
    }

    // MARK: - Sentence Boundaries
    @Test func sentenceAndSpacingOptionsCanBeUsedIndependently() {
        let options = KeyboardWritingOptions(capitalize: true, spacing: true)
        #expect(options.adjustment(before: "a", following: "", language: "en").addShift)
        #expect(options.adjustment(before: "a", following: "Hi.\n", language: "en").addShift)
        #expect(
            options.adjustment(before: "a", following: "Hello.", language: "en")
                == .init(addShift: true, space: .insert)
        )
        #expect(
            options.adjustment(before: "a", following: "Hello! ", language: "en")
                == .init(addShift: true)
        )
        #expect(
            options.adjustment(before: "a", following: "Hello,", language: "en")
                == .init(space: .insert)
        )
        #expect(
            options.adjustment(before: ".", following: "Hello ", language: "en")
                == .init(space: .remove)
        )
        #expect(
            options.adjustment(before: "!", following: "Bonjour ", language: "fr")
                == .init()
        )
        let capitalization = KeyboardWritingOptions(capitalize: true, spacing: false)
        #expect(
            capitalization.adjustment(before: "t", following: "Hallo. ", language: "de")
                == .init(addShift: true)
        )
        #expect(capitalization.adjustment(before: "a", following: "Hi.", language: "en") == .init())
        let spaces = KeyboardWritingOptions(capitalize: false, spacing: true)
        #expect(
            spaces.adjustment(before: "a", following: "Hi.", language: "en")
                == .init(space: .insert)
        )
    }

    // MARK: - Non-Sentence Input
    @Test func repeatedPunctuationDecimalsAndNonProseStayIntact() {
        let options = KeyboardWritingOptions(capitalize: true, spacing: true)
        let cases: [(String, Character)] = [
            ("3.", "5"), ("Hi!", "?"), ("hello  ", "."), ("name@example.", "c"),
            ("Dr. ", "s"), ("https://example.", "o"), ("document_v1.", "m"),
        ]
        for (context, character) in cases {
            #expect(
                options.adjustment(before: character, following: context, language: "en") == .init()
            )
        }
    }

    // MARK: - Focus Revalidation
    @MainActor
    @Test func spacingRechecksTheTargetAndNeverChangesShortcuts() throws {
        let labels = try keyboardLayoutTranslator("com.apple.keylayout.US")
        let poster = FakeKeyboardEventPoster()
        let service = KeyboardService(
            targetResolver: FakeKeyboardTargetResolver(),
            eventPoster: poster
        )
        var captures = 0
        let writing = KeyboardWritingAssistance(
            preferences: { KeyboardWritingOptions(capitalize: true, spacing: true) },
            capture: { _ in
                captures += 1
                return predictionContext("Hello.", elementID: captures == 1 ? 1 : 2)
            }
        )
        for flags in [KeyModifiers.command, .option, .function, .control] {
            let stroke = KeyStroke(.n, modifiers: flags)
            let result = try writing.prepare(
                stroke,
                keyboard: service,
                labels: labels,
                language: "en"
            )
            #expect(result == stroke)
        }
        #expect(captures == 0)
        let original = KeyStroke(.n)
        let moved = try writing.prepare(original, keyboard: service, labels: labels, language: "en")
        #expect(moved == original)
        #expect(captures == 2)
        #expect(poster.events.isEmpty)
        let prepared = try writing.prepare(
            original,
            keyboard: service,
            labels: labels,
            language: "en"
        )
        #expect(prepared == KeyStroke(.n, modifiers: .shift))
        #expect(poster.events == [.text(" ", 42, .textElement)])
    }
}
