import CoreGraphics
import Foundation

// MARK: - SwipePathFilter
/// Takes jank out of a pointer's path before the decoder reads it. A mouse, trackpad or head
/// pointer jerks back and forth where a finger glides, and the decoder reads every sharp
/// reversal as a turn some letter of the word must explain, so one jank can cost the right word.
///
/// A stretch where the pointer goes back against the way it was heading and then comes forward
/// to where it was, within `reach` key pitches of travel, is cut out, and the time it took with
/// it. A word's own reversals stay: they go ahead to a letter and back ("and" turns back at n),
/// or start the path ("pop"). Measured on Hex's synthetic swipe paths with simulated janks added
/// (a benchmark outside this repository), it recovered most of the words the janks cost and left
/// clean paths' readings as they were.
nonisolated enum SwipePathFilter {
    /// The longest jank cut out, in key pitches of travel there and back.
    static let reach = 1.6
    /// How close (pitches) the pointer must come back to an earlier point.
    static let returnRadius = 0.25
    /// How far behind (pitches) the point where it was heading the pointer must have gone.
    static let backDistance = 0.15
    /// How much path before a point says which way the pointer was heading there: short, so
    /// that just past a corner it is the new way, not a chord across the corner.
    static let headingLength = 0.12

    // MARK: - Filtering
    /// `points` (with their `times`) without back-and-forth janks. `pitch` is the distance
    /// between neighbouring keys' centres, in the points' units.
    static func withoutJank(
        _ points: [CGPoint],
        times: [TimeInterval],
        pitch: Double,
        reach: Double = reach
    ) -> (points: [CGPoint], times: [TimeInterval]) {
        guard points.count == times.count, points.count >= 3, pitch > 0 else {
            return (points, times)
        }
        var kept: [CGPoint] = []
        var keptTimes: [TimeInterval] = []
        var arcs: [Double] = []
        kept.reserveCapacity(points.count)
        keptTimes.reserveCapacity(points.count)
        arcs.reserveCapacity(points.count)
        kept.append(points[0])
        keptTimes.append(times[0])
        arcs.append(0)
        var pending: TimeInterval = 0
        let eps = 1e-6 * pitch
        let epsSq = eps * eps
        let radius = returnRadius * pitch
        let radiusSq = radius * radius
        let minLoopArc = 2.5 * radius
        let window = reach * pitch
        let minHeading = headingLength * pitch
        let back = backDistance * pitch
        var windowStart = 0
        for i in 1..<points.count {
            pending += max(0, times[i] - times[i - 1])
            let point = points[i]
            let lastPoint = kept[kept.count - 1]
            let stepSq = squaredDistance(lastPoint, point)
            // A still pointer sends no new place: its time goes to the next point's step.
            guard stepSq > epsSq else { continue }
            let step = stepSq.squareRoot()
            let arc = arcs[arcs.count - 1] + step
            // Advance monotonic lower bound for `arc - arcs[j] <= window`.
            while windowStart < kept.count, arc - arcs[windowStart] > window {
                windowStart += 1
            }
            // The earliest kept point within `reach` of travel the pointer came back to, after
            // going back behind it. Scanning forward from `windowStart` and stopping on the first
            // match finds the exact same earliest `j` without scanning every later candidate.
            var loopStart: Int?
            var j = windowStart
            while j < kept.count, arc - arcs[j] >= minLoopArc {
                if squaredDistance(kept[j], point) <= radiusSq,
                    wentBack(
                        from: j,
                        kept: kept,
                        arcs: arcs,
                        to: point,
                        minHeading: minHeading,
                        back: back
                    )
                {
                    loopStart = j
                    break
                }
                j += 1
            }
            let nextArc: Double
            if let loopStart {
                kept.removeSubrange((loopStart + 1)...)
                keptTimes.removeSubrange((loopStart + 1)...)
                arcs.removeSubrange((loopStart + 1)...)
                if windowStart > loopStart { windowStart = loopStart }
                // Back where the jank began: nothing new to keep, and its time is gone.
                let newLastSq = squaredDistance(kept[kept.count - 1], point)
                if newLastSq <= epsSq {
                    pending = 0
                    continue
                }
                nextArc = arcs[arcs.count - 1] + newLastSq.squareRoot()
            }
            else {
                nextArc = arc
            }
            let time = keptTimes[keptTimes.count - 1] + pending
            pending = 0
            arcs.append(nextArc)
            kept.append(point)
            keptTimes.append(time)
        }
        return (kept, keptTimes)
    }

    // MARK: - Reversals
    /// Whether the pointer, between kept point `j` and `point`, went back behind `j` against
    /// the way it was heading there and then came forward again. A word that reverses at a
    /// letter goes ahead and comes back past `j`, which this leaves alone, and the start of the
    /// path has no heading yet.
    private static func wentBack(
        from j: Int,
        kept: [CGPoint],
        arcs: [Double],
        to point: CGPoint,
        minHeading: Double,
        back: Double
    ) -> Bool {
        let baseArc = arcs[j]
        var k = j
        while k > 0, baseArc - arcs[k] < minHeading { k -= 1 }
        guard baseArc - arcs[k] >= minHeading else { return false }
        let origin = kept[j]
        let dx = Double(origin.x - kept[k].x)
        let dy = Double(origin.y - kept[k].y)
        let lengthSq = dx * dx + dy * dy
        guard lengthSq > 0 else { return false }
        let invLength = 1.0 / lengthSq.squareRoot()
        let count = kept.count
        guard j + 1 < count else { return false }
        var farthestBack = Double.infinity
        for idx in (j + 1)..<count {
            let p = kept[idx]
            let proj = (Double(p.x - origin.x) * dx + Double(p.y - origin.y) * dy) * invLength
            if proj < farthestBack { farthestBack = proj }
        }
        guard farthestBack < -back else { return false }
        let pointAhead =
            (Double(point.x - origin.x) * dx + Double(point.y - origin.y) * dy) * invLength
        return pointAhead - farthestBack > back
    }

    @inline(__always) private static func squaredDistance(_ a: CGPoint, _ b: CGPoint) -> Double {
        let dx = Double(a.x - b.x)
        let dy = Double(a.y - b.y)
        return dx * dx + dy * dy
    }
}
