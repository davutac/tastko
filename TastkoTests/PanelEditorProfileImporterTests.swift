import CoreGraphics
import SwiftUI
import Testing

@testable import Tastko

// MARK: - PanelEditorProfileImporterTests
struct PanelEditorProfileImporterTests {
    // MARK: - Function Toolbar Action
    @Test func importsTheSavedFunctionToolbarToggleAction() throws {
        var object = keyButton(id: "TOOLBAR", rect: "{{0, 0}, {30, 20}}", usbKeyCode: 4)
        object["Actions"] = [
            [
                "ActionType": "ActionToolbarVisibility",
                "ActionParam": [
                    "PanelID": "ACSH.systemPanel.dynamic.bestFunctionKeys",
                    "ToolbarVisibilityChangeMode": 3,
                ],
            ]
        ]
        let panels = try PanelEditorProfileImporter.panels(
            from: definitions(panelObjects: [object]),
            profileIdentifier: "PROFILE",
            profileDisplayName: "Fixture"
        )
        let button = try #require(panels.first?.buttons.first)
        #expect(button.primaryAction == .toggleFunctionToolbar)
        #expect(button.secondaryAction == .none)
        #expect(!button.primaryAction.isRepeatable)
        #expect(panels.first?.visibleButtons.isEmpty == true)
    }

    @Test func doesNotTreatOtherToolbarsAsFunctionKeys() throws {
        var object = keyButton(id: "TOOLBAR", rect: "{{0, 0}, {30, 20}}", usbKeyCode: 4)
        object["Actions"] = [
            [
                "ActionType": "ActionToolbarVisibility",
                "ActionParam": [
                    "PanelID": "unrecognized.toolbar", "ToolbarVisibilityChangeMode": 3,
                ],
            ]
        ]
        let panels = try PanelEditorProfileImporter.panels(
            from: definitions(panelObjects: [object]),
            profileIdentifier: "PROFILE",
            profileDisplayName: "Fixture"
        )
        #expect(panels.first?.buttons.first?.primaryAction == KeyAction.none)
    }

    // MARK: - Suggestions Toolbar
    @Test(arguments: [ToolbarVisibilityChange.show, .hide, .toggle])
    func suggestionCommandsAreIndependentOfTheFunctionRow(_ change: ToolbarVisibilityChange) throws
    {
        let button = try imported([
            [
                "ActionType": "ActionToolbarVisibility",
                "ActionParam": [
                    "PanelID": "ACSH.systemPanel.dynamic.bestSuggestions",
                    "ToolbarVisibilityChangeMode": change.rawValue,
                ],
            ]
        ])
        #expect(button.primaryAction == .panel(.suggestions(change)))
        #expect(!button.primaryAction.isRepeatable)
        #expect(change.applied(to: false) == (change != .hide))
        #expect(change.applied(to: true) == (change == .show))
    }

