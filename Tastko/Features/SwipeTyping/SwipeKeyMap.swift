import CoreGraphics
import Foundation

// MARK: - SwipeKeyMap
/// A panel's letter keys for swipe typing, in panel coordinates: which button types which
/// letter, each key's frame, and the decoder's key centres and pitch.
nonisolated struct SwipeKeyMap: Equatable, Sendable {
    /// A panel button that types one letter of the language's alphabet.
    struct LetterKey: Equatable, Sendable {
        let id: String
        let frame: CGRect
        let letter: Character
    }

    let keys: SwipeDecoder.Keys
    private let letterKeys: [LetterKey]
    private let lettersByID: [String: Character]
    private let centresArray: [CGPoint]
    private let invPitchWidth: CGFloat
    private let invPitchHeight: CGFloat

    /// How far from the nearest letter key's centre, in pitches, a swipe may end and still
    /// type: past it the pointer clearly left the letters, which cancels the swipe. The decoder
    /// itself takes last letters up to 2.1 pitches from where the pointer was released.
    static let releaseReach = 2.0
    private static let releaseReachSquared: CGFloat = releaseReach * releaseReach

    // MARK: - Building
    /// The map for `letterKeys`, or nil with fewer than two distinct letters. When two buttons
    /// type the same letter, the first one's centre is the decoder's.
    init?(letterKeys: [LetterKey]) {
        var centres: [Character: CGPoint] = [:]
        centres.reserveCapacity(letterKeys.count)
        var centresArray: [CGPoint] = []
        centresArray.reserveCapacity(letterKeys.count)
        for key in letterKeys where centres[key.letter] == nil {
            let centre = CGPoint(x: key.frame.midX, y: key.frame.midY)
            centres[key.letter] = centre
            centresArray.append(centre)
        }
        guard centres.count >= 2 else { return nil }
        self.letterKeys = letterKeys
        self.centresArray = centresArray
        lettersByID = Dictionary(
            letterKeys.map { ($0.id, $0.letter) },
            uniquingKeysWith: { first, _ in first }
        )
        let pitch = Self.pitch(of: letterKeys)
        invPitchWidth = pitch.width > 0 ? 1 / pitch.width : 0
        invPitchHeight = pitch.height > 0 ? 1 / pitch.height : 0
        keys = SwipeDecoder.Keys(centres: centres, pitch: pitch)
    }

    // MARK: - Lookup
    func letter(for buttonID: String) -> Character? {
        lettersByID[buttonID]
    }

    /// The letter key under `point`, if any.
    func letterKey(at point: CGPoint) -> LetterKey? {
        letterKeys.first { $0.frame.contains(point) }
    }

    /// Whether `point` lies within `releaseReach` pitches of a letter key's centre.
    func isNearLetters(_ point: CGPoint) -> Bool {
        guard invPitchWidth > 0, invPitchHeight > 0 else { return false }
        for centre in centresArray {
            let dx = (point.x - centre.x) * invPitchWidth
            let dy = (point.y - centre.y) * invPitchHeight
            if dx * dx + dy * dy <= Self.releaseReachSquared { return true }
        }
        return false
    }

    // MARK: - Pitch
    /// The distance between neighbouring keys' centres: across, the median gap to the nearest
    /// key to the right in the same row; down, the median gap between rows. A key's own size
    /// stands in when the panel has no neighbour that way.
    static func pitch(of letterKeys: [LetterKey]) -> CGSize {
        let frames = letterKeys.map(\.frame)
        let typical = CGSize(
            width: median(frames.map(\.width)) ?? 1,
            height: median(frames.map(\.height)) ?? 1
        )
        let halfRowHeight = typical.height * 0.5
        var across: [CGFloat] = []
        across.reserveCapacity(frames.count)
        for frame in frames {
            var nearest = CGFloat.infinity
            let midX = frame.midX
            let midY = frame.midY
            for other in frames {
                let dx = other.midX - midX
                if dx > 0, dx < nearest, abs(other.midY - midY) < halfRowHeight {
                    nearest = dx
                }
            }
            if nearest.isFinite { across.append(nearest) }
        }
        var rows: [CGFloat] = []
        for y in frames.map(\.midY).sorted()
        where rows.last.map({ y - $0 >= halfRowHeight }) ?? true {
            rows.append(y)
        }
        let down = zip(rows, rows.dropFirst()).map { $1 - $0 }
        return CGSize(
            width: median(across) ?? typical.width,
            height: median(down) ?? typical.height
        )
    }

    private static func median(_ values: [CGFloat]) -> CGFloat? {
        guard !values.isEmpty else { return nil }
        return values.sorted()[values.count / 2]
    }
}
