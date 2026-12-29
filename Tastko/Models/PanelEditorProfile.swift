import CoreGraphics
import Foundation

// MARK: - PanelEditorColorComponents
nonisolated struct PanelEditorColorComponents: Codable, Equatable, Hashable, Sendable {
    let red: Double
    let green: Double
    let blue: Double
    let alpha: Double
}

// MARK: - PanelEditorButtonShape
nonisolated enum PanelEditorButtonShape: Codable, Equatable, Hashable, Sendable {
    case rectangle
    case isoReturn
}

// MARK: - PanelEditorButton
nonisolated struct PanelEditorButton: Codable, Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let frame: CGRect
    let title: String
    let secondaryTitle: String?
    let fontSize: CGFloat
    let backgroundColor: PanelEditorColorComponents?
    let foregroundColor: PanelEditorColorComponents?
    let shape: PanelEditorButtonShape
    let primaryAction: KeyAction
    let secondaryAction: KeyAction
    let pressBehavior: KeyPressBehavior

    // MARK: - Action Replacement
    func replacingPrimaryAction(with action: KeyAction) -> Self {
        Self(
            id: id,
            frame: frame,
            title: title,
            secondaryTitle: secondaryTitle,
            fontSize: fontSize,
            backgroundColor: backgroundColor,
            foregroundColor: foregroundColor,
            shape: shape,
            primaryAction: action,
            secondaryAction: action.addingShiftModifier,
            pressBehavior: pressBehavior
        )
    }
}

// MARK: - PanelEditorPanel
nonisolated struct PanelEditorPanel: Codable, Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let rawIdentifier: String
    let profileDisplayName: String
    let name: String
    let displayOrder: Int
    let size: CGSize
    let isDefaultHomePanel: Bool
    let associatedApplicationBundleIdentifiers: [String]
    let buttons: [PanelEditorButton]
    /// Precomputed once per panel to avoid repeated O(N) filtering and rect unions during layout.
    let visibleButtons: [PanelEditorButton]
    /// Precomputed layout bounding box across `visibleButtons`.
    let layoutBounds: CGRect

    // MARK: - Initialization
    init(
        id: String,
        rawIdentifier: String,
        profileDisplayName: String,
        name: String,
        displayOrder: Int,
        size: CGSize,
        isDefaultHomePanel: Bool,
        associatedApplicationBundleIdentifiers: [String],
        buttons: [PanelEditorButton]
    ) {
        self.id = id
        self.rawIdentifier = rawIdentifier
        self.profileDisplayName = profileDisplayName
        self.name = name
        self.displayOrder = displayOrder
        self.size = size
        self.isDefaultHomePanel = isDefaultHomePanel
        self.associatedApplicationBundleIdentifiers = associatedApplicationBundleIdentifiers
        self.buttons = buttons
        let visible = buttons.filter {
            $0.primaryAction != .toggleFunctionToolbar
                && $0.secondaryAction != .toggleFunctionToolbar
        }
        self.visibleButtons = visible
        let bounds = visible.reduce(CGRect.null) { $0.union($1.frame) }
        self.layoutBounds = bounds.isNull ? CGRect(origin: .zero, size: size) : bounds
    }

    // MARK: - Codable
    private enum CodingKeys: String, CodingKey {
        case id
        case rawIdentifier
        case profileDisplayName
        case name
        case displayOrder
        case size
        case isDefaultHomePanel
        case associatedApplicationBundleIdentifiers
        case buttons
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            rawIdentifier: try container.decode(String.self, forKey: .rawIdentifier),
            profileDisplayName: try container.decode(String.self, forKey: .profileDisplayName),
            name: try container.decode(String.self, forKey: .name),
            displayOrder: try container.decode(Int.self, forKey: .displayOrder),
            size: try container.decode(CGSize.self, forKey: .size),
            isDefaultHomePanel: try container.decode(Bool.self, forKey: .isDefaultHomePanel),
            associatedApplicationBundleIdentifiers: try container.decode(
                [String].self,
                forKey: .associatedApplicationBundleIdentifiers
            ),
            buttons: try container.decode([PanelEditorButton].self, forKey: .buttons)
        )
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(rawIdentifier, forKey: .rawIdentifier)
        try container.encode(profileDisplayName, forKey: .profileDisplayName)
        try container.encode(name, forKey: .name)
        try container.encode(displayOrder, forKey: .displayOrder)
        try container.encode(size, forKey: .size)
        try container.encode(isDefaultHomePanel, forKey: .isDefaultHomePanel)
        try container.encode(
            associatedApplicationBundleIdentifiers,
            forKey: .associatedApplicationBundleIdentifiers
        )
        try container.encode(buttons, forKey: .buttons)
    }

    // MARK: - Equatable & Hashable
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
            && lhs.rawIdentifier == rhs.rawIdentifier
            && lhs.profileDisplayName == rhs.profileDisplayName
            && lhs.name == rhs.name
            && lhs.displayOrder == rhs.displayOrder
            && lhs.size == rhs.size
            && lhs.isDefaultHomePanel == rhs.isDefaultHomePanel
            && lhs.associatedApplicationBundleIdentifiers
                == rhs.associatedApplicationBundleIdentifiers
            && lhs.buttons == rhs.buttons
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(rawIdentifier)
        hasher.combine(profileDisplayName)
        hasher.combine(name)
        hasher.combine(displayOrder)
        hasher.combine(size.width)
        hasher.combine(size.height)
        hasher.combine(isDefaultHomePanel)
        hasher.combine(associatedApplicationBundleIdentifiers)
        hasher.combine(buttons)
    }
}

// MARK: - PanelEditorProfile
nonisolated struct PanelEditorProfile: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let displayName: String
    let panels: [PanelEditorPanel]
}