    // MARK: - Recorded Panel Editor Events
    @Test func recordingCanCombineUSBKeysMacShortcutsAndLiteralText() throws {
        let shortcut: [String: Any] = [
            "ActionType": "ActionPressKeyCode",
            "ActionParam": [
                "UsesMacKeyCode": true, "MacKeyCode": 123, "Modifiers": 0x2090_0000,
                "KeyboardHWID": 47,
            ],
            "ActionRecordedOffset": 0.15,
        ]
        let text: [String: Any] = [
            "ActionType": "ActionPressKeyCharSequence",
            "ActionParam": ["CharString": "  ß\n"],
        ]
        let macro: [String: Any] = [
            "ActionType": "ActionPerformKeyMacro",
            "ActionParam": [
                "isStickyKey": true, "Events": [usb(4), shortcut, text],
            ],
        ]
        let button = try imported([macro])
        #expect(button.pressBehavior == .sticky)
        #expect(
            button.primaryAction
                == .macro([
                    .key(KeyStroke(.a)), .key(KeyStroke(.leftArrow, modifiers: .command)),
                    .text("  ß\n"),
                ])
        )
        #expect(button.secondaryAction == .none)
        #expect(
            try JSONDecoder().decode(
                PanelEditorButton.self,
                from: JSONEncoder().encode(button)
            ) == button
        )
        #expect(try imported([text]).primaryAction == .macro([.text("  ß\n")]))
        #expect(
            try imported([usb(4), usb(5)]).primaryAction
                == .macro([
                    .key(KeyStroke(.a)), .key(KeyStroke(.b)),
                ])
        )
    }

    // MARK: - Modifier Behavior
    @Test func honorsDoNotLockAndAlternateRecordingContainer() throws {
        let momentary: [String: Any] = [
            "ActionType": "ActionPressKeyCode",
            "ActionParam": [
                "UsesMacKeyCode": true, "MacKeyCode": 56, "Modifiers": 0x20000,
                "shouldNotLockModifier": true,
            ],
        ]
        let result = try imported([
            [
                "ActionType": "ActionPerformKeyMacro", "ActionParam": ["Actions": [momentary]],
            ]
        ])
        #expect(result.primaryAction == .modifier(.leftShift))
        #expect(result.pressBehavior == .momentary)
    }

    // MARK: - Unsupported Actions
    @Test func invalidStepsDisableWholeMacroInsteadOfReplayingOnlyTheRecognizedKeys() throws {
        let invalid: [[String: Any]] = [
            ["ActionType": "ActionRunScript", "ActionParam": [:]],
            ["ActionType": "ActionPressKeyCode", "ActionParam": ["MacKeyCode": 65_536]],
            ["ActionType": "ActionPressKeyCode", "ActionParam": ["MacKeyCode": -1]],
            ["ActionType": "ActionPressKeyCode", "ActionParam": ["MacKeyCode": false]],
            ["ActionType": "ActionPressKeyCode", "ActionParam": ["MacKeyCode": 1.5]],
            ["ActionType": "ActionPressKeyCode", "ActionParam": ["USBKeyCode": 4.5]],
            [
                "ActionType": "ActionPressKeyCode",
                "ActionParam": ["MacKeyCode": 4, "Modifiers": -1],
            ],
            [
                "ActionType": "ActionPressKeyCode",
                "ActionParam": ["MacKeyCode": 4, "Modifiers": true],
            ],
            [
                "ActionType": "ActionPressKeyCode",
                "ActionParam": ["MacKeyCode": 4, "Modifiers": 0.1],
            ],
            ["ActionType": "ActionPressKeyCode", "ActionParam": ["USBKeyCode": 500]],
            ["ActionType": "ActionPressKeyCharSequence", "ActionParam": [:]],
        ]
        for action in invalid {
            let macro: [String: Any] = [
                "ActionType": "ActionPerformKeyMacro",
                "ActionParam": ["Events": [usb(4), action, usb(5)]],
            ]
            let button = try imported([macro])
            #expect(button.primaryAction == .none)
            #expect(button.secondaryAction == .none)
        }
    }

    // MARK: - Extended Usages
    @Test func keypadInternationalAndExtendedFunctionUsages() throws {
        let pairs: [(Int, Key)] = [
            (83, .keypadClear), (103, .keypadEquals), (104, .f13), (105, .f14), (106, .f15),
            (107, .f16), (108, .f17), (109, .f18), (110, .f19), (111, .f20), (117, .help),
            (127, .mute), (128, .volumeUp), (129, .volumeDown), (133, .jisKeypadComma),
            (135, .jisUnderscore), (137, .jisYen), (144, .jisKana), (145, .jisEisu),
        ]
        for (code, key) in pairs {
            #expect(try imported([usb(code)]).primaryAction == .keyStroke(KeyStroke(key)))
        }
    }

    // MARK: - System and Panel Commands
    @Test func systemActionsAreLimitedToKeyboardControls() throws {
        for (name, control) in [
            ("Search", SystemControl.spotlight), ("VoiceCommand", .dictation),
            ("DoNotDisturb", .doNotDisturb), ("Expose", .missionControl),
            ("VolumeUp", .volumeUp), ("PlayPause", .playPause),
        ] {
            let button = try imported([
                ["ActionType": "ActionSystem", "ActionParam": ["Action": name]]
            ])
            #expect(button.primaryAction == .system(control))
            #expect(button.title == control.presentation.title)
        }
        let unsupported = try imported([
            ["ActionType": "ActionSystem", "ActionParam": ["Action": "Restart"]]
        ])
        #expect(unsupported.primaryAction == .none)
        let open = try imported([
            ["ActionType": "ActionOpenPanel", "ActionParam": ["PanelID": "SIBLING"]]
        ])
        #expect(open.primaryAction == .panel(.open("SIBLING")))
        let unknown = try imported([
            [
                "ActionType": "ActionOpenPanel",
                "ActionParam": ["PanelID": "ACSH.systemPanel.unknown"],
            ]
        ])
        #expect(unknown.primaryAction == .none)
        #expect(try imported([["ActionType": "ActionBack"]]).primaryAction == .panel(.back))
        #expect(
            try imported([["ActionType": "ActionOpenPanelEditor"]]).primaryAction
                == .panel(.openEditor)
        )
        for mode in [1, 2] {
            let button = try imported([
                [
                    "ActionType": "ActionToolbarVisibility",
                    "ActionParam": [
                        "PanelID": "ACSH.systemPanel.dynamic.bestFunctionKeys",
                        "ToolbarVisibilityChangeMode": mode,
                    ],
                ]
            ])
            #expect(button.primaryAction == .panel(.functionToolbar(visible: mode == 1)))
        }
    }

    // MARK: - Raw Actions
    private func usb(_ usage: Int) -> [String: Any] {
        ["ActionType": "ActionPressKeyCode", "ActionParam": ["USBKeyCode": usage]]
    }

    // MARK: - Property List Round Trip
    private func imported(_ actions: [[String: Any]]) throws -> PanelEditorButton {
        var object = keyButton(id: "fixture", rect: "{{0, 0}, {40, 40}}", usbKeyCode: 4)
        object["Actions"] = actions
        let data = try PropertyListSerialization.data(
            fromPropertyList: definitions(panelObjects: [object]),
            format: .binary,
            options: 0
        )
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        let result = try PanelEditorProfileImporter.panels(
            from: try #require(plist as? [String: Any]),
            profileIdentifier: "PROFILE",
            profileDisplayName: "Example"
        )
        return try #require(result.first?.buttons.first)
    }

    // MARK: - Profile Colors
    @Test func importsBackgroundAndFontColors() throws {
        var object = keyButton(
            id: "COLOR",
            rect: "{{0, 0}, {30, 20}}",
            usbKeyCode: 4,
            displayColor: "0.120 0.520 0.900 1.000"
        )
        object["FontColor"] = "0.100 0.200 0.300 0.750"
        let panels = try PanelEditorProfileImporter.panels(
            from: definitions(panelObjects: [object]),
            profileIdentifier: "PROFILE",
            profileDisplayName: "Fixture"
        )
        let button = try #require(panels.first?.buttons.first)

        #expect(
            button.backgroundColor
                == PanelEditorColorComponents(red: 0.12, green: 0.52, blue: 0.9, alpha: 1)
        )
        #expect(
            button.foregroundColor
                == PanelEditorColorComponents(red: 0.1, green: 0.2, blue: 0.3, alpha: 0.75)
        )
    }

    @Test func importsNestedButtonGeometryAndShiftedSecondaryAction() throws {
        let panels = try PanelEditorProfileImporter.panels(
            from: definitions(
                panelObjects: [
                    group(
                        rect: "{{10, 20}, {100, 50}}",
                        objects: [
                            keyButton(
                                id: "A",
                                rect: "{{3, 4}, {30, 20}}",
                                usbKeyCode: 4,
                                displayColor: "0.120 0.520 0.900 1.000"
                            )
                        ]
                    )
                ]
            ),
            profileIdentifier: "PROFILE",
            profileDisplayName: "Fixture"
        )

        let panel = try #require(panels.first)
        let button = try #require(panel.buttons.first)

        #expect(panel.id == "PROFILE::USER.PANEL")
        #expect(panel.size == CGSize(width: 200, height: 100))
        #expect(button.frame == CGRect(x: 13, y: 24, width: 30, height: 20))
        #expect(button.title == "A")
        #expect(button.primaryAction == .keyStroke(KeyStroke(.a)))
        #expect(button.secondaryAction == .keyStroke(KeyStroke(.a, modifiers: [.shift])))
        #expect(button.shape == .rectangle)
        #expect(
            button.backgroundColor
                == PanelEditorColorComponents(red: 0.12, green: 0.52, blue: 0.9, alpha: 1)
        )
    }

    @Test func importsTallReturnKeyAsISOShape() throws {
        let panels = try PanelEditorProfileImporter.panels(
            from: definitions(
                panelObjects: [
                    keyButton(
                        id: "RETURN",
                        rect: "{{0, 0}, {46, 77}}",
                        usbKeyCode: 40
                    )
                ]
            ),
            profileIdentifier: "PROFILE",
            profileDisplayName: "Fixture"
        )

        let button = try #require(panels.first?.buttons.first)
        let bounds = CGRect(x: 0, y: 0, width: 46, height: 77)
        let path = PanelEditorKeyShape(buttonShape: button.shape).path(in: bounds)

        #expect(button.shape == .isoReturn)
        #expect(path.contains(CGPoint(x: 4, y: 20)))
        #expect(!path.contains(CGPoint(x: 4, y: 60)))
        #expect(path.contains(CGPoint(x: 20, y: 60)))
        #expect(KeyMouseHitRegion.isoReturn.contains(CGPoint(x: 20, y: 60), in: bounds))
        #expect(!KeyMouseHitRegion.isoReturn.contains(CGPoint(x: 4, y: 60), in: bounds))
    }

    @Test func preservesImportedMacModifiersAndAddsShiftForRightClick() throws {
        let panels = try PanelEditorProfileImporter.panels(
            from: definitions(
                panelObjects: [
                    macKeyButton(
                        id: "UNDO",
                        rect: "{{0, 0}, {55, 35}}",
                        title: "UNDO",
                        macKeyCode: Key.z.rawValue,
                        modifiers: CGEventFlags.maskCommand.rawValue
                    )
                ]
            ),
            profileIdentifier: "PROFILE",
            profileDisplayName: "Fixture"
        )

        let button = try #require(panels.first?.buttons.first)

        #expect(
            button.primaryAction
                == .keyStroke(KeyStroke(.z, modifiers: [.command]))
        )
        #expect(
            button.secondaryAction
                == .keyStroke(KeyStroke(.z, modifiers: [.command, .shift]))
        )
    }

    @Test func importsModifierUsagesAsOneShotActions() throws {
        let panels = try PanelEditorProfileImporter.panels(
            from: definitions(
                panelObjects: [
                    keyButton(
                        id: "SHIFT",
                        rect: "{{0, 0}, {60, 35}}",
                        usbKeyCode: 225
                    )
                ]
            ),
            profileIdentifier: "PROFILE",
            profileDisplayName: "Fixture"
        )

        let button = try #require(panels.first?.buttons.first)

        #expect(button.title == "⇧")
        #expect(button.primaryAction == .modifier(.leftShift))
        #expect(button.secondaryAction == .none)
        #expect(button.pressBehavior == .oneShot)
    }

    // MARK: - Modifier Sides
    @Test(arguments: [
        (224, ModifierKey.leftControl, ModifierKey.rightControl),
        (225, .leftShift, .rightShift),
        (226, .leftOption, .rightOption),
        (227, .leftCommand, .rightCommand),
    ])
    func rightmostDuplicateLeftModifierBecomesTheRightKey(
        usage: Int,
        left: ModifierKey,
        right: ModifierKey
    ) throws {
        // Saved out of order: the position decides, not the order in the file.
        let buttons = try importedModifiers([(300, usage), (0, usage), (40, usage)])
        #expect(
            buttons.map(\.primaryAction) == [.modifier(right), .modifier(left), .modifier(left)]
        )
        #expect(buttons.allSatisfy { $0.pressBehavior == .oneShot && $0.secondaryAction == .none })
        #expect(Set(buttons.map(\.title)).count == 1)
    }

    @Test func explicitSidesSingleKeysAndStackedKeysStayAsSaved() throws {
        let explicit = try importedModifiers([(0, 227), (40, 227), (300, 231)])
        #expect(
            explicit.map(\.primaryAction) == [
                .modifier(.leftCommand), .modifier(.leftCommand), .modifier(.rightCommand),
            ]
        )
        let single = try importedModifiers([(300, 227), (0, 225)])
        #expect(single.map(\.primaryAction) == [.modifier(.leftCommand), .modifier(.leftShift)])
        let stacked = try importedModifiers([(0, 227), (0, 227)])
        #expect(stacked.allSatisfy { $0.primaryAction == .modifier(.leftCommand) })
        let function = try importedModifiers([(0, 232), (300, 232)])
        #expect(function.allSatisfy { $0.primaryAction == .modifier(.function) })
    }

    private func importedModifiers(_ keys: [(x: Int, usage: Int)]) throws -> [PanelEditorButton] {
        let panels = try PanelEditorProfileImporter.panels(
            from: definitions(
                panelObjects: keys.enumerated().map { index, key in
                    keyButton(
                        id: "KEY\(index)",
                        rect: "{{\(key.x), 0}, {38, 35}}",
                        usbKeyCode: key.usage
                    )
                }
            ),
            profileIdentifier: "PROFILE",
            profileDisplayName: "Fixture"
        )
        return try #require(panels.first).buttons
    }

    @Test func importsFunctionUsageAsToggleModifier() throws {
        let panels = try PanelEditorProfileImporter.panels(
            from: definitions(
                panelObjects: [
                    keyButton(
                        id: "FUNCTION",
                        rect: "{{0, 0}, {38, 35}}",
                        usbKeyCode: 232
                    )
                ]
            ),
            profileIdentifier: "PROFILE",
            profileDisplayName: "Fixture"
        )

        let button = try #require(panels.first?.buttons.first)

        #expect(button.title == "fn")
        #expect(button.primaryAction == .modifier(.function))
        #expect(button.secondaryAction == .none)
        #expect(button.pressBehavior == .oneShot)
    }

    @Test func sortsPanelsByPanelEditorDisplayOrder() throws {
        var root = definitions(panelObjects: [])
        let second = try #require((root["Panels"] as? [String: Any])?["USER.PANEL"])
        var panels = root["Panels"] as? [String: Any] ?? [:]
        var first = second as? [String: Any] ?? [:]
        first["Name"] = "First"
        first["DisplayOrder"] = 1
        panels["USER.FIRST"] = first
        root["Panels"] = panels

        let importedPanels = try PanelEditorProfileImporter.panels(
            from: root,
            profileIdentifier: "PROFILE",
            profileDisplayName: "Fixture"
        )

        #expect(importedPanels.map(\.name) == ["First", "Fixture Panel"])
    }

    @Test func importsApplicationAssociationsAndDefaultHomePanel() throws {
        var root = definitions(panelObjects: [])
        var panels = root["Panels"] as? [String: Any] ?? [:]
        var panel = panels["USER.PANEL"] as? [String: Any] ?? [:]
        panel["ShowPanelLocationString"] = "DefaultHomePanel"
        panel["AssociatedApplications"] = [
            ["ApplicationBundleID": " com.example.Editor "],
            ["ApplicationBundleID": ""],
        ]
        panels["USER.PANEL"] = panel
        root["Panels"] = panels

        let importedPanel = try #require(
            PanelEditorProfileImporter.panels(
                from: root,
                profileIdentifier: "PROFILE",
                profileDisplayName: "Fixture"
            ).first
        )

        #expect(importedPanel.isDefaultHomePanel)
        #expect(importedPanel.associatedApplicationBundleIdentifiers == ["com.example.Editor"])
    }

    @Test func preferredPanelMatchesAssociatedApplicationCaseInsensitively() throws {
        let profile = try selectionProfile()

        let panel = PanelEditorProfileStore.preferredPanel(
            in: [profile],
            forApplicationBundleIdentifier: "COM.EXAMPLE.EDITOR",
            currentPanelIdentifier: nil
        )

        #expect(panel?.name == "Editor")
    }

    @Test func preferredPanelFallsBackToDefaultHomePanel() throws {
        let profile = try selectionProfile()

        let panel = PanelEditorProfileStore.preferredPanel(
            in: [profile],
            forApplicationBundleIdentifier: "com.example.Unassigned",
            currentPanelIdentifier: nil
        )

        #expect(panel?.name == "Default")
    }

    @Test func windowMetricsIncludeFixedOuterPadding() {
        let size = PanelEditorWindowMetrics.contentSize(
            for: CGSize(width: 708, height: 237)
        )

        #expect(size.width == 718)
        #expect(
            size.height
                == 247 + AppConstants.titlebarHeight + PanelEditorWindowMetrics.statusBarHeight
        )
    }

    @Test func windowMetricsScaleOnlyTheKeyboardHeight() {
        let height = PanelEditorWindowMetrics.contentHeight(
            for: CGSize(width: 708, height: 237),
            width: 1_426
        )

        #expect(
            height
                == PanelEditorWindowMetrics.fixedChromeHeight + 484
        )
    }

    @Test func minimumScaleProducesAnExactKeyboardSizedWindow() {
        let size = PanelEditorWindowMetrics.contentSize(
            for: CGSize(width: 708, height: 237),
            scale: 0.5
        )

        #expect(size.width == 364)
        #expect(size.height == PanelEditorWindowMetrics.fixedChromeHeight + 128.5)
        #expect(
            size.height
                == PanelEditorWindowMetrics.contentHeight(
                    for: CGSize(width: 708, height: 237),
                    width: size.width
                )
        )
    }

    // MARK: - Layout Bounds
    @Test(arguments: [CGSize(width: 708, height: 237), CGSize(width: 718, height: 247)])
    func layoutFitsVisibleKeysRegardlessOfSavedCanvas(_ canvas: CGSize) throws {
        let panel = try layoutPanel(canvas: canvas)
        #expect(panel.size == canvas)
        #expect(panel.layoutBounds == CGRect(x: 0, y: 0, width: 708, height: 237))
    }

    @Test func layoutExcludesHiddenToolbarAndPreservesNestedKeyOffsets() throws {
        var toolbar = keyButton(id: "TOOLBAR", rect: "{{0, 0}, {900, 400}}", usbKeyCode: 4)
        toolbar["Actions"] = [
            [
                "ActionType": "ActionToolbarVisibility",
                "ActionParam": [
                    "PanelID": "ACSH.systemPanel.dynamic.bestFunctionKeys",
                    "ToolbarVisibilityChangeMode": 3,
                ],
            ]
        ]
        let panel = try #require(
            PanelEditorProfileImporter.panels(
                from: definitions(panelObjects: [
                    toolbar,
                    group(
                        rect: "{{10, 20}, {100, 50}}",
                        objects: [
                            keyButton(id: "A", rect: "{{3, 4}, {30, 20}}", usbKeyCode: 4),
                            keyButton(id: "B", rect: "{{43, 29}, {40, 20}}", usbKeyCode: 5),
                        ]
                    ),
                ]),
                profileIdentifier: "PROFILE",
                profileDisplayName: "Fixture"
            ).first
        )
        #expect(panel.layoutBounds == CGRect(x: 13, y: 24, width: 80, height: 45))
        #expect(panel.visibleButtons[1].frame.origin == CGPoint(x: 53, y: 49))
    }

    @Test func emptyLayoutRetainsValidCanvasBounds() throws {
        let panel = try #require(
            PanelEditorProfileImporter.panels(
                from: definitions(panelObjects: []),
                profileIdentifier: "PROFILE",
                profileDisplayName: "Fixture"
            ).first
        )
        #expect(panel.layoutBounds == CGRect(origin: .zero, size: panel.size))
    }

    @MainActor
    @Test func profilesWithExtraCanvasProduceTheSameWindowGeometry() throws {
        let fitted = try layoutPanel(canvas: CGSize(width: 708, height: 237))
        let oversized = try layoutPanel(canvas: CGSize(width: 718, height: 247))
        for width in [CGFloat(400), 820, 1_400] {
            for progress in [CGFloat(0), 0.5, 1] {
                let first = PanelEditorWindowMetrics.contentHeight(
                    for: fitted.layoutBounds.size,
                    width: width,
                    functionToolbarProgress: progress
                )
                let second = PanelEditorWindowMetrics.contentHeight(
                    for: oversized.layoutBounds.size,
                    width: width,
                    functionToolbarProgress: progress
                )
                #expect(first == second)
            }
        }
    }

    // MARK: - Layout Fixture
    private func layoutPanel(canvas: CGSize) throws -> PanelEditorPanel {
        var root = definitions(panelObjects: [
            keyButton(id: "A", rect: "{{0, 0}, {40, 30}}", usbKeyCode: 4),
            keyButton(id: "B", rect: "{{668, 207}, {40, 30}}", usbKeyCode: 5),
        ])
        var panels = try #require(root["Panels"] as? [String: Any])
        var panel = try #require(panels["USER.PANEL"] as? [String: Any])
        panel["Rect"] = "{{0, 0}, {\(canvas.width), \(canvas.height)}}"
        panels["USER.PANEL"] = panel
        root["Panels"] = panels
        return try #require(
            PanelEditorProfileImporter.panels(
                from: root,
                profileIdentifier: "PROFILE",
                profileDisplayName: "Fixture"
            ).first
        )
    }

    // MARK: - Fixtures
    private func definitions(panelObjects: [[String: Any]]) -> [String: Any] {
        [
            "Panels": [
                "USER.PANEL": [
                    "ID": "USER.PANEL",
                    "Name": "Fixture Panel",
                    "DisplayOrder": 2,
                    "Rect": "{{0, 0}, {200, 100}}",
                    "PanelObjects": panelObjects,
                ]
            ]
        ]
    }

    private func selectionProfile() throws -> PanelEditorProfile {
        var root = definitions(panelObjects: [])
        let fixturePanel = try #require(
            (root["Panels"] as? [String: Any])?["USER.PANEL"] as? [String: Any]
        )
        var defaultPanel = fixturePanel
        defaultPanel["Name"] = "Default"
        defaultPanel["DisplayOrder"] = 1
        defaultPanel["ShowPanelLocationString"] = "DefaultHomePanel"

        var editorPanel = fixturePanel
        editorPanel["Name"] = "Editor"
        editorPanel["DisplayOrder"] = 2
        editorPanel["AssociatedApplications"] = [
            ["ApplicationBundleID": "com.example.Editor"]
        ]

        root["Panels"] = [
            "USER.DEFAULT": defaultPanel,
            "USER.EDITOR": editorPanel,
        ]

        return PanelEditorProfile(
            id: "PROFILE",
            displayName: "Fixture",
            panels: try PanelEditorProfileImporter.panels(
                from: root,
                profileIdentifier: "PROFILE",
                profileDisplayName: "Fixture"
            )
        )
    }

    private func group(rect: String, objects: [[String: Any]]) -> [String: Any] {
        [
            "ID": "GROUP",
            "PanelObjectType": "Group",
            "Rect": rect,
            "PanelObjects": objects,
        ]
    }

    private func keyButton(
        id: String,
        rect: String,
        usbKeyCode: Int,
        displayColor: String? = nil
    ) -> [String: Any] {
        var button: [String: Any] = [
            "ID": id,
            "PanelObjectType": "Button",
            "Rect": rect,
            "DisplayText": "",
            "FontSize": 22,
            "Actions": [
                keyMacro(
                    parameters: [
                        "UsesMacKeyCode": false,
                        "USBKeyCode": usbKeyCode,
                    ]
                )
            ],
        ]

        button["DisplayColor"] = displayColor
        return button
    }

    private func macKeyButton(
        id: String,
        rect: String,
        title: String,
        macKeyCode: UInt16,
        modifiers: UInt64
    ) -> [String: Any] {
        [
            "ID": id,
            "PanelObjectType": "Button",
            "Rect": rect,
            "DisplayText": title,
            "FontSize": 15,
            "Actions": [
                keyMacro(
                    parameters: [
                        "UsesMacKeyCode": true,
                        "MacKeyCode": macKeyCode,
                        "Modifiers": modifiers,
                    ]
                )
            ],
        ]
    }

    private func keyMacro(parameters: [String: Any]) -> [String: Any] {
        [
            "ActionType": "ActionPerformKeyMacro",
            "ActionParam": [
                "Events": [
                    [
                        "ActionType": "ActionPressKeyCode",
                        "ActionParam": parameters,
                    ]
                ]
            ],
        ]
    }
}
