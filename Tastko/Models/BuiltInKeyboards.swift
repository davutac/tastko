import CoreGraphics

// MARK: - Built-in Keyboards
/// Positions are physical Mac keys. The same input source and modifier resolution as an
/// imported panel supplies the labels, shifted characters and swipe alphabet.
nonisolated enum BuiltInKeyboards {
    private static let profileName = "Built-in"
    static let profile = PanelEditorProfile(
        id: "com.davutcaliskan.Tastko.builtIn",
        displayName: profileName,
        panels: [standard, largeKeys]
    )

    // MARK: - Standard
    static let standard = panel(
        id: "builtin.standard",
        name: "Standard",
        order: 0,
        pitch: 40,
        rows: [
            [
                .escape, .isoSection, .one, .two, .three, .four, .five, .six, .seven, .eight,
                .nine, .zero, .minus, .equal, .delete,
            ],
            [
                .tab, .q, .w, .e, .r, .t, .y, .u, .i, .o, .p, .leftBracket, .rightBracket,
                .backslash, .forwardDelete,
            ],
            [.capsLock, .a, .s, .d, .f, .g, .h, .j, .k, .l, .semicolon, .quote, .return, .home],
            [
                .leftShift, .grave, .z, .x, .c, .v, .b, .n, .m, .comma, .period, .slash,
                .rightShift, .upArrow, .end,
            ],
            [
                .function, .leftControl, .leftOption, .leftCommand, .space, .rightCommand,
                .rightOption, .leftArrow, .downArrow, .rightArrow,
            ],
        ],
        widths: [
            .delete: 2, .tab: 1.5, .backslash: 1.5, .capsLock: 1.75, .return: 2.25,
            .leftShift: 1.25, .rightShift: 1.75, .leftOption: 1.25, .leftCommand: 1.5,
            .space: 5.5, .rightCommand: 1.5, .rightOption: 1.25,
        ]
    )

    // MARK: - Large Keys
    /// Twelve columns instead of sixteen give each letter a third more width at the same
    /// window size. Keep the extra character keys for layouts such as German QWERTZ.
    static let largeKeys = panel(
        id: "builtin.largeKeys",
        name: "Large Keys",
        order: 1,
        pitch: 52,
        rows: [
            [.one, .two, .three, .four, .five, .six, .seven, .eight, .nine, .zero, .minus, .equal],
            [.q, .w, .e, .r, .t, .y, .u, .i, .o, .p, .leftBracket, .rightBracket],
            [.a, .s, .d, .f, .g, .h, .j, .k, .l, .semicolon, .quote, .backslash],
            [.leftShift, .z, .x, .c, .v, .b, .n, .m, .comma, .period, .slash, .delete],
            [
                .escape, .tab, .capsLock, .isoSection, .grave, .return, .forwardDelete,
                .home, .upArrow, .end,
            ],
            [
                .function, .leftControl, .leftOption, .leftCommand, .space,
                .leftArrow, .downArrow, .rightArrow,
            ],
        ],
        widths: [.return: 3, .leftCommand: 1.5, .space: 4.5]
    )

    // MARK: - Geometry
    private static func panel(
        id: String,
        name: String,
        order: Int,
        pitch: CGFloat,
        rows: [[Key]],
        widths: [Key: CGFloat]
    ) -> PanelEditorPanel {
        var buttons: [PanelEditorButton] = []
        var width: CGFloat = 0
        for (row, keys) in rows.enumerated() {
            var x: CGFloat = 0
            for key in keys {
                let frame = CGRect(
                    x: x,
                    y: CGFloat(row) * pitch,
                    width: pitch * (widths[key] ?? 1),
                    height: pitch
                )
                buttons.append(button(key, in: id, frame: frame))
                x = frame.maxX
            }
            width = max(width, x)
        }
        return PanelEditorPanel(
            id: id,
            rawIdentifier: id,
            profileDisplayName: profileName,
            name: name,
            displayOrder: order,
            size: CGSize(width: width, height: CGFloat(rows.count) * pitch),
            isDefaultHomePanel: false,
            associatedApplicationBundleIdentifiers: [],
            buttons: buttons
        )
    }

    // MARK: - Key Actions
    private static func button(_ key: Key, in panelID: String, frame: CGRect) -> PanelEditorButton {
        let action = key.modifierKey.map(KeyAction.modifier) ?? .keyStroke(KeyStroke(key))
        let title = key == .escape ? "esc" : key.panelEditorDisplayTitle
        return PanelEditorButton(
            id: "\(panelID).\(key.rawValue)",
            frame: frame,
            title: title,
            secondaryTitle: key.panelEditorShiftedTitle,
            fontSize: frame.height * (title.count == 1 || key == .isoSection ? 0.48 : 0.34),
            backgroundColor: nil,
            foregroundColor: nil,
            shape: .rectangle,
            primaryAction: action,
            secondaryAction: action.addingShiftModifier,
            pressBehavior: key.modifierKey == nil ? .pressAndRelease : .oneShot
        )
    }
}
