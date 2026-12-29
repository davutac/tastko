import AppKit
import CoreGraphics
import Foundation

// MARK: - PanelEditorProfileLoadResult
nonisolated struct PanelEditorProfileLoadResult: Sendable {
    let profiles: [PanelEditorProfile]
    let issues: [String]
}

// MARK: - PanelEditorProfileImportError
nonisolated enum PanelEditorProfileImportError: LocalizedError, Sendable {
    case invalidPropertyList(URL)
    case missingPanelDefinitions(URL)
    case invalidPanel(String)

    var errorDescription: String? {
        switch self {
        case .invalidPropertyList(let url):
            "The Panel Editor property list could not be read at \(url.path)."
        case .missingPanelDefinitions(let url):
            "The profile has no PanelDefinitions.plist at \(url.path)."
        case .invalidPanel(let identifier):
            "Panel \(identifier) has invalid geometry."
        }
    }
}

// MARK: - PanelEditorProfileImporter
/// Read-only compatibility boundary for Panel Editor's undocumented `.ascconfig` schema.
nonisolated enum PanelEditorProfileImporter {
    // MARK: - Profiles
    static func loadProfiles(in directoryURL: URL) throws -> PanelEditorProfileLoadResult {
        let packageURLs = try FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        .filter { $0.pathExtension.caseInsensitiveCompare("ascconfig") == .orderedSame }
        .sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }

        var profiles: [PanelEditorProfile] = []
        var issues: [String] = []

        for packageURL in packageURLs {
            do {
                profiles.append(try loadProfile(at: packageURL))
            }
            catch {
                issues.append("\(packageURL.lastPathComponent): \(error.localizedDescription)")
            }
        }

        return PanelEditorProfileLoadResult(profiles: profiles, issues: issues)
    }

    static func loadProfile(at packageURL: URL) throws -> PanelEditorProfile {
        let infoURL = packageURL.appending(path: "Contents/Info.plist")
        let definitionsURL = packageURL.appending(
            path: "Contents/Resources/PanelDefinitions.plist"
        )

        guard FileManager.default.fileExists(atPath: definitionsURL.path) else {
            throw PanelEditorProfileImportError.missingPanelDefinitions(packageURL)
        }

        let info = try propertyListDictionary(at: infoURL)
        let definitions = try propertyListDictionary(at: definitionsURL)
        let profileIdentifier =
            info["ASCConfigurationIdentifier"] as? String
            ?? packageURL.deletingPathExtension().lastPathComponent
        let displayName =
            info["ASCConfigurationDisplayName"] as? String
            ?? packageURL.deletingPathExtension().lastPathComponent

        return PanelEditorProfile(
            id: profileIdentifier,
            displayName: displayName,
            panels: try panels(
                from: definitions,
                profileIdentifier: profileIdentifier,
                profileDisplayName: displayName
            )
        )
    }

    static func panels(
        from definitions: [String: Any],
        profileIdentifier: String,
        profileDisplayName: String
    ) throws -> [PanelEditorPanel] {
        guard let rawPanels = definitions["Panels"] as? [String: Any] else {
            return []
        }

        return try rawPanels.compactMap { rawIdentifier, rawValue in
            guard let dictionary = rawValue as? [String: Any] else {
                return nil
            }

            return try panel(
                from: dictionary,
                rawIdentifier: rawIdentifier,
                profileIdentifier: profileIdentifier,
                profileDisplayName: profileDisplayName
            )
        }
        .sorted { first, second in
            if first.displayOrder != second.displayOrder {
                return first.displayOrder < second.displayOrder
            }

            return first.name.localizedStandardCompare(second.name) == .orderedAscending
        }
    }

    private static func panel(
        from dictionary: [String: Any],
        rawIdentifier: String,
        profileIdentifier: String,
        profileDisplayName: String
    ) throws -> PanelEditorPanel {
        guard let panelRect = rect(from: dictionary["Rect"] as? String) else {
            throw PanelEditorProfileImportError.invalidPanel(rawIdentifier)
        }

        let panelIdentifier = "\(profileIdentifier)::\(rawIdentifier)"
        var buttons: [PanelEditorButton] = []
        appendButtons(
            from: dictionary["PanelObjects"] as? [[String: Any]] ?? [],
            parentOrigin: .zero,
            panelIdentifier: panelIdentifier,
            to: &buttons
        )
        assignRightModifiers(in: &buttons)

        let associatedApplicationBundleIdentifiers =
            (dictionary["AssociatedApplications"] as? [[String: Any]] ?? [])
            .compactMap { application in
                (application["ApplicationBundleID"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { !$0.isEmpty }

        return PanelEditorPanel(
            id: panelIdentifier,
            rawIdentifier: rawIdentifier,
            profileDisplayName: profileDisplayName,
            name: dictionary["Name"] as? String ?? "Panel",
            displayOrder: (dictionary["DisplayOrder"] as? NSNumber)?.intValue ?? .max,
            size: panelRect.size,
            isDefaultHomePanel:
                dictionary["ShowPanelLocationString"] as? String == "DefaultHomePanel",
            associatedApplicationBundleIdentifiers: associatedApplicationBundleIdentifiers,
            buttons: buttons
        )
    }

    // MARK: - Objects
    private static func appendButtons(
        from objects: [[String: Any]],
        parentOrigin: CGPoint,
        panelIdentifier: String,
        to buttons: inout [PanelEditorButton]
    ) {
        for object in objects {
            guard let localRect = rect(from: object["Rect"] as? String) else {
                continue
            }

            let absoluteRect = localRect.offsetBy(
                dx: parentOrigin.x,
                dy: parentOrigin.y
            )

            switch object["PanelObjectType"] as? String {
            case "Button":
                buttons.append(
                    button(
                        from: object,
                        frame: absoluteRect,
                        panelIdentifier: panelIdentifier
                    )
                )

            case "Group":
                appendButtons(
                    from: object["PanelObjects"] as? [[String: Any]] ?? [],
                    parentOrigin: absoluteRect.origin,
                    panelIdentifier: panelIdentifier,
                    to: &buttons
                )

            default:
                continue
            }
        }
    }

    private static func button(
        from dictionary: [String: Any],
        frame: CGRect,
        panelIdentifier: String
    ) -> PanelEditorButton {
        let importedAction = importedAction(from: dictionary)
        let explicitTitle = (dictionary["DisplayText"] as? String)?.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let title =
            explicitTitle?.isEmpty == false
            ? explicitTitle!
            : importedAction.title
        let secondaryTitle =
            explicitTitle?.isEmpty == false
            ? nil
            : importedAction.key?.panelEditorShiftedTitle
        let rawIdentifier = dictionary["ID"] as? String ?? UUID().uuidString

        return PanelEditorButton(
            id: "\(panelIdentifier)::\(rawIdentifier)",
            frame: frame,
            title: title,
            secondaryTitle: secondaryTitle,
            fontSize: CGFloat((dictionary["FontSize"] as? NSNumber)?.doubleValue ?? 16),
            backgroundColor: color(from: dictionary["DisplayColor"] as? String),
            foregroundColor: color(from: dictionary["FontColor"] as? String),
            shape: buttonShape(for: importedAction.key, frame: frame),
            primaryAction: importedAction.action,
            secondaryAction: importedAction.action.addingShiftModifier,
            pressBehavior: importedAction.pressBehavior
        )
    }

    // MARK: - Modifier Sides
    /// Panel Editor can save the left key code for the modifiers on both sides of the
    /// space bar. Apps that bind a right-side modifier would never see one, so the
    /// rightmost duplicate becomes the right key unless the panel already has it.
    private static func assignRightModifiers(in buttons: inout [PanelEditorButton]) {
        for left in ModifierKey.allCases {
            guard let right = left.rightCounterpart,
                !buttons.contains(where: { $0.primaryAction == .modifier(right) })
            else { continue }
            let candidates = buttons.indices.filter {
                buttons[$0].primaryAction == .modifier(left)
            }
            guard
                let first = candidates.min(by: {
                    buttons[$0].frame.midX < buttons[$1].frame.midX
                }),
                let last = candidates.max(by: {
                    buttons[$0].frame.midX < buttons[$1].frame.midX
                }),
                buttons[first].frame.midX < buttons[last].frame.midX
            else { continue }
            buttons[last] = buttons[last].replacingPrimaryAction(with: .modifier(right))
        }
    }

    private static func buttonShape(for key: Key?, frame: CGRect) -> PanelEditorButtonShape {
        guard key == .return, frame.height > frame.width else {
            return .rectangle
        }

        return .isoReturn
    }

    // MARK: - Actions
    private static func importedAction(from button: [String: Any]) -> ImportedAction {
        guard let actions = button["Actions"] as? [[String: Any]], !actions.isEmpty else {
            return .unsupported
        }

        if actions.count == 1, let type = actions[0]["ActionType"] as? String {
            let parameters = actions[0]["ActionParam"] as? [String: Any] ?? [:]
            switch type {
            case "ActionToolbarVisibility":
                guard let number = parameters["ToolbarVisibilityChangeMode"] as? NSNumber,
                    CFGetTypeID(number) != CFBooleanGetTypeID(),
                    let mode = Int(exactly: number),
                    let change = ToolbarVisibilityChange(rawValue: mode)
                else { return .unsupported }
                switch parameters["PanelID"] as? String {
                case "ACSH.systemPanel.dynamic.bestFunctionKeys":
                    if change == .toggle { return ImportedAction(.toggleFunctionToolbar) }
                    return ImportedAction(.panel(.functionToolbar(visible: change == .show)))
                case "ACSH.systemPanel.dynamic.bestSuggestions":
                    return ImportedAction(.panel(.suggestions(change)))
                default: return .unsupported
                }
            case "ActionOpenPanelEditor":
                return ImportedAction(.panel(.openEditor))
            case "ActionOpenPanel":
                guard let id = parameters["PanelID"] as? String, !id.isEmpty,
                    !id.hasPrefix("ACSH.systemPanel.") || id == "ACSH.systemPanel.dynamic.bestKB"
                else {
                    return .unsupported
                }
                return ImportedAction(.panel(.open(id)))
            case "ActionBack":
                return ImportedAction(.panel(.back))
            case "ActionSystem":
                guard let name = parameters["Action"] as? String,
                    let control = SystemControl(panelAction: name)
                else { return .unsupported }
                return ImportedAction(.system(control))
            default:
                break
            }
        }

        // Decode the entire recording before enabling it. Dropping even one unsupported
        // event could change the meaning of the remaining keys (especially a shortcut).
        var events: [[String: Any]] = []
        var sticky = false
        var momentary = false
        for action in actions {
            if action["ActionType"] as? String == "ActionPerformKeyMacro" {
                guard let parameters = action["ActionParam"] as? [String: Any],
                    let recording = (parameters["Events"] ?? parameters["Actions"])
                        as? [[String: Any]],
                    !recording.isEmpty
                else { return .unsupported }
                events.append(contentsOf: recording)
                sticky = sticky || parameters["isStickyKey"] as? Bool == true
                momentary = momentary || parameters["shouldNotLockModifier"] as? Bool == true
            }
            else {
                events.append(action)
            }
        }

        var steps: [KeyMacroStep] = []
        for event in events {
            guard let parameters = event["ActionParam"] as? [String: Any] else {
                return .unsupported
            }
            switch event["ActionType"] as? String {
            case "ActionPressKeyCode":
                guard let key = key(from: parameters),
                    var flags = modifiers(from: parameters["Modifiers"])
                else { return .unsupported }
                flags.subtract(key.intrinsicModifiers)
                if let modifier = key.modifierKey { flags.subtract(modifier.modifiers) }
                steps.append(.key(KeyStroke(key, modifiers: flags)))
                momentary = momentary || parameters["shouldNotLockModifier"] as? Bool == true
            case "ActionPressKeyCharSequence":
                guard let string = parameters["CharString"] as? String, !string.isEmpty else {
                    return .unsupported
                }
                steps.append(.text(string))
            default:
                return .unsupported
            }
        }

        let behavior: KeyPressBehavior = sticky ? .sticky : .pressAndRelease
        if steps.count == 1, case .key(let stroke) = steps[0] {
            if let modifier = stroke.key.modifierKey {
                return ImportedAction(
                    .modifier(modifier),
                    key: stroke.key,
                    behavior: momentary ? .momentary : .oneShot
                )
            }
            return ImportedAction(
                .keyStroke(stroke),
                key: stroke.key,
                behavior: stroke.key == .capsLock ? .pressAndRelease : behavior
            )
        }
        // Literal strings must preserve case and whitespace even under Caps Lock.
        return ImportedAction(.macro(steps), behavior: behavior)
    }

    // MARK: - Virtual Key Codes
    private static func key(from parameters: [String: Any]) -> Key? {
        guard parameters["UsesMacKeyCode"] == nil || parameters["UsesMacKeyCode"] is Bool
        else { return nil }
        if parameters["UsesMacKeyCode"] as? Bool == true
            || (parameters["UsesMacKeyCode"] == nil && parameters["USBKeyCode"] == nil)
        {
            guard let number = parameters["MacKeyCode"] as? NSNumber,
                CFGetTypeID(number) != CFBooleanGetTypeID(),
                let code = UInt16(exactly: number)
            else { return nil }
            return Key(rawValue: code)
        }

        guard let number = parameters["USBKeyCode"] as? NSNumber,
            CFGetTypeID(number) != CFBooleanGetTypeID(),
            let usage = Int(exactly: number)
        else { return nil }
        return USBKeyCodeMap.key(for: usage)
    }

    // MARK: - Modifier Flags
    private static func modifiers(from value: Any?) -> KeyModifiers? {
        guard let value else { return [] }
        guard let number = value as? NSNumber,
            CFGetTypeID(number) != CFBooleanGetTypeID(),
            let raw = UInt64(exactly: number)
        else { return nil }

        let flags = CGEventFlags(rawValue: raw)
        var modifiers: KeyModifiers = []

        if flags.contains(.maskCommand) { modifiers.insert(.command) }
        if flags.contains(.maskShift) { modifiers.insert(.shift) }
        if flags.contains(.maskAlternate) { modifiers.insert(.option) }
        if flags.contains(.maskControl) { modifiers.insert(.control) }
        if flags.contains(.maskAlphaShift) { modifiers.insert(.capsLock) }
        if flags.contains(.maskSecondaryFn) { modifiers.insert(.function) }
        if flags.contains(.maskNumericPad) { modifiers.insert(.numericPad) }
        if flags.contains(.maskHelp) { modifiers.insert(.help) }

        return modifiers
    }

    // MARK: - Values
    private static func propertyListDictionary(at url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        let value = try PropertyListSerialization.propertyList(from: data, format: nil)

        guard let dictionary = value as? [String: Any] else {
            throw PanelEditorProfileImportError.invalidPropertyList(url)
        }

        return dictionary
    }

    private static func rect(from string: String?) -> CGRect? {
        guard let string else {
            return nil
        }

        let rect = NSRectFromString(string)

        guard
            rect.origin.x.isFinite,
            rect.origin.y.isFinite,
            rect.width.isFinite,
            rect.height.isFinite,
            rect.width > 0,
            rect.height > 0
        else {
            return nil
        }

        return rect
    }

    private static func color(from string: String?) -> PanelEditorColorComponents? {
        guard let string else {
            return nil
        }

        let components = string.split(whereSeparator: \Character.isWhitespace).compactMap {
            Double($0)
        }

        guard components.count == 4 else {
            return nil
        }

        return PanelEditorColorComponents(
            red: components[0].clampedToUnitInterval,
            green: components[1].clampedToUnitInterval,
            blue: components[2].clampedToUnitInterval,
            alpha: components[3].clampedToUnitInterval
        )
    }
}

// MARK: - ImportedAction
private nonisolated struct ImportedAction {
    let action: KeyAction
    let key: Key?
    let pressBehavior: KeyPressBehavior

    static let unsupported = Self(.none)

    // MARK: - Initialization
    init(_ action: KeyAction, key: Key? = nil, behavior: KeyPressBehavior = .pressAndRelease) {
        self.action = action
        self.key = key
        self.pressBehavior = behavior
    }

    // MARK: - Default Label
    var title: String {
        if let key { return key.panelEditorDisplayTitle }
        switch action {
        case .toggleFunctionToolbar, .panel(.functionToolbar): return "Toolbar"
        case .panel(.suggestions): return "Suggestions"
        case .panel(.openEditor): return "Open Panel Editor"
        case .panel(.back): return "Back"
        case .panel(.open): return "Open panel"
        case .system(let control): return control.presentation.title
        case .macro(let steps):
            if steps.count == 1, case .text(let string) = steps[0] {
                return String(string.prefix(32))
            }
            return "Macro"
        default: return ""
        }
    }
}

// MARK: - USBKeyCodeMap
private nonisolated enum USBKeyCodeMap {
    private static let keys: [Int: Key] = [
        4: .a, 5: .b, 6: .c, 7: .d, 8: .e, 9: .f, 10: .g, 11: .h,
        12: .i, 13: .j, 14: .k, 15: .l, 16: .m, 17: .n, 18: .o, 19: .p,
        20: .q, 21: .r, 22: .s, 23: .t, 24: .u, 25: .v, 26: .w, 27: .x,
        28: .y, 29: .z,
        30: .one, 31: .two, 32: .three, 33: .four, 34: .five,
        35: .six, 36: .seven, 37: .eight, 38: .nine, 39: .zero,
        40: .return, 41: .escape, 42: .delete, 43: .tab, 44: .space,
        45: .minus, 46: .equal, 47: .leftBracket, 48: .rightBracket,
        49: .backslash, 50: .backslash, 51: .semicolon, 52: .quote,
        53: .grave, 54: .comma, 55: .period, 56: .slash, 57: .capsLock,
        58: .f1, 59: .f2, 60: .f3, 61: .f4, 62: .f5, 63: .f6,
        64: .f7, 65: .f8, 66: .f9, 67: .f10, 68: .f11, 69: .f12,
        74: .home, 75: .pageUp, 76: .forwardDelete, 77: .end, 78: .pageDown,
        79: .rightArrow, 80: .leftArrow, 81: .downArrow, 82: .upArrow,
        83: .keypadClear, 84: .keypadDivide, 85: .keypadMultiply, 86: .keypadMinus, 87: .keypadPlus,
        88: .keypadEnter, 89: .keypad1, 90: .keypad2, 91: .keypad3,
        92: .keypad4, 93: .keypad5, 94: .keypad6, 95: .keypad7,
        96: .keypad8, 97: .keypad9, 98: .keypad0, 99: .keypadDecimal,
        100: .isoSection, 101: .contextualMenu, 103: .keypadEquals,
        104: .f13, 105: .f14, 106: .f15, 107: .f16,
        108: .f17, 109: .f18, 110: .f19, 111: .f20, 117: .help,
        127: .mute, 128: .volumeUp, 129: .volumeDown,
        133: .jisKeypadComma, 135: .jisUnderscore, 137: .jisYen, 144: .jisKana, 145: .jisEisu,
        224: .leftControl, 225: .leftShift, 226: .leftOption, 227: .leftCommand,
        228: .rightControl, 229: .rightShift, 230: .rightOption, 231: .rightCommand,
        232: .function,
    ]

    // MARK: - Lookup
    static func key(for usage: Int) -> Key? {
        keys[usage]
    }
}

// MARK: - Double Clamp
extension Double {
    fileprivate nonisolated var clampedToUnitInterval: Double {
        min(max(self, 0), 1)
    }
}
