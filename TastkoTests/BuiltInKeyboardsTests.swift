import CoreGraphics
import Testing

@testable import Tastko

// MARK: - Built-in Keyboards
struct BuiltInKeyboardsTests {
    // MARK: - Layout Geometry
    @Test func rowsTileThePanelAndKeysHaveUniqueIDs() throws {
        var ids = Set<String>()
        for panel in BuiltInKeyboards.profile.panels {
            #expect(ids.insert(panel.id).inserted)
            #expect(panel.layoutBounds == CGRect(origin: .zero, size: panel.size))
            let rows = Dictionary(grouping: panel.visibleButtons, by: \.frame.minY)
            for row in rows.values {
                var edge: CGFloat = 0
                for button in row {
                    #expect(ids.insert(button.id).inserted)
                    #expect(button.frame.minX == edge)
                    #expect(button.frame.width >= button.frame.height)
                    #expect(!button.title.isEmpty)
                    edge = button.frame.maxX
                }
                #expect(edge == panel.size.width)
            }
            try LoginWindowKeyboard(panel: LoginWindowKeyboard.sanitized(panel), width: 640)
                .validate()
        }
    }

    // MARK: - Target Size
    @Test func largeKeysIncreaseLetterSizeAtTheSameWindowWidth() throws {
        let widths = try BuiltInKeyboards.profile.panels.map { panel in
            let button = try #require(
                panel.buttons.first { $0.primaryAction == .keyStroke(KeyStroke(.a)) }
            )
            let scale = PanelEditorWindowMetrics.keyboardScale(for: panel.size, width: 640)
            return button.frame.width * scale
        }
        #expect(widths[1] > widths[0] * 1.3)
    }

    // MARK: - Input
    @Test func physicalKeysIncludeAllLettersNumbersAndPunctuation() {
        let required = Set(Key.allCases.filter { $0.rawValue <= Key.grave.rawValue })
            .union([.delete, .escape, .capsLock, .leftArrow, .rightArrow, .upArrow, .downArrow])
        for panel in BuiltInKeyboards.profile.panels {
            var keys = Set<Key>()
            var modifiers = Set<ModifierKey>()
            for button in panel.visibleButtons {
                switch button.primaryAction {
                case .keyStroke(let stroke):
                    keys.insert(stroke.key)
                    #expect(stroke.modifiers.isEmpty)
                    #expect(
                        button.secondaryAction
                            == .keyStroke(KeyStroke(stroke.key, modifiers: .shift))
                    )
                case .modifier(let key):
                    modifiers.insert(key)
                    #expect(button.pressBehavior == .oneShot)
                default:
                    Issue.record("Unexpected action for \(button.title)")
                }
            }
            #expect(keys.isSuperset(of: required))
            #expect(
                modifiers.isSuperset(of: [
                    .leftShift, .leftOption, .leftCommand, .leftControl, .function,
                ])
            )
        }
    }

    // MARK: - Language Switching
    @Test @MainActor func letterKeysFollowTheActiveInputSource() throws {
        for (code, layout, expected) in [("en", "US", "y"), ("de", "German", "z")] {
            let context = KeyResolutionContext(
                language: KeyboardLanguageContext(languageCodes: [code]),
                labels: try keyboardLayoutTranslator("com.apple.keylayout.\(layout)"),
                latchedModifiers: [],
                heldModifiers: [],
                isCapsLockEnabled: false
            )
            for panel in BuiltInKeyboards.profile.panels {
                let button = try #require(
                    panel.buttons.first { $0.primaryAction == .keyStroke(KeyStroke(.y)) }
                )
                let resolved = KeyResolver.resolve(button, in: context)
                #expect(resolved.title == expected)
                #expect(resolved.leftClickAction == .keyStroke(KeyStroke(.y)))
            }
        }
    }
}
