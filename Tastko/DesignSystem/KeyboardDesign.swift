import SwiftUI

// MARK: - KeyboardDesign
enum KeyboardDesign {
    nonisolated enum Metrics {
        static let windowRadius: CGFloat = 16
        static let keySkirtHeight: CGFloat = 2.5
        static let keyFaceInset: CGFloat = 1
        static let keyInset: CGFloat = 2
        static let panelInset: CGFloat = 5
        static let rowSpacing: CGFloat = 8
        static let rowInset: CGFloat = 12
        static let functionToolbarVerticalInset: CGFloat = 2
        static let companionHeight: CGFloat = 28
        static let companionSpacing: CGFloat = 8
        static let suggestionHeight: CGFloat = 32
        static let suggestionTopInset: CGFloat = 7
        static let suggestionBottomInset: CGFloat = 2
        static let suggestionInset: CGFloat = 16
        static let toolbarButtonInset: CGFloat = 11
        static let titlebarButtonSize: CGFloat = 26
        static let compactWidth: CGFloat = 240
    }

    enum Typography {
        static let title = Font.system(size: 13, weight: .semibold)
        static let toolbar = Font.system(size: 12, weight: .medium)
        static let titlebarIcon = Font.system(size: 14, weight: .medium)
        static let windowIcon = Font.system(size: 10, weight: .semibold)
        static let suggestion = Font.system(size: 15, weight: .medium)
        static let suggestionPrefix = suggestion.weight(.regular)
        static let suggestionCompletion = suggestion.weight(.semibold)

        // MARK: - Scaled Key Labels
        static func key(size: CGFloat, height: CGFloat) -> Font {
            let minimumSize = min(10, height * 0.6)
            return .system(size: max(minimumSize, size * 0.94), weight: .medium)
        }

        // MARK: - Secondary Key Labels
        static func secondaryKey(height: CGFloat) -> Font {
            .system(size: min(height * 0.33, max(7, height * 0.25)), weight: .semibold)
        }
    }
}
