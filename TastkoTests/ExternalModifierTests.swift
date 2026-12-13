import CoreGraphics
import Testing

@testable import Tastko

// MARK: - ExternalModifierTests
struct ExternalModifierTests {
    // MARK: - Mouse Selection
    @Test func selectingTheModifierDoesNotConsumeItAndTheNextDragDoes() throws {
        var selection = ExternalModifierSelection()
        selection.update(latched: .command, held: [])
        let selectorUp = try mouse(.leftMouseUp)
        #expect(selection.apply(to: selectorUp, overKeyboard: true) == false)
        #expect(selectorUp.flags.isEmpty)
        let down = try mouse(.leftMouseDown)
        #expect(selection.apply(to: down, overKeyboard: false) == false)
        #expect(down.flags == .maskCommand)
        let dragged = try mouse(.leftMouseDragged)
        #expect(selection.apply(to: dragged, overKeyboard: true) == false)
        #expect(dragged.flags == .maskCommand)
        let up = try mouse(.leftMouseUp)
        #expect(selection.apply(to: up, overKeyboard: true) == true)
        #expect(up.flags == .maskCommand)
        selection.update(latched: [], held: [])
        let next = try mouse(.leftMouseDown)
        #expect(selection.apply(to: next, overKeyboard: false) == false)
        #expect(next.flags.isEmpty)
    }

    // MARK: - Physical Keys
    @Test func combinesOneShotPhysicalAndLockedFlagsUntilMatchingKeyUp() throws {
        var selection = ExternalModifierSelection()
        selection.update(latched: .command, held: .shift)
        for repeated in [false, true] {
            let press = try key(.b, down: true)
            press.flags = .maskAlternate
            press.setIntegerValueField(.keyboardEventAutorepeat, value: repeated ? 1 : 0)
            #expect(selection.apply(to: press, overKeyboard: false) == false)
            #expect(press.flags == [.maskCommand, .maskAlternate, .maskShift])
        }
        let otherUp = try key(.a, down: false)
        #expect(selection.apply(to: otherUp, overKeyboard: false) == false)
        #expect(otherUp.flags == .maskShift)
        let up = try key(.b, down: false)
        #expect(selection.apply(to: up, overKeyboard: false) == true)
        #expect(up.flags == [.maskCommand, .maskShift])
        let queued = try key(.a, down: true)
        #expect(selection.apply(to: queued, overKeyboard: false) == false)
        #expect(queued.flags == .maskShift)
        selection.update(latched: [], held: .shift)
        let next = try key(.c, down: true)
        #expect(selection.apply(to: next, overKeyboard: false) == false)
        #expect(next.flags == .maskShift)
    }

    // MARK: - Scrolling
    @Test func aScrollConsumesTheLatchOnlyOnceBeforeTheNextRunLoopTurn() throws {
        var selection = ExternalModifierSelection()
        selection.update(latched: .option, held: .shift)
        for first in [true, false] {
            let scroll = try #require(
                CGEvent(
                    scrollWheelEvent2Source: nil,
                    units: .line,
                    wheelCount: 1,
                    wheel1: 1,
                    wheel2: 0,
                    wheel3: 0
                )
            )
            scroll.flags = []
            #expect(selection.apply(to: scroll, overKeyboard: false) == first)
            #expect(scroll.flags == (first ? [.maskAlternate, .maskShift] : .maskShift))
        }
    }

    // MARK: - Fn
    @Test func fnMapsTheDownAndUpOfAnOutsideArrow() throws {
        var selection = ExternalModifierSelection()
        selection.update(latched: .function, held: [])
        for down in [true, false] {
            let arrow = try key(.leftArrow, down: down)
            #expect(selection.apply(to: arrow, overKeyboard: false) == !down)
            #expect(arrow.flags.contains(.maskSecondaryFn))
            #expect(arrow.getIntegerValueField(.keyboardEventKeycode) == Int64(Key.home.rawValue))
        }
    }

    // MARK: - Mid-Press Fn Changes
    @Test func unlockingFnDoesNotChangeTheIdentityOfAnOutsideHold() throws {
        var selection = ExternalModifierSelection()
        selection.update(latched: [], held: .function)
        let down = try key(.rightArrow, down: true)
        #expect(selection.apply(to: down, overKeyboard: false) == false)
        #expect(down.getIntegerValueField(.keyboardEventKeycode) == Int64(Key.end.rawValue))
        selection.update(latched: [], held: [])
        #expect(!selection.isEmpty)
        let next = try key(.a, down: true)
        #expect(selection.apply(to: next, overKeyboard: false) == false)
        #expect(next.flags.isEmpty)
        for isRepeat in [true, false] {
            let event = try key(.rightArrow, down: isRepeat)
            event.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
            #expect(selection.apply(to: event, overKeyboard: false) == false)
            #expect(event.getIntegerValueField(.keyboardEventKeycode) == Int64(Key.end.rawValue))
        }
        #expect(selection.isEmpty)
    }

    // MARK: - Already Held Keys
    @Test func selectingFnDoesNotRemapAnUnrelatedReleaseOrRepeat() throws {
        var selection = ExternalModifierSelection()
        selection.update(latched: .function, held: [])
        for isRepeat in [true, false] {
            let event = try key(.delete, down: isRepeat)
            event.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
            #expect(selection.apply(to: event, overKeyboard: false) == false)
            #expect(event.getIntegerValueField(.keyboardEventKeycode) == Int64(Key.delete.rawValue))
        }
        #expect(!selection.hasConsumedLatch)
    }

    // MARK: - Synthetic Input
    @Test func taggedInputAndKeyboardClicksBypassTheBridge() throws {
        var selection = ExternalModifierSelection()
        selection.update(latched: .option, held: .control)
        let posted = try key(.a, down: true)
        posted.setIntegerValueField(
            .eventSourceUserData,
            value: CGKeyboardEventPoster.predictionEventTag
        )
        #expect(selection.apply(to: posted, overKeyboard: false) == false)
        #expect(posted.flags.isEmpty)
        let pointer = try mouse(.leftMouseDown)
        #expect(selection.apply(to: pointer, overKeyboard: true) == false)
        #expect(pointer.flags.isEmpty)
        let outside = try key(.a, down: true)
        #expect(selection.apply(to: outside, overKeyboard: false) == false)
        #expect(outside.flags == [.maskAlternate, .maskControl])
    }

    // MARK: - Unposted Mouse Events
    private func mouse(_ type: CGEventType) throws -> CGEvent {
        let event = try #require(
            CGEvent(
                mouseEventSource: nil,
                mouseType: type,
                mouseCursorPosition: .zero,
                mouseButton: .left
            )
        )
        event.flags = []
        return event
    }

    // MARK: - Unposted Keyboard Events
    private func key(_ key: Key, down: Bool) throws -> CGEvent {
        let event = try #require(
            CGEvent(keyboardEventSource: nil, virtualKey: key.cgKeyCode, keyDown: down)
        )
        event.flags = []
        return event
    }
}
