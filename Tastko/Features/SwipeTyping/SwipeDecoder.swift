// Ported from Hex (github.com/anomalyco/hex, revision 9338afc,
// ios/HEXShared/FullKeyboard/SwipeDecoder.swift). MIT license: see
// Resources/TypingModel/LICENSE-hex.txt and SOURCE-hex.md.

import CoreGraphics
import Foundation
import Synchronization

// MARK: - SwipeDecoder

/// Reads a pointer's path across the letter keys as a word.
///
/// A shape-matching decoder after SHARK2 (Kristensson and Zhai, 2004) and the template
/// matching of Gboard's published gesture decoders, written for Hex:
/// 1. The path is resampled to evenly spaced points in key pitches (a key's width plus a
///    gap across, a row's height plus a gap down), so a slip of half a key counts the same
///    either way.
/// 2. Words come from the typing model's word list, which is sorted letter by letter: the
///    words starting on a key near where the finger went down are one range of it per
///    letter. Of those, only words ending on a key near where it lifted, with every key near
///    the path and an ideal path (the polyline through their keys' centres) about as long,
///    are scored.
/// 3. Each is scored on where its ideal path runs against the gesture (location: a quick
///    point-by-point pass, then dynamic time warping for the best few, which follows a
///    finger that hurries and slows), on its shape alone (both paths moved to one centre
///    and size), and on how near the finger went down and lifted to its first and last keys;
/// 4. the best few also on how their keys account for where the finger turned and where it
///    slowed (`Evidence`, from the touches' times): a turn or a pause needs a key of the
///    word near it, and a key the word goes straight through needs a pause on it. A
///    straight stroke runs over the letters between its ends, so the path alone can't tell
///    "tired" from "tied" (one line from i to e) or "wire" from "write"; the finger slowing
///    on r can,
/// 5. and weighed with the model's frequency of the word after the word before.
///
/// Nothing is built ahead or kept: each swipe reads the memory-mapped model in place
/// (`TypingDecoderModel.withCodes`), so the decoder holds no memory between swipes.
///
/// Hex tuned it on synthetic finger swipes on iPhone key geometry; Tastko reads mouse, trackpad
/// and head-pointer paths with the same parameters.
nonisolated struct SwipeDecoder: Sendable {
    /// Tuned on synthetic swipes of the autocorrect benchmark's held-out dev sentences
    /// (English and Spanish; clean, neat, typical and sloppy fingers; experiment folder
    /// 2026-11-20-hex-swipe-typing), never on its test sentences; the turn and pause
    /// parameters also on mined dev sets of words that share a path, with fingers that stop
    /// at every key, keep most of their speed through a straight-on key, or hesitate between
    /// keys.
    struct Parameters: Equatable, Sendable {
        /// Points the gesture and each word's ideal path are resampled to.
        var samples = 32
        /// Keys this many pitches from where the finger went down (lifted) may start (end)
        /// the word: the nearest few.
        var startRadius = 1.6
        var endRadius = 2.1
        var maxStartKeys = 4
        var maxEndKeys = 8
        /// Every key of a word passes at most this far from the path (pitches).
        var nearRadius = 1.5
        /// How much shorter or longer than the gesture a word's ideal path may be.
        var minLengthRatio = 0.4
        var maxLengthRatio = 1.8
        /// How far from its first and last keys' centres a finger goes down and lifts: most
        /// within the first spread, the rest (`stray`) within the wider second, so a near
        /// miss costs much and a far one no more than the path's shape can make up.
        var startSigma = 0.3
        var endSigma = 0.3
        var startStraySigma = 0.8
        var endStraySigma = 0.9
        var stray = 0.25
        /// Nats per mean squared pitch between the paths, and per mean squared distance
        /// between their shapes (each scaled to a unit box).
        var locationWeight = 30.0
        var shapeWeight = 60.0
        /// Weight of the word model's cost, -ln P(word | word before).
        var lmWeight = 1.0
        /// Words of the quick pass the aligned pass scores again.
        var shortlist = 80
        /// Past this many words, only the likeliest by how near their keys lie to the path
        /// (and their frequency) get the quick pass, which keeps a long, loose swipe fast.
        var prefilter = 1500
        /// How far (a share of the samples) the aligned pass may run ahead or behind.
        var band = 0.1
        /// The shortest path read as a swipe (pitches).
        var minimumLength = 0.6
        /// A contraction ("I'm") whose first word ("I") never follows the word before in the
        /// model's pairs costs this much more: those first words follow thousands of words, so
        /// a missing pair is evidence against it ("with us in", not "with us I'm").
        var contractionMissingPair = 3.0

        // Where the finger turned or slowed (`Evidence`): the keys of the word read must
        // account for them, in order.
        /// The path is read for turns and pauses every this many pitches.
        var evidenceStep = 0.1
        /// A turn is the change of direction between this much path before a point and after it:
        /// none under `turnFrom` degrees, full evidence from `turnFull`.
        var turnWindow = 0.2
        var turnFrom = 35.0
        var turnFull = 120.0
        /// A pause is time spent per pitch over this much path each side, against the swipe's
        /// median: none under `dwellFrom` times the median, full evidence from `dwellFull`.
        var dwellWindow = 0.1
        var dwellFrom = 1.3
        var dwellFull = 4.0
        /// Weaker turns and pauses are ignored, and of two nearer than `evidenceSpacing`
        /// (pitches along the path) only the stronger counts; none counts this near either end,
        /// which the first and last keys account for.
        var evidenceFloor = 0.1
        var evidenceSpacing = 0.8
        var evidenceGuard = 0.7
        /// How far a key may lie from the turn or pause it accounts for (pitches): a spread,
        /// and the farthest.
        var evidenceSigma = 0.35
        var evidenceReach = 1.4
        /// Nats for a full-strength turn or pause no key of the word accounts for (the finger
        /// slowed on a letter the word lacks), for a key the word goes straight through with
        /// no pause there (only when the path has times), and for a key the word turns at
        /// without a turn or pause there.
        var unexplainedCost = 6.0
        var straightKeyCost = 2.5
        var cornerKeyCost = 2.0
        /// A word's key it turns at by less than this (degrees) is one it goes straight through.
        var straightAngle = 20.0

        /// -ln of a point landing `squared` (pitches²) from a key's centre, under the mixture
        /// of a tight spread and a stray one; 0 at the centre.
        func cost(_ squared: Double, sigma: Double, stray strayingSigma: Double) -> Double {
            let near = (1 - stray) / (sigma * sigma)
            let far = stray / (strayingSigma * strayingSigma)
            let density =
                near * exp(-squared / (2 * sigma * sigma)) + far
                * exp(-squared / (2 * strayingSigma * strayingSigma))
            return log((near + far) / max(density, .leastNormalMagnitude))
        }
    }

    /// The cost (-ln P) of a common English contraction ("isn't", "we're"), about a word ranked
    /// 1,500th: Google Books splits contractions ("do n't"), so the model's counts for them
    /// are far too low.
    static let contractionCost = 7.5

    /// The cost of English contraction `word` by how often a chat uses it: the commonest ("I'm",
    /// "don't", "it's") like a word ranked about 300th, common ones at `base`, the rest ("he'll",
    /// "ma'am") about 10,000th.
    static func costOfContraction(_ word: String, base: Double = contractionCost) -> Double {
        let lower = word.lowercased()
        if commonestContractions.contains(lower) { return base - 1.5 }
        if commonContractions.contains(lower) { return base }
        return base + 2
    }

    private static let commonestContractions: Set<String> = [
        "i'm", "don't", "it's", "i'll", "can't", "that's", "didn't", "you're", "i've", "doesn't",
    ]
    private static let commonContractions: Set<String> = [
        "isn't", "there's", "let's", "won't", "what's", "he's", "she's", "wasn't", "i'd", "we're",
        "they're", "haven't", "couldn't", "wouldn't", "aren't", "you'll", "we'll", "shouldn't",
        "you've",
    ]
    /// The cost of one of your own words (as Spatial autocorrect's `userWordCost`).
    static let ownWordCost = 11.0

    struct Candidate: Equatable, Sendable {
        /// The word as the model spells it: lowercase, with its accents and apostrophes.
        var text: String
        var cost: Double
    }

    struct Reading: Equatable, Sendable {
        /// Best first.
        var candidates: [Candidate]
        /// Words that passed the key filters and were scored.
        var scored: Int
    }

    /// Words read beside the model's, each with its own cost (-ln P(word)): words the model
    /// lacks or barely counts, such as English contractions (Google Books splits "don't" into
    /// "do n't", so its "don't" is as rare as "tom"), and your own words.
    struct ExtraWords: Sendable {
        private(set) var codes: [[UInt8]] = []
        private(set) var texts: [String] = []
        private(set) var costs: [Double] = []
        /// The model's index of the same word, for its pairs; nil when it lacks it.
        private(set) var modelIndex: [Int?] = []
        /// A contraction's first word in the model ("i" for "I'm", "do" for "don't"), whose
        /// pairs weigh it after the word before; nil for other words.
        private(set) var heads: [Int?] = []

        init() {}

        /// `words` as you'd see them ("I'm", "don't"), each with `cost` unless the model's
        /// own is lower; a word with a letter the model lacks is left out, and a repeat once.
        init(_ words: [String], cost: Double, model: TypingDecoderModel) {
            add(words, cost: cost, model: model)
        }

        init(_ words: [String], cost: (String) -> Double, model: TypingDecoderModel) {
            add(words, cost: cost, model: model)
        }

        var isEmpty: Bool { texts.isEmpty }
        var count: Int { texts.count }

        mutating func add(_ words: [String], cost: Double, model: TypingDecoderModel) {
            add(words, cost: { _ in cost }, model: model)
        }

        mutating func add(
            _ words: [String],
            cost: (String) -> Double,
            model: TypingDecoderModel,
            contractions: Bool = false
        ) {
            var seen = Set(codes)
            for word in words {
                guard word.count >= 2, let encoded = model.encode(word.lowercased()),
                    seen.insert(encoded).inserted
                else { continue }
                codes.append(encoded)
                texts.append(word)
                costs.append(cost(word))
                modelIndex.append(model.index(ofCodes: encoded))
                heads.append(
                    contractions
                        ? Self.head(of: word.lowercased()).flatMap { model.index(of: $0) } : nil
                )
            }
        }

        /// A contraction's first word: "do" for "don't", "i" for "I'm".
        static func head(of contraction: String) -> String? {
            if contraction.hasSuffix("n't") { return String(contraction.dropLast(3)) }
            guard let apostrophe = contraction.firstIndex(of: "'") else { return nil }
            return String(contraction[..<apostrophe])
        }
    }

    let model: TypingDecoderModel
    var parameters: Parameters
    /// Words and two-word expressions never offered (`OffensiveWords`), as for Spatial
    /// autocorrect: never read from a swipe.
    var neverSuggest = NeverSuggest() {
        didSet { rebuildExcludedBits() }
    }
    var extraWords = ExtraWords() {
        didSet {
            extraIndices = Set(extraWords.modelIndex.compactMap { $0 })
            rebuildExcludedBits()
        }
    }
    /// The model's words that `extraWords` also has, read only as extra words.
    private var extraIndices: Set<Int> = []
    /// Bitset combining `neverSuggest.words` and `extraIndices` for O(1) filtering.
    private var excludedBits: [UInt64] = []
    /// Cached layout-dependent word index, invariant to `parameters`, `neverSuggest`, and
    /// `extraWords`.
    private let indexCache = LayoutIndexCache()

    init(model: TypingDecoderModel, parameters: Parameters = Parameters()) {
        self.model = model
        self.parameters = parameters
    }

    private mutating func rebuildExcludedBits() {
        let wordCount = model.wordCount
        guard wordCount > 0, !neverSuggest.words.isEmpty || !extraIndices.isEmpty else {
            excludedBits = []
            return
        }
        var bits = [UInt64](repeating: 0, count: (wordCount + 63) >> 6)
        for i in neverSuggest.words where i >= 0 && i < wordCount {
            bits[i >> 6] |= 1 << (i & 63)
        }
        for i in extraIndices where i >= 0 && i < wordCount {
            bits[i >> 6] |= 1 << (i & 63)
        }
        excludedBits = bits
    }

    /// Prebuilds the layout index for `keys` ahead of the first swipe.
    func prepare(keys: Keys) {
        let pitch = Vec(x: Double(keys.pitch.width), y: Double(keys.pitch.height))
        guard pitch.x > 0, pitch.y > 0 else { return }
        _ = layoutIndex(for: keys, pitch: pitch)
    }

    private func layoutIndex(for keys: Keys, pitch: Vec) -> LayoutIndex? {
        if let cached = indexCache.get(for: keys) { return cached }
        guard let built = LayoutIndex(keys: keys, model: model, pitch: pitch) else { return nil }
        indexCache.set(built, for: keys)
        return built
    }

    /// The likeliest words for a swipe along `path` (the touch's points, first to last, in
    /// the keys' coordinates), best first; empty when it can't be read as one. `times` (each
    /// point's event timestamp) show where the pointer paused; without them only its turns
    /// count.
    // MARK: - Decoding
    func decode(
        _ path: [CGPoint],
        times: [TimeInterval]? = nil,
        keys: Keys,
        previous: String? = nil,
        limit: Int = 4
    ) -> [Candidate] {
        read(path, times: times, keys: keys, previous: previous, limit: limit).candidates
    }

    func read(
        _ path: [CGPoint],
        times: [TimeInterval]? = nil,
        keys: Keys,
        previous: String? = nil,
        limit: Int = 4
    ) -> Reading {
        let p = parameters
        let none = Reading(candidates: [], scored: 0)
        let pitch = Vec(x: Double(keys.pitch.width), y: Double(keys.pitch.height))
        guard pitch.x > 0, pitch.y > 0, path.count >= 2, limit > 0, p.samples >= 4 else {
            return none
        }
        guard let index = layoutIndex(for: keys, pitch: pitch) else { return none }
        let grid = index.grid
        let keyCount = grid.centres.count
        guard let gesture = Gesture(path, times: times, pitch: pitch, parameters: p),
            gesture.length >= p.minimumLength,
            let start = gesture.raw.first, let end = gesture.raw.last
        else { return none }

        // 1. The keys the word may start and end on, and how near the path passes each key.
        var nearSq = [Double](repeating: .infinity, count: keyCount)
        let nearRadiusSq = p.nearRadius * p.nearRadius
        var farMask: UInt64 = 0
        Self.computeNearSquared(
            centres: grid.centres,
            gesture: gesture,
            nearRadius: p.nearRadius,
            nearRadiusSq: nearRadiusSq,
            nearSq: &nearSq,
            farMask: &farMask
        )
        var startCost = [Double](repeating: .infinity, count: keyCount)
        var endCost = [Double](repeating: .infinity, count: keyCount)
        let starts = Self.nearest(
            grid.centres,
            to: start,
            radius: p.startRadius,
            limit: p.maxStartKeys
        )
        for (k, squared) in starts {
            startCost[k] = p.cost(squared, sigma: p.startSigma, stray: p.startStraySigma)
        }
        let ends = Self.nearest(
            grid.centres,
            to: end,
            radius: p.endRadius,
            limit: p.maxEndKeys
        )
        var endMask: UInt64 = 0
        for (k, squared) in ends {
            endCost[k] = p.cost(squared, sigma: p.endSigma, stray: p.endStraySigma)
            endMask |= 1 << UInt64(k)
        }
        guard !starts.isEmpty, endMask != 0 else { return none }

        // 2. Words that start on a start key, end on an end key, keep near the path and are
        // about as long. Model words come directly from the bucketed, length-sorted layout index.
        let minLenLoose = gesture.length * p.minLengthRatio * (1.0 - 1e-12)
        let maxLenLoose = gesture.length * p.maxLengthRatio * (1.0 + 1e-12)
        let hasExcluded = !excludedBits.isEmpty
        var modelHits: [Int32] = []
        modelHits.reserveCapacity(2048)
        // Record per-bucket hit spans so Stage 2.5 and Stage 3a know `(startK, endK, bucket)`
        // without re-reading `seqOffsets` or `packedSeq`.
        var bucketSpans: [(bucket: Int, startK: Int, endK: Int, hitStart: Int, hitEnd: Int)] = []
        bucketSpans.reserveCapacity(starts.count * ends.count)

        index.lengths.withUnsafeBufferPointer { lengthsBuf in
            index.keyMasks.withUnsafeBufferPointer { masksBuf in
                index.wordIDs.withUnsafeBufferPointer { idsBuf in
                    excludedBits.withUnsafeBufferPointer { exclBuf in
                        let lengthsPtr = lengthsBuf.baseAddress!
                        let masksPtr = masksBuf.baseAddress!
                        let idsPtr = idsBuf.baseAddress!
                        let exclPtr = exclBuf.baseAddress
                        let gestureLength = gesture.length
                        let minRatio = p.minLengthRatio
                        let maxRatio = p.maxLengthRatio

                        for (s, _) in starts {
                            let rowBase = s &* keyCount
                            for (e, _) in ends {
                                let b = rowBase &+ e
                                let bLo = index.bucketOffsets[b]
                                let bHi = index.bucketOffsets[b &+ 1]
                                guard bLo < bHi else { continue }
                                if lengthsPtr[bHi &- 1] < minLenLoose
                                    || lengthsPtr[bLo] > maxLenLoose
                                {
                                    continue
                                }
                                var lo = bLo
                                var hi = bHi
                                while lo < hi {
                                    let mid = (lo &+ hi) &>> 1
                                    if lengthsPtr[mid] < minLenLoose {
                                        lo = mid &+ 1
                                    }
                                    else {
                                        hi = mid
                                    }
                                }
                                var uLo = lo
                                var uHi = bHi
                                while uLo < uHi {
                                    let mid = (uLo &+ uHi) &>> 1
                                    if lengthsPtr[mid] <= maxLenLoose {
                                        uLo = mid &+ 1
                                    }
                                    else {
                                        uHi = mid
                                    }
                                }
                                guard lo < uLo else { continue }
                                while lo < uLo, lengthsPtr[lo] / gestureLength < minRatio {
                                    lo &+= 1
                                }
                                while uLo > lo, lengthsPtr[uLo &- 1] / gestureLength > maxRatio {
                                    uLo &-= 1
                                }
                                guard lo < uLo else { continue }
                                let hitStart = modelHits.count
                                if hasExcluded, let exclPtr {
                                    for idx in lo..<uLo {
                                        if (masksPtr[idx] & farMask) != 0 { continue }
                                        let wid = Int(idsPtr[idx])
                                        if (exclPtr[wid &>> 6] & (1 &<< (wid & 63))) != 0 {
                                            continue
                                        }
                                        modelHits.append(Int32(idx))
                                    }
                                }
                                else {
                                    for idx in lo..<uLo {
                                        if (masksPtr[idx] & farMask) != 0 { continue }
                                        modelHits.append(Int32(idx))
                                    }
                                }
                                let hitEnd = modelHits.count
                                if hitEnd > hitStart {
                                    bucketSpans.append((b, s, e, hitStart, hitEnd))
                                }
                            }
                        }
                    }
                }
            }
        }

        // Extra words (typically empty or a small set of contractions/user words).
        var extraIDs: [Int32] = []
        var extraOffsets: [Int32] = [0]
        var extraLengths: [Double] = []
        var extraSequence: [UInt8] = []
        var extraNearness: [Double] = []
        if !extraWords.isEmpty {
            var scratch = [UInt8](repeating: 0, count: 64)
            for n in 0..<extraWords.count {
                let codes = extraWords.codes[n]
                var j = codes.endIndex - 1
                while j > codes.startIndex, grid.keyOfCode[Int(codes[j])] == KeyGrid.skip {
                    j -= 1
                }
                guard j > codes.startIndex else { continue }
                let endKey = grid.keyOfCode[Int(codes[j])]
                guard endKey >= 0, endMask & (1 << UInt64(endKey)) != 0 else { continue }
                var count = 0
                var last = -1
                var length = 0.0
                var squares = 0.0
                var ok = true
                for c in codes {
                    let k = Int(grid.keyOfCode[Int(c)])
                    if k == Int(KeyGrid.skip) || k == last { continue }
                    guard k >= 0, count < scratch.count, (farMask & (1 << UInt64(k))) == 0 else {
                        ok = false
                        break
                    }
                    if last >= 0 { length += index.pairDist[last &* keyCount &+ k] }
                    squares += nearSq[k]
                    scratch[count] = UInt8(k)
                    count += 1
                    last = k
                }
                guard ok, count >= 2, startCost[Int(scratch[0])].isFinite else { continue }
                let ratio = length / gesture.length
                guard ratio >= p.minLengthRatio, ratio <= p.maxLengthRatio else { continue }
                extraSequence.append(contentsOf: scratch[0..<count])
                extraIDs.append(Int32(-1 - n))
                extraLengths.append(length)
                extraOffsets.append(Int32(extraSequence.count))
                extraNearness.append(squares / Double(count))
            }
        }

        let totalScored = modelHits.count + extraIDs.count
        guard totalScored > 0 else { return none }

        // Precompute weighted unigram+backoff lookup table for 256 quantized byte values.
        let weightedUnigram =
            p.lmWeight == 1.0
            ? Self.defaultWeightedUnigram
            : (0..<256).map { p.lmWeight * (0.92 + Double($0) * 0.125) }

        // 2.5 Prefilter via O(M) quickselect only when survivors exceed `p.prefilter`.
        // Candidate handles: >= 0 is a LayoutIndex entry index; < 0 is `-1 - extraHitIndex`.
        var roughItems: [(handle: Int32, rough: Float)] = []
        var prefiltered = false
        var pool: [Int32] = []
        if totalScored > p.prefilter {
            prefiltered = true
            roughItems.reserveCapacity(totalScored)
            var nearSqF = [Float](repeating: 0, count: keyCount)
            for k in 0..<keyCount { nearSqF[k] = Float(nearSq[k]) }
            let weightedUnigramF =
                p.lmWeight == 1.0
                ? Self.defaultWeightedUnigramF
                : weightedUnigram.map(Float.init)
            index.seqOffsets.withUnsafeBufferPointer { seqOffBuf in
                index.packedSeq.withUnsafeBufferPointer { seqBuf in
                    index.unigramBytes.withUnsafeBufferPointer { uniBuf in
                        nearSqF.withUnsafeBufferPointer { nearBuf in
                            weightedUnigramF.withUnsafeBufferPointer { uniCostBuf in
                                Self.invCountLUTF.withUnsafeBufferPointer { invCntBuf in
                                    modelHits.withUnsafeBufferPointer { hitsBuf in
                                        let seqOffPtr = seqOffBuf.baseAddress!
                                        let seqPtr = seqBuf.baseAddress!
                                        let uniPtr = uniBuf.baseAddress!
                                        let nearPtr = nearBuf.baseAddress!
                                        let uniCostPtr = uniCostBuf.baseAddress!
                                        let invCntPtr = invCntBuf.baseAddress!
                                        let hitsPtr = hitsBuf.baseAddress!
                                        let locWeightF = Float(p.locationWeight)
                                        for span in bucketSpans {
                                            let endpointCost = Float(
                                                startCost[span.startK] + endCost[span.endK]
                                            )
                                            let endpointSq =
                                                nearPtr[span.startK] + nearPtr[span.endK]
                                            for h in span.hitStart..<span.hitEnd {
                                                let hit = hitsPtr[h]
                                                let idx = Int(hit)
                                                let from = Int(seqOffPtr[idx])
                                                let to = Int(seqOffPtr[idx &+ 1])
                                                var squares = endpointSq
                                                var v = from &+ 1
                                                let lastMid = to &- 1
                                                while v < lastMid {
                                                    squares += nearPtr[Int(seqPtr[v])]
                                                    v &+= 1
                                                }
                                                let rough =
                                                    endpointCost
                                                    + locWeightF
                                                    * (squares * invCntPtr[to &- from])
                                                    + uniCostPtr[Int(uniPtr[idx])]
                                                roughItems.append((hit, rough))
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            for eIdx in 0..<extraIDs.count {
                let from = Int(extraOffsets[eIdx])
                let to = Int(extraOffsets[eIdx + 1])
                let rough =
                    startCost[Int(extraSequence[from])] + endCost[Int(extraSequence[to - 1])]
                    + p.locationWeight * extraNearness[eIdx]
                    + p.lmWeight * lmCost(Int(extraIDs[eIdx]), after: nil, previousRow: nil)
                roughItems.append((Int32(-1 - eIdx), Float(rough)))
            }
            Self.quickSelect(&roughItems, k: p.prefilter)
        }
        else {
            pool = modelHits
            if !extraIDs.isEmpty {
                pool.reserveCapacity(totalScored)
                for eIdx in 0..<extraIDs.count {
                    pool.append(Int32(-1 - eIdx))
                }
            }
        }

        // 3a. Quick pass: SIMD8<Float> pre-resampled templates for the default 32-sample mode,
        // or single-pass fused Double resample + location + algebraic shape for custom sample counts.
        let n = p.samples
        let shortlistSize = max(limit, p.shortlist)
        let canPrune = p.locationWeight >= 0 && p.shapeWeight >= 0
        let invN = 1.0 / Double(n)
        let locFactor = p.locationWeight * invN
        let invSamplesMinus1 = 1.0 / Double(n - 1)
        let shapeNorm2 = gesture.shapeNorm2

        var heap: [(handle: Int32, cost: Double, shape: Double)] = []
        heap.reserveCapacity(shortlistSize)
        var cutoff = Double.infinity

        @inline(__always) func pushQuick(handle: Int32, cost: Double, shape: Double) {
            if heap.count < shortlistSize {
                heap.append((handle, cost, shape))
                var i = heap.count &- 1
                while i > 0 {
                    let parent = (i &- 1) &>> 1
                    if heap[parent].cost >= heap[i].cost { break }
                    heap.swapAt(parent, i)
                    i = parent
                }
                if heap.count == shortlistSize { cutoff = heap[0].cost }
            }
            else if cost < heap[0].cost {
                heap[0] = (handle, cost, shape)
                var i = 0
                let count = heap.count
                while true {
                    let left = (i &<< 1) &+ 1
                    if left >= count { break }
                    let right = left &+ 1
                    let largest =
                        (right < count && heap[right].cost > heap[left].cost) ? right : left
                    if heap[i].cost >= heap[largest].cost { break }
                    heap.swapAt(i, largest)
                    i = largest
                }
                cutoff = heap[0].cost
            }
        }

        let bucketCount = keyCount * keyCount
        var bucketTemplates: [TemplateBuffer?] = []

        if n == 32, extraIDs.isEmpty {
            // Fast SIMD8<Float> path over lazily cached 32-point templates per `(start, end)` bucket.
            let gx0 = SIMD8<Float>(
                Float(gesture.points[0].x),
                Float(gesture.points[1].x),
                Float(gesture.points[2].x),
                Float(gesture.points[3].x),
                Float(gesture.points[4].x),
                Float(gesture.points[5].x),
                Float(gesture.points[6].x),
                Float(gesture.points[7].x)
            )
            let gx1 = SIMD8<Float>(
                Float(gesture.points[8].x),
                Float(gesture.points[9].x),
                Float(gesture.points[10].x),
                Float(gesture.points[11].x),
                Float(gesture.points[12].x),
                Float(gesture.points[13].x),
                Float(gesture.points[14].x),
                Float(gesture.points[15].x)
            )
            let gx2 = SIMD8<Float>(
                Float(gesture.points[16].x),
                Float(gesture.points[17].x),
                Float(gesture.points[18].x),
                Float(gesture.points[19].x),
                Float(gesture.points[20].x),
                Float(gesture.points[21].x),
                Float(gesture.points[22].x),
                Float(gesture.points[23].x)
            )
            let gx3 = SIMD8<Float>(
                Float(gesture.points[24].x),
                Float(gesture.points[25].x),
                Float(gesture.points[26].x),
                Float(gesture.points[27].x),
                Float(gesture.points[28].x),
                Float(gesture.points[29].x),
                Float(gesture.points[30].x),
                Float(gesture.points[31].x)
            )
            let gy0 = SIMD8<Float>(
                Float(gesture.points[0].y),
                Float(gesture.points[1].y),
                Float(gesture.points[2].y),
                Float(gesture.points[3].y),
                Float(gesture.points[4].y),
                Float(gesture.points[5].y),
                Float(gesture.points[6].y),
                Float(gesture.points[7].y)
            )
            let gy1 = SIMD8<Float>(
                Float(gesture.points[8].y),
                Float(gesture.points[9].y),
                Float(gesture.points[10].y),
                Float(gesture.points[11].y),
                Float(gesture.points[12].y),
                Float(gesture.points[13].y),
                Float(gesture.points[14].y),
                Float(gesture.points[15].y)
            )
            let gy2 = SIMD8<Float>(
                Float(gesture.points[16].y),
                Float(gesture.points[17].y),
                Float(gesture.points[18].y),
                Float(gesture.points[19].y),
                Float(gesture.points[20].y),
                Float(gesture.points[21].y),
                Float(gesture.points[22].y),
                Float(gesture.points[23].y)
            )
            let gy3 = SIMD8<Float>(
                Float(gesture.points[24].y),
                Float(gesture.points[25].y),
                Float(gesture.points[26].y),
                Float(gesture.points[27].y),
                Float(gesture.points[28].y),
                Float(gesture.points[29].y),
                Float(gesture.points[30].y),
                Float(gesture.points[31].y)
            )
            let shx0 = SIMD8<Float>(
                Float(gesture.shape[0].x),
                Float(gesture.shape[1].x),
                Float(gesture.shape[2].x),
                Float(gesture.shape[3].x),
                Float(gesture.shape[4].x),
                Float(gesture.shape[5].x),
                Float(gesture.shape[6].x),
                Float(gesture.shape[7].x)
            )
            let shx1 = SIMD8<Float>(
                Float(gesture.shape[8].x),
                Float(gesture.shape[9].x),
                Float(gesture.shape[10].x),
                Float(gesture.shape[11].x),
                Float(gesture.shape[12].x),
                Float(gesture.shape[13].x),
                Float(gesture.shape[14].x),
                Float(gesture.shape[15].x)
            )
            let shx2 = SIMD8<Float>(
                Float(gesture.shape[16].x),
                Float(gesture.shape[17].x),
                Float(gesture.shape[18].x),
                Float(gesture.shape[19].x),
                Float(gesture.shape[20].x),
                Float(gesture.shape[21].x),
                Float(gesture.shape[22].x),
                Float(gesture.shape[23].x)
            )
            let shx3 = SIMD8<Float>(
                Float(gesture.shape[24].x),
                Float(gesture.shape[25].x),
                Float(gesture.shape[26].x),
                Float(gesture.shape[27].x),
                Float(gesture.shape[28].x),
                Float(gesture.shape[29].x),
                Float(gesture.shape[30].x),
                Float(gesture.shape[31].x)
            )
            let shy0 = SIMD8<Float>(
                Float(gesture.shape[0].y),
                Float(gesture.shape[1].y),
                Float(gesture.shape[2].y),
                Float(gesture.shape[3].y),
                Float(gesture.shape[4].y),
                Float(gesture.shape[5].y),
                Float(gesture.shape[6].y),
                Float(gesture.shape[7].y)
            )
            let shy1 = SIMD8<Float>(
                Float(gesture.shape[8].y),
                Float(gesture.shape[9].y),
                Float(gesture.shape[10].y),
                Float(gesture.shape[11].y),
                Float(gesture.shape[12].y),
                Float(gesture.shape[13].y),
                Float(gesture.shape[14].y),
                Float(gesture.shape[15].y)
            )
            let shy2 = SIMD8<Float>(
                Float(gesture.shape[16].y),
                Float(gesture.shape[17].y),
                Float(gesture.shape[18].y),
                Float(gesture.shape[19].y),
                Float(gesture.shape[20].y),
                Float(gesture.shape[21].y),
                Float(gesture.shape[22].y),
                Float(gesture.shape[23].y)
            )
            let shy3 = SIMD8<Float>(
                Float(gesture.shape[24].y),
                Float(gesture.shape[25].y),
                Float(gesture.shape[26].y),
                Float(gesture.shape[27].y),
                Float(gesture.shape[28].y),
                Float(gesture.shape[29].y),
                Float(gesture.shape[30].y),
                Float(gesture.shape[31].y)
            )

            // Ensure all buckets touched by `bucketSpans` have cached SIMD32 templates.
            bucketTemplates = [TemplateBuffer?](repeating: nil, count: bucketCount)
            index.fillSIMD32Buckets(starts: starts, ends: ends, into: &bucketTemplates)

            let shapeNorm2F = Float(shapeNorm2)
            let locFactorF = Float(locFactor)
            let shapeWeightF = Float(p.shapeWeight)
            let inv32F: Float = 1.0 / 32.0

            @inline(__always) func scoreSIMD32(
                handle: Int32,
                tPtr: UnsafePointer<Template32>,
                baseCost: Double
            ) {
                let dx0 = tPtr.pointee.tx0 - gx0
                let dy0 = tPtr.pointee.ty0 - gy0
                let dx1 = tPtr.pointee.tx1 - gx1
                let dy1 = tPtr.pointee.ty1 - gy1
                let loc01 = dx0 * dx0 + dy0 * dy0 + dx1 * dx1 + dy1 * dy1
                let locPart01 = Double(locFactorF * loc01.sum())
                if canPrune, baseCost + locPart01 >= cutoff { return }

                let dx2 = tPtr.pointee.tx2 - gx2
                let dy2 = tPtr.pointee.ty2 - gy2
                let dx3 = tPtr.pointee.tx3 - gx3
                let dy3 = tPtr.pointee.ty3 - gy3
                let loc23 = dx2 * dx2 + dy2 * dy2 + dx3 * dx3 + dy3 * dy3
                let locPart = locPart01 + Double(locFactorF * loc23.sum())
                if canPrune, baseCost + locPart >= cutoff { return }

                let cxV = SIMD8<Float>(repeating: tPtr.pointee.cx)
                let cyV = SIMD8<Float>(repeating: tPtr.pointee.cy)
                let dotVec =
                    shx0 * (tPtr.pointee.tx0 - cxV) + shy0 * (tPtr.pointee.ty0 - cyV)
                    + shx1 * (tPtr.pointee.tx1 - cxV) + shy1 * (tPtr.pointee.ty1 - cyV)
                    + shx2 * (tPtr.pointee.tx2 - cxV) + shy2 * (tPtr.pointee.ty2 - cyV)
                    + shx3 * (tPtr.pointee.tx3 - cxV) + shy3 * (tPtr.pointee.ty3 - cyV)
                let shapeF =
                    max(
                        Float(0),
                        shapeNorm2F + tPtr.pointee.scale2CenteredNorm2
                            - 2.0 * tPtr.pointee.scale * dotVec.sum()
                    ) * inv32F
                let total = baseCost + locPart + Double(shapeWeightF * shapeF)
                if total < cutoff {
                    pushQuick(handle: handle, cost: total, shape: Double(shapeF))
                }
            }

            index.unigramBytes.withUnsafeBufferPointer { uniBuf in
                weightedUnigram.withUnsafeBufferPointer { uniCostBuf in
                    let uniPtr = uniBuf.baseAddress!
                    let uniCostPtr = uniCostBuf.baseAddress!
                    if !prefiltered {
                        // Bucket-contiguous fast path: zero `seqOffsets`/`packedSeq` reads!
                        modelHits.withUnsafeBufferPointer { hitsBuf in
                            let hitsPtr = hitsBuf.baseAddress!
                            for span in bucketSpans {
                                guard let tBase = bucketTemplates[span.bucket]?.ptr else {
                                    continue
                                }
                                let bOff = index.bucketOffsets[span.bucket]
                                let endpointCost = startCost[span.startK] + endCost[span.endK]
                                for h in span.hitStart..<span.hitEnd {
                                    let handle = hitsPtr[h]
                                    let idx = Int(handle)
                                    let baseCost = endpointCost + uniCostPtr[Int(uniPtr[idx])]
                                    if canPrune, baseCost >= cutoff { continue }
                                    scoreSIMD32(
                                        handle: handle,
                                        tPtr: tBase.advanced(by: idx &- bOff),
                                        baseCost: baseCost
                                    )
                                }
                            }
                        }
                    }
                    else {
                        var bucketEndpoint = [Double](repeating: .infinity, count: bucketCount)
                        for span in bucketSpans {
                            bucketEndpoint[span.bucket] =
                                startCost[span.startK] + endCost[span.endK]
                        }
                        index.wordBuckets.withUnsafeBufferPointer { wbBuf in
                            index.bucketOffsets.withUnsafeBufferPointer { bOffBuf in
                                bucketEndpoint.withUnsafeBufferPointer { bEndBuf in
                                    roughItems.withUnsafeBufferPointer { roughBuf in
                                        let wbPtr = wbBuf.baseAddress!
                                        let bOffPtr = bOffBuf.baseAddress!
                                        let bEndPtr = bEndBuf.baseAddress!
                                        let roughPtr = roughBuf.baseAddress!
                                        let prefilterCount = p.prefilter
                                        for i in 0..<prefilterCount {
                                            let handle = roughPtr[i].handle
                                            let idx = Int(handle)
                                            let b = Int(wbPtr[idx])
                                            let baseCost =
                                                bEndPtr[b] + uniCostPtr[Int(uniPtr[idx])]
                                            if canPrune, baseCost >= cutoff { continue }
                                            guard let tBase = bucketTemplates[b]?.ptr else {
                                                continue
                                            }
                                            scoreSIMD32(
                                                handle: handle,
                                                tPtr: tBase.advanced(by: idx &- bOffPtr[b]),
                                                baseCost: baseCost
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        else {
            if prefiltered {
                pool.reserveCapacity(p.prefilter)
                for i in 0..<p.prefilter { pool.append(roughItems[i].handle) }
            }
            grid.centres.withUnsafeBufferPointer { centresBuf in
                index.pairDist.withUnsafeBufferPointer { distBuf in
                    index.invPairDist.withUnsafeBufferPointer { invDistBuf in
                        index.seqOffsets.withUnsafeBufferPointer { seqOffBuf in
                            index.packedSeq.withUnsafeBufferPointer { seqBuf in
                                index.lengths.withUnsafeBufferPointer { lengthsBuf in
                                    index.unigramBytes.withUnsafeBufferPointer { uniBuf in
                                        gesture.points.withUnsafeBufferPointer { gPtsBuf in
                                            gesture.shape.withUnsafeBufferPointer { gShpBuf in
                                                let centresPtr = centresBuf.baseAddress!
                                                let distPtr = distBuf.baseAddress!
                                                let invDistPtr = invDistBuf.baseAddress!
                                                let seqOffPtr = seqOffBuf.baseAddress!
                                                let seqPtr = seqBuf.baseAddress!
                                                let lengthsPtr = lengthsBuf.baseAddress!
                                                let uniPtr = uniBuf.baseAddress!
                                                let gPtsPtr = gPtsBuf.baseAddress!
                                                let gShpPtr = gShpBuf.baseAddress!
                                                let g0 = gPtsPtr[0]
                                                let gLast = gPtsPtr[n &- 1]
                                                let sh0 = gShpPtr[0]
                                                let shLast = gShpPtr[n &- 1]

                                                @inline(__always) func scoreFused(
                                                    seq: UnsafePointer<UInt8>,
                                                    from: Int,
                                                    to: Int,
                                                    length: Double,
                                                    baseCost: Double
                                                ) -> (cost: Double, shape: Double)? {
                                                    if canPrune, baseCost >= cutoff { return nil }
                                                    let k0 = Int(seq[from])
                                                    let kLast = Int(seq[to &- 1])
                                                    let p0 = centresPtr[k0]
                                                    let pLast = centresPtr[kLast]
                                                    let dx0 = p0.x - g0.x
                                                    let dy0 = p0.y - g0.y
                                                    let dxL = pLast.x - gLast.x
                                                    let dyL = pLast.y - gLast.y
                                                    var locSum =
                                                        dx0 * dx0 + dy0 * dy0 + dxL * dxL + dyL
                                                        * dyL
                                                    if canPrune,
                                                        baseCost + locFactor * locSum >= cutoff
                                                    {
                                                        return nil
                                                    }
                                                    var sx = p0.x + pLast.x
                                                    var sy = p0.y + pLast.y
                                                    var minX = min(p0.x, pLast.x)
                                                    var maxX = max(p0.x, pLast.x)
                                                    var minY = min(p0.y, pLast.y)
                                                    var maxY = max(p0.y, pLast.y)
                                                    var sumT2 =
                                                        p0.x * p0.x + p0.y * p0.y + pLast.x
                                                        * pLast.x
                                                        + pLast.y * pLast.y
                                                    var dotST =
                                                        p0.x * sh0.x + p0.y * sh0.y
                                                        + pLast.x * shLast.x + pLast.y * shLast.y

                                                    let step = length * invSamplesMinus1
                                                    let lastSeg = to &- 2
                                                    var seg = from
                                                    var walked = 0.0
                                                    var ka = k0
                                                    var kb = Int(seq[from &+ 1])
                                                    var pairIdx = ka &* keyCount &+ kb
                                                    var span = distPtr[pairIdx]
                                                    var invSpan = invDistPtr[pairIdx]
                                                    var a = p0
                                                    var b = centresPtr[kb]
                                                    var segDx = (b.x - a.x) * invSpan
                                                    var segDy = (b.y - a.y) * invSpan

                                                    for i in 1..<(n &- 1) {
                                                        let target = step * Double(i)
                                                        while walked + span < target, seg < lastSeg
                                                        {
                                                            walked += span
                                                            seg &+= 1
                                                            ka = kb
                                                            kb = Int(seq[seg &+ 1])
                                                            pairIdx = ka &* keyCount &+ kb
                                                            span = distPtr[pairIdx]
                                                            invSpan = invDistPtr[pairIdx]
                                                            a = b
                                                            b = centresPtr[kb]
                                                            segDx = (b.x - a.x) * invSpan
                                                            segDy = (b.y - a.y) * invSpan
                                                        }
                                                        let along =
                                                            span > 0
                                                            ? min(span, max(0.0, target - walked))
                                                            : 0.0
                                                        let px = a.x + along * segDx
                                                        let py = a.y + along * segDy
                                                        let gp = gPtsPtr[i]
                                                        let ddx = px - gp.x
                                                        let ddy = py - gp.y
                                                        locSum += ddx * ddx + ddy * ddy
                                                        if canPrune, (i & 3) == 0,
                                                            baseCost + locFactor * locSum >= cutoff
                                                        {
                                                            return nil
                                                        }
                                                        sx += px
                                                        sy += py
                                                        if px < minX { minX = px }
                                                        if px > maxX { maxX = px }
                                                        if py < minY { minY = py }
                                                        if py > maxY { maxY = py }
                                                        sumT2 += px * px + py * py
                                                        let sh = gShpPtr[i]
                                                        dotST += px * sh.x + py * sh.y
                                                    }
                                                    let cx = sx * invN
                                                    let cy = sy * invN
                                                    let side = max(maxX - minX, maxY - minY)
                                                    let scale = side > 1e-6 ? 1.0 / side : 1.0
                                                    let centeredNorm2 = max(
                                                        0.0,
                                                        sumT2 - Double(n) * (cx * cx + cy * cy)
                                                    )
                                                    let shape =
                                                        max(
                                                            0.0,
                                                            shapeNorm2 + scale * scale
                                                                * centeredNorm2
                                                                - 2.0 * scale * dotST
                                                        ) * invN
                                                    let total =
                                                        baseCost + locFactor * locSum
                                                        + p.shapeWeight * shape
                                                    return (total, shape)
                                                }

                                                for handle in pool {
                                                    if handle >= 0 {
                                                        let idx = Int(handle)
                                                        let from = Int(seqOffPtr[idx])
                                                        let to = Int(seqOffPtr[idx &+ 1])
                                                        let baseCost =
                                                            startCost[Int(seqPtr[from])]
                                                            + endCost[Int(seqPtr[to &- 1])]
                                                            + weightedUnigram[Int(uniPtr[idx])]
                                                        if let result = scoreFused(
                                                            seq: seqPtr,
                                                            from: from,
                                                            to: to,
                                                            length: lengthsPtr[idx],
                                                            baseCost: baseCost
                                                        ) {
                                                            pushQuick(
                                                                handle: handle,
                                                                cost: result.cost,
                                                                shape: result.shape
                                                            )
                                                        }
                                                    }
                                                    else {
                                                        let eIdx = Int(-1 - handle)
                                                        let from = Int(extraOffsets[eIdx])
                                                        let to = Int(extraOffsets[eIdx + 1])
                                                        let baseCost =
                                                            startCost[Int(extraSequence[from])]
                                                            + endCost[Int(extraSequence[to - 1])]
                                                            + p.lmWeight
                                                            * lmCost(
                                                                Int(extraIDs[eIdx]),
                                                                after: nil,
                                                                previousRow: nil
                                                            )
                                                        extraSequence.withUnsafeBufferPointer {
                                                            extraSeqBuf in
                                                            if let result = scoreFused(
                                                                seq: extraSeqBuf.baseAddress!,
                                                                from: from,
                                                                to: to,
                                                                length: extraLengths[eIdx],
                                                                baseCost: baseCost
                                                            ) {
                                                                pushQuick(
                                                                    handle: handle,
                                                                    cost: result.cost,
                                                                    shape: result.shape
                                                                )
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        heap.sort { $0.cost < $1.cost }

        // 3b. Aligned pass for the top `shortlistSize` candidates: reuse quick-pass `shape`,
        // hoist `previousWord` bigram row, use band-local DTW and sqrt-free `evidenceCost`.
        let previousWord = previous.flatMap { model.index(of: $0.lowercased()) }
        let previousRow = previousWord.map { model.bigramRow(for: $0) }
        let band = max(1, Int(p.band * Double(n)))
        let canPruneAligned =
            canPrune && p.unexplainedCost >= 0 && p.straightKeyCost >= 0 && p.cornerKeyCost >= 0
        var template = [Vec](repeating: Vec(x: 0, y: 0), count: n)
        var vertices = [Vec](repeating: Vec(x: 0, y: 0), count: 64)
        var rows = ([Double](repeating: 0, count: n), [Double](repeating: 0, count: n))
        var evidenceRows = (
            [Double](repeating: 0, count: gesture.evidence.count + 1),
            [Double](repeating: 0, count: gesture.evidence.count + 1)
        )
        let unexplainedCosts = gesture.evidence.map { p.unexplainedCost * $0.strength }
        var alignedBest: [(word: Int, cost: Double)] = []
        alignedBest.reserveCapacity(limit + 1)
        var alignedCutoff = Double.infinity

        for entry in heap {
            let handle = entry.handle
            let word: Int
            let from: Int
            let to: Int
            let length: Double
            let startK: Int
            let endK: Int
            if handle >= 0 {
                let idx = Int(handle)
                word = Int(index.wordIDs[idx])
                if neverSuggest.follows(word, after: previousWord) { continue }
                from = Int(index.seqOffsets[idx])
                to = Int(index.seqOffsets[idx &+ 1])
                length = index.lengths[idx]
                startK = Int(index.packedSeq[from])
                endK = Int(index.packedSeq[to &- 1])
            }
            else {
                let eIdx = Int(-1 - handle)
                word = Int(extraIDs[eIdx])
                from = Int(extraOffsets[eIdx])
                to = Int(extraOffsets[eIdx + 1])
                length = extraLengths[eIdx]
                startK = Int(extraSequence[from])
                endK = Int(extraSequence[to - 1])
            }
            let baseAligned =
                startCost[startK] + endCost[endK] + p.shapeWeight * entry.shape
                + p.lmWeight * lmCost(word, after: previousWord, previousRow: previousRow)
            if canPruneAligned, baseAligned >= alignedCutoff { continue }

            let count = to &- from
            if handle >= 0 {
                for v in 0..<count {
                    vertices[v] = grid.centres[Int(index.packedSeq[from &+ v])]
                }
                let idx = Int(handle)
                if n == 32, !bucketTemplates.isEmpty,
                    let tBase = bucketTemplates[Int(index.wordBuckets[idx])]?.ptr
                {
                    let b = Int(index.wordBuckets[idx])
                    let tPtr = tBase.advanced(by: idx &- index.bucketOffsets[b])
                    Self.unpackTemplate32(tPtr, into: &template)
                }
                else {
                    Self.resampleIndexed(
                        seq: index.packedSeq,
                        from: from,
                        count: count,
                        length: length,
                        centres: grid.centres,
                        pairDist: index.pairDist,
                        invPairDist: index.invPairDist,
                        keyCount: keyCount,
                        into: &template
                    )
                }
            }
            else {
                for v in 0..<count {
                    vertices[v] = grid.centres[Int(extraSequence[from &+ v])]
                }
                Self.resampleIndexed(
                    seq: extraSequence,
                    from: from,
                    count: count,
                    length: length,
                    centres: grid.centres,
                    pairDist: index.pairDist,
                    invPairDist: index.invPairDist,
                    keyCount: keyCount,
                    into: &template
                )
            }
            let location = Self.warpedDistance(
                gesture.points,
                template,
                band: band,
                rows: &rows
            )
            let withLocation = baseAligned + p.locationWeight * location
            if canPruneAligned, withLocation >= alignedCutoff { continue }

            let evidence = Self.evidenceCost(
                vertices,
                count: count,
                gesture: gesture,
                unexplainedCosts: unexplainedCosts,
                parameters: p,
                rows: &evidenceRows
            )
            let total = withLocation + evidence
            if total < alignedCutoff {
                // Insertion into tiny sorted top-`limit` array
                var insertAt = alignedBest.count
                while insertAt > 0, alignedBest[insertAt &- 1].cost > total {
                    insertAt &-= 1
                }
                alignedBest.insert((word, total), at: insertAt)
                if alignedBest.count > limit { alignedBest.removeLast() }
                if alignedBest.count == limit { alignedCutoff = alignedBest[limit &- 1].cost }
            }
        }

        var candidates: [Candidate] = []
        candidates.reserveCapacity(alignedBest.count)
        for (word, cost) in alignedBest {
            candidates.append(
                Candidate(
                    text: word >= 0 ? model.word(word) : extraWords.texts[-1 - word],
                    cost: cost
                )
            )
        }
        return Reading(candidates: candidates, scored: totalScored)
    }

    // MARK: - Language Model
    /// -ln P(word | previous) with stupid backoff (0.4) to the unigram, as Spatial autocorrect's;
    /// an extra word's own cost when lower.
    private func lmCost(
        _ id: Int,
        after previous: Int?,
        previousRow: (lo: Int, end: Int)?
    ) -> Double {
        @inline(__always) func modelCost(_ word: Int) -> Double {
            let backoff = 0.92 + self.model.unigramCost(word)
            guard let previousRow,
                let bigram = self.model.bigramCost(inRow: previousRow, word: word)
            else {
                return backoff
            }
            return min(bigram, backoff)
        }
        guard id < 0 else { return modelCost(id) }
        var own = 0.92 + extraWords.costs[-1 - id]
        // A contraction is as much likelier after the word before as its first word is.
        if let head = extraWords.heads[-1 - id], let previousRow, previous != nil {
            let alone = 0.92 + self.model.unigramCost(head)
            own +=
                (self.model.bigramCost(inRow: previousRow, word: head)
                    ?? alone + parameters.contractionMissingPair) - alone
        }
        return extraWords.modelIndex[-1 - id].map { min(own, modelCost($0)) } ?? own
    }

    // MARK: - Geometry
    // In key pitches.

    struct Vec: Equatable, Sendable {
        var x: Double
        var y: Double
    }

    /// The layout's letter keys in pitches, and which key types each of the model's letters:
    /// its own, else its unaccented letter's (é on e); the apostrophe has none and is skipped.
    private struct KeyGrid: Sendable {
        static let skip: Int8 = -1
        static let missing: Int8 = -2
        var centres: [Vec] = []
        var keyOfCode: [Int8]
        var codesOfKey: [[UInt8]]

        init(_ keys: Keys, model: TypingDecoderModel, pitch: Vec) {
            let invPitchX = 1.0 / pitch.x
            let invPitchY = 1.0 / pitch.y
            var index: [Character: Int] = [:]
            index.reserveCapacity(keys.centres.count)
            centres.reserveCapacity(keys.centres.count)
            for (character, point) in keys.centres.sorted(by: { $0.key < $1.key }) {
                index[character] = centres.count
                centres.append(Vec(x: Double(point.x) * invPitchX, y: Double(point.y) * invPitchY))
            }
            keyOfCode = [Int8](repeating: Self.missing, count: model.characters.count)
            codesOfKey = [[UInt8]](repeating: [], count: centres.count)
            for code in 1..<model.characters.count {
                if UInt8(code) == model.apostropheCode {
                    keyOfCode[code] = Self.skip
                    continue
                }
                let own = index[model.characters[code]]
                guard let key = own ?? index[model.characters[Int(model.baseCodes[code])]], key < 64
                else { continue }
                keyOfCode[code] = Int8(key)
                codesOfKey[key].append(UInt8(code))
            }
        }
    }

    private static let defaultWeightedUnigram: [Double] = (0..<256).map {
        0.92 + Double($0) * 0.125
    }
    private static let defaultWeightedUnigramF: [Float] = (0..<256).map {
        Float(0.92 + Double($0) * 0.125)
    }
    private static let invCountLUT: [Double] = (0..<65).map { $0 > 0 ? 1.0 / Double($0) : 0.0 }
    private static let invCountLUTF: [Float] = (0..<65).map {
        $0 > 0 ? Float(1.0 / Double($0)) : 0.0
    }

    /// 32-point pre-resampled word template stored in 4×`SIMD8<Float>` vectors plus precomputed
    /// shape statistics for single-pass NEON scoring.
    private struct Template32: Sendable {
        var tx0: SIMD8<Float>
        var tx1: SIMD8<Float>
        var tx2: SIMD8<Float>
        var tx3: SIMD8<Float>
        var ty0: SIMD8<Float>
        var ty1: SIMD8<Float>
        var ty2: SIMD8<Float>
        var ty3: SIMD8<Float>
        var cx: Float
        var cy: Float
        var scale: Float
        var scale2CenteredNorm2: Float
    }

    private struct TemplateBuffer: @unchecked Sendable {
        let ptr: UnsafePointer<Template32>
    }

    private struct TemplateBucket: Sendable {
        let storage: [Template32]
        let buffer: TemplateBuffer
    }

    /// Precomputed, layout-dependent index of all valid model words grouped into
    /// `(startKey, endKey)` buckets sorted by exact ideal polyline length.
    private final class LayoutIndex: @unchecked Sendable {
        let grid: KeyGrid
        let pairDist: [Double]
        let invPairDist: [Double]
        let bucketOffsets: [Int]
        let wordIDs: [Int32]
        let wordBuckets: [UInt16]
        let keyMasks: [UInt64]
        let lengths: [Double]
        let unigramBytes: [UInt8]
        let seqOffsets: [UInt32]
        let packedSeq: [UInt8]
        /// Lazily populated per-bucket 32-point SIMD templates. Once stored in `simdLock`, each
        /// bucket's contiguous buffer lives unmodified until `LayoutIndex.deinit`.
        private let simdLock: Mutex<[TemplateBucket?]>
        private let bucketCount: Int

        func fillSIMD32Buckets(
            starts: [(Int, Double)],
            ends: [(Int, Double)],
            into out: inout [TemplateBuffer?]
        ) {
            let keyCount = grid.centres.count
            var missing: [Int] = []
            var hits: [(Int, TemplateBuffer)] = []
            hits.reserveCapacity(starts.count * ends.count)
            simdLock.withLock { storage in
                for (s, _) in starts {
                    let rowBase = s &* keyCount
                    for (e, _) in ends {
                        let b = rowBase &+ e
                        guard bucketOffsets[b] < bucketOffsets[b &+ 1] else { continue }
                        if let entry = storage[b] {
                            hits.append((b, entry.buffer))
                        }
                        else {
                            missing.append(b)
                        }
                    }
                }
            }
            for (b, buf) in hits { out[b] = buf }
            guard !missing.isEmpty else { return }
            let built: [(Int, [Template32])] = missing.map { b in
                (b, buildSIMD32Bucket(b))
            }
            var newlyFilled: [(Int, TemplateBuffer)] = []
            newlyFilled.reserveCapacity(built.count)
            simdLock.withLock { storage in
                for (b, arr) in built {
                    if let existing = storage[b] {
                        newlyFilled.append((b, existing.buffer))
                    }
                    else if let ptr = arr.withUnsafeBufferPointer(\.baseAddress) {
                        let buffer = TemplateBuffer(ptr: ptr)
                        storage[b] = TemplateBucket(storage: arr, buffer: buffer)
                        newlyFilled.append((b, buffer))
                    }
                }
            }
            for (b, buf) in newlyFilled { out[b] = buf }
        }

        private func buildSIMD32Bucket(_ bucket: Int) -> [Template32] {
            let bLo = bucketOffsets[bucket]
            let bHi = bucketOffsets[bucket + 1]
            let count = bHi - bLo
            guard count > 0 else { return [] }
            let keyCount = grid.centres.count
            let inv31 = 1.0 / 31.0
            let inv32 = 1.0 / 32.0
            var out: [Template32] = []
            out.reserveCapacity(count)

            var xs = [Double](repeating: 0, count: 32)
            var ys = [Double](repeating: 0, count: 32)

            grid.centres.withUnsafeBufferPointer { centresBuf in
                pairDist.withUnsafeBufferPointer { distBuf in
                    invPairDist.withUnsafeBufferPointer { invDistBuf in
                        seqOffsets.withUnsafeBufferPointer { seqOffBuf in
                            packedSeq.withUnsafeBufferPointer { seqBuf in
                                lengths.withUnsafeBufferPointer { lengthsBuf in
                                    let centresPtr = centresBuf.baseAddress!
                                    let distPtr = distBuf.baseAddress!
                                    let invDistPtr = invDistBuf.baseAddress!
                                    let seqOffPtr = seqOffBuf.baseAddress!
                                    let seqPtr = seqBuf.baseAddress!
                                    let lengthsPtr = lengthsBuf.baseAddress!
                                    for idx in bLo..<bHi {
                                        let from = Int(seqOffPtr[idx])
                                        let to = Int(seqOffPtr[idx &+ 1])
                                        let k0 = Int(seqPtr[from])
                                        let kLast = Int(seqPtr[to &- 1])
                                        let p0 = centresPtr[k0]
                                        let pLast = centresPtr[kLast]
                                        xs[0] = p0.x
                                        ys[0] = p0.y
                                        xs[31] = pLast.x
                                        ys[31] = pLast.y
                                        var sx = p0.x + pLast.x
                                        var sy = p0.y + pLast.y
                                        var minX = min(p0.x, pLast.x)
                                        var maxX = max(p0.x, pLast.x)
                                        var minY = min(p0.y, pLast.y)
                                        var maxY = max(p0.y, pLast.y)
                                        var sumT2 =
                                            p0.x * p0.x + p0.y * p0.y + pLast.x * pLast.x
                                            + pLast.y * pLast.y

                                        let step = lengthsPtr[idx] * inv31
                                        let lastSeg = to &- 2
                                        var seg = from
                                        var walked = 0.0
                                        var ka = k0
                                        var kb = Int(seqPtr[from &+ 1])
                                        var pairIdx = ka &* keyCount &+ kb
                                        var span = distPtr[pairIdx]
                                        var invSpan = invDistPtr[pairIdx]
                                        var a = p0
                                        var b = centresPtr[kb]
                                        var segDx = (b.x - a.x) * invSpan
                                        var segDy = (b.y - a.y) * invSpan

                                        for i in 1..<31 {
                                            let target = step * Double(i)
                                            while walked + span < target, seg < lastSeg {
                                                walked += span
                                                seg &+= 1
                                                ka = kb
                                                kb = Int(seqPtr[seg &+ 1])
                                                pairIdx = ka &* keyCount &+ kb
                                                span = distPtr[pairIdx]
                                                invSpan = invDistPtr[pairIdx]
                                                a = b
                                                b = centresPtr[kb]
                                                segDx = (b.x - a.x) * invSpan
                                                segDy = (b.y - a.y) * invSpan
                                            }
                                            let along =
                                                span > 0
                                                ? min(span, max(0.0, target - walked)) : 0.0
                                            let px = a.x + along * segDx
                                            let py = a.y + along * segDy
                                            xs[i] = px
                                            ys[i] = py
                                            sx += px
                                            sy += py
                                            if px < minX { minX = px }
                                            if px > maxX { maxX = px }
                                            if py < minY { minY = py }
                                            if py > maxY { maxY = py }
                                            sumT2 += px * px + py * py
                                        }
                                        let cx = sx * inv32
                                        let cy = sy * inv32
                                        let side = max(maxX - minX, maxY - minY)
                                        let scale = side > 1e-6 ? 1.0 / side : 1.0
                                        let centeredNorm2 = max(
                                            0.0,
                                            sumT2 - 32.0 * (cx * cx + cy * cy)
                                        )
                                        out.append(
                                            Template32(
                                                tx0: SIMD8<Float>(
                                                    Float(xs[0]),
                                                    Float(xs[1]),
                                                    Float(xs[2]),
                                                    Float(xs[3]),
                                                    Float(xs[4]),
                                                    Float(xs[5]),
                                                    Float(xs[6]),
                                                    Float(xs[7])
                                                ),
                                                tx1: SIMD8<Float>(
                                                    Float(xs[8]),
                                                    Float(xs[9]),
                                                    Float(xs[10]),
                                                    Float(xs[11]),
                                                    Float(xs[12]),
                                                    Float(xs[13]),
                                                    Float(xs[14]),
                                                    Float(xs[15])
                                                ),
                                                tx2: SIMD8<Float>(
                                                    Float(xs[16]),
                                                    Float(xs[17]),
                                                    Float(xs[18]),
                                                    Float(xs[19]),
                                                    Float(xs[20]),
                                                    Float(xs[21]),
                                                    Float(xs[22]),
                                                    Float(xs[23])
                                                ),
                                                tx3: SIMD8<Float>(
                                                    Float(xs[24]),
                                                    Float(xs[25]),
                                                    Float(xs[26]),
                                                    Float(xs[27]),
                                                    Float(xs[28]),
                                                    Float(xs[29]),
                                                    Float(xs[30]),
                                                    Float(xs[31])
                                                ),
                                                ty0: SIMD8<Float>(
                                                    Float(ys[0]),
                                                    Float(ys[1]),
                                                    Float(ys[2]),
                                                    Float(ys[3]),
                                                    Float(ys[4]),
                                                    Float(ys[5]),
                                                    Float(ys[6]),
                                                    Float(ys[7])
                                                ),
                                                ty1: SIMD8<Float>(
                                                    Float(ys[8]),
                                                    Float(ys[9]),
                                                    Float(ys[10]),
                                                    Float(ys[11]),
                                                    Float(ys[12]),
                                                    Float(ys[13]),
                                                    Float(ys[14]),
                                                    Float(ys[15])
                                                ),
                                                ty2: SIMD8<Float>(
                                                    Float(ys[16]),
                                                    Float(ys[17]),
                                                    Float(ys[18]),
                                                    Float(ys[19]),
                                                    Float(ys[20]),
                                                    Float(ys[21]),
                                                    Float(ys[22]),
                                                    Float(ys[23])
                                                ),
                                                ty3: SIMD8<Float>(
                                                    Float(ys[24]),
                                                    Float(ys[25]),
                                                    Float(ys[26]),
                                                    Float(ys[27]),
                                                    Float(ys[28]),
                                                    Float(ys[29]),
                                                    Float(ys[30]),
                                                    Float(ys[31])
                                                ),
                                                cx: Float(cx),
                                                cy: Float(cy),
                                                scale: Float(scale),
                                                scale2CenteredNorm2: Float(
                                                    scale * scale * centeredNorm2
                                                )
                                            )
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
            return out
        }

        init?(keys: Keys, model: TypingDecoderModel, pitch: Vec) {
            let grid = KeyGrid(keys, model: model, pitch: pitch)
            let keyCount = grid.centres.count
            guard keyCount >= 2, keyCount <= 64 else { return nil }
            self.grid = grid
            self.bucketCount = keyCount * keyCount
            self.simdLock = Mutex([TemplateBucket?](repeating: nil, count: keyCount * keyCount))

            var pairDist = [Double](repeating: 0, count: keyCount * keyCount)
            var invPairDist = [Double](repeating: 0, count: keyCount * keyCount)
            for a in 0..<keyCount {
                for b in 0..<keyCount where a != b {
                    let d = SwipeDecoder.distance(grid.centres[a], grid.centres[b])
                    pairDist[a * keyCount + b] = d
                    invPairDist[a * keyCount + b] = d > 0 ? 1.0 / d : 0.0
                }
            }
            self.pairDist = pairDist
            self.invPairDist = invPairDist

            let wordCount = model.wordCount
            let bucketCount = keyCount * keyCount
            var bucketCounts = [Int](repeating: 0, count: bucketCount)

            var tempWordID: [Int32] = []
            var tempMask: [UInt64] = []
            var tempLength: [Double] = []
            var tempBucket: [UInt16] = []
            var tempSeqOffsets: [UInt32] = [0]
            var tempSeq: [UInt8] = []
            tempWordID.reserveCapacity(wordCount)
            tempMask.reserveCapacity(wordCount)
            tempLength.reserveCapacity(wordCount)
            tempBucket.reserveCapacity(wordCount)
            tempSeqOffsets.reserveCapacity(wordCount + 1)
            tempSeq.reserveCapacity(wordCount * 8)

            var scratch = [UInt8](repeating: 0, count: 64)
            grid.keyOfCode.withUnsafeBufferPointer { keyOfCodeBuf in
                pairDist.withUnsafeBufferPointer { distBuf in
                    let keyOfCodePtr = keyOfCodeBuf.baseAddress!
                    let distPtr = distBuf.baseAddress!
                    for i in 0..<wordCount {
                        model.withCodeBytes(i) { codes in
                            let codeCount = codes.count
                            guard codeCount >= 2, let base = codes.baseAddress else { return }
                            var count = 0
                            var last = -1
                            var length = 0.0
                            var mask: UInt64 = 0
                            for pos in 0..<codeCount {
                                let k = Int(keyOfCodePtr[Int(base[pos])])
                                if k == Int(KeyGrid.skip) || k == last { continue }
                                if k < 0 || count >= 64 { return }
                                if last >= 0 { length += distPtr[last &* keyCount &+ k] }
                                mask |= 1 &<< UInt64(k)
                                scratch[count] = UInt8(k)
                                count &+= 1
                                last = k
                            }
                            guard count >= 2 else { return }
                            let bucket = Int(scratch[0]) &* keyCount &+ last
                            bucketCounts[bucket] &+= 1
                            tempWordID.append(Int32(i))
                            tempMask.append(mask)
                            tempLength.append(length)
                            tempBucket.append(UInt16(bucket))
                            tempSeq.append(contentsOf: scratch[0..<count])
                            tempSeqOffsets.append(UInt32(tempSeq.count))
                        }
                    }
                }
            }

            let validCount = tempWordID.count
            var bucketOffsets = [Int](repeating: 0, count: bucketCount + 1)
            for b in 0..<bucketCount {
                bucketOffsets[b + 1] = bucketOffsets[b] + bucketCounts[b]
            }
            var writePos = bucketOffsets
            var order = [Int32](repeating: 0, count: validCount)
            for idx in 0..<validCount {
                let b = Int(tempBucket[idx])
                order[writePos[b]] = Int32(idx)
                writePos[b] &+= 1
            }

            // Sort each bucket by exact ideal polyline length for binary search at decode time.
            for b in 0..<bucketCount {
                let lo = bucketOffsets[b]
                let hi = bucketOffsets[b + 1]
                if hi - lo > 1 {
                    order[lo..<hi].sort { a, b in
                        let la = tempLength[Int(a)]
                        let lb = tempLength[Int(b)]
                        return la != lb ? la < lb : a < b
                    }
                }
            }

            var wordIDs = [Int32](repeating: 0, count: validCount)
            var wordBuckets = [UInt16](repeating: 0, count: validCount)
            var keyMasks = [UInt64](repeating: 0, count: validCount)
            var lengths = [Double](repeating: 0, count: validCount)
            var unigramBytes = [UInt8](repeating: 0, count: validCount)
            var seqOffsets: [UInt32] = []
            seqOffsets.reserveCapacity(validCount + 1)
            seqOffsets.append(0)
            var packedSeq: [UInt8] = []
            packedSeq.reserveCapacity(tempSeq.count)

            for outIdx in 0..<validCount {
                let src = Int(order[outIdx])
                let wid = tempWordID[src]
                wordIDs[outIdx] = wid
                wordBuckets[outIdx] = tempBucket[src]
                keyMasks[outIdx] = tempMask[src]
                lengths[outIdx] = tempLength[src]
                unigramBytes[outIdx] = model.unigramByte(Int(wid))
                let sFrom = Int(tempSeqOffsets[src])
                let sTo = Int(tempSeqOffsets[src + 1])
                packedSeq.append(contentsOf: tempSeq[sFrom..<sTo])
                seqOffsets.append(UInt32(packedSeq.count))
            }

            self.bucketOffsets = bucketOffsets
            self.wordIDs = wordIDs
            self.wordBuckets = wordBuckets
            self.keyMasks = keyMasks
            self.lengths = lengths
            self.unigramBytes = unigramBytes
            self.seqOffsets = seqOffsets
            self.packedSeq = packedSeq
        }
    }

    private final class LayoutIndexCache: Sendable {
        private let state = Mutex<(keys: Keys, index: LayoutIndex)?>(nil)

        func get(for keys: Keys) -> LayoutIndex? {
            state.withLock { entry in
                guard let entry, entry.keys.pitch == keys.pitch, entry.keys == keys else {
                    return nil
                }
                return entry.index
            }
        }

        func set(_ index: LayoutIndex, for keys: Keys) {
            state.withLock { $0 = (keys, index) }
        }
    }

    /// The finger's path in pitches without repeated points, resampled, its shape, and where
    /// it turned or paused.
    private struct Gesture {
        var raw: [Vec] = []
        var rawSegLen: [Double] = []
        var rawInvSegLen: [Double] = []
        var minX = Double.infinity
        var maxX = -Double.infinity
        var minY = Double.infinity
        var maxY = -Double.infinity
        var length = 0.0
        var points: [Vec]
        var shape: [Vec]
        var shapeNorm2 = 0.0
        var evidence: [Evidence] = []
        /// Whether the path's times showed where it paused: without them a key the word goes
        /// straight through can't have shown itself.
        var timed = false

        init?(_ path: [CGPoint], times: [TimeInterval]?, pitch: Vec, parameters p: Parameters) {
            let times = times?.count == path.count ? times : nil
            let invPitchX = 1.0 / pitch.x
            let invPitchY = 1.0 / pitch.y
            raw.reserveCapacity(path.count)
            rawSegLen.reserveCapacity(max(0, path.count - 1))
            rawInvSegLen.reserveCapacity(max(0, path.count - 1))
            var stamps: [Double] = []
            if times != nil { stamps.reserveCapacity(path.count) }
            let minStepSq = 1e-8
            for (i, point) in path.enumerated() {
                let v = Vec(x: Double(point.x) * invPitchX, y: Double(point.y) * invPitchY)
                if let last = raw.last {
                    let dx = v.x - last.x
                    let dy = v.y - last.y
                    let stepSq = dx * dx + dy * dy
                    guard stepSq > minStepSq else { continue }
                    let step = stepSq.squareRoot()
                    length += step
                    rawSegLen.append(step)
                    rawInvSegLen.append(1.0 / step)
                }
                raw.append(v)
                if v.x < minX { minX = v.x }
                if v.x > maxX { maxX = v.x }
                if v.y < minY { minY = v.y }
                if v.y > maxY { maxY = v.y }
                // A still finger sends no points: the time it stayed goes to the next one's step.
                if let times { stamps.append(max(times[i], stamps.last ?? times[i])) }
            }
            guard raw.count >= 2, length > 0 else { return nil }
            points = [Vec](repeating: Vec(x: 0, y: 0), count: p.samples)
            SwipeDecoder.resample(
                raw,
                segLen: rawSegLen,
                invSegLen: rawInvSegLen,
                length: length,
                into: &points
            )
            shape = SwipeDecoder.normalized(points)
            var s2 = 0.0
            for v in shape { s2 += v.x * v.x + v.y * v.y }
            shapeNorm2 = s2
            let duration = (stamps.last ?? 0) - (stamps.first ?? 0)
            timed = duration > 0.02
            evidence = SwipeDecoder.evidence(
                raw,
                segLen: rawSegLen,
                invSegLen: rawInvSegLen,
                times: timed ? stamps : nil,
                length: length,
                parameters: p
            )
        }
    }

    // MARK: - Turns and Pauses
    /// A point where the finger turned or slowed: a key it meant, most likely. `strength`
    /// is 0 to 1.
    struct Evidence: Equatable, Sendable {
        var point: Vec
        var strength: Double
    }

    /// The path's turns and pauses, in order along it: the path is read every
    /// `evidenceStep` pitches; a point scores by how sharply the path turns there and how
    /// long the finger took over it against the rest of the swipe; the strongest points
    /// at least `evidenceSpacing` apart, away from the ends, count.
    static func evidence(_ raw: [Vec], times: [Double]?, length: Double, parameters p: Parameters)
        -> [Evidence]
    {
        var segLen: [Double] = []
        var invSegLen: [Double] = []
        if raw.count >= 2 {
            segLen.reserveCapacity(raw.count - 1)
            invSegLen.reserveCapacity(raw.count - 1)
            for i in 0..<(raw.count - 1) {
                let d = distance(raw[i], raw[i + 1])
                segLen.append(d)
                invSegLen.append(d > 0 ? 1.0 / d : 0.0)
            }
        }
        return evidence(
            raw,
            segLen: segLen,
            invSegLen: invSegLen,
            times: times,
            length: length,
            parameters: p
        )
    }

    private static func evidence(
        _ raw: [Vec],
        segLen: [Double],
        invSegLen: [Double],
        times: [Double]?,
        length: Double,
        parameters p: Parameters
    ) -> [Evidence] {
        let count = Int(length / p.evidenceStep) + 1
        guard count >= 5 else { return [] }
        let step = length / Double(count - 1)
        let guardCount = Int((p.evidenceGuard / step).rounded(.up))
        guard count > 2 * guardCount + 1 else { return [] }

        var points = [Vec](repeating: Vec(x: 0, y: 0), count: count)
        var at = times != nil ? [Double](repeating: 0, count: count) : []
        // Fused point resampling and time interpolation in a single walk using precomputed lengths.
        points[0] = raw[0]
        points[count - 1] = raw[raw.count - 1]
        if let times {
            at[0] = times[0]
            at[count - 1] = times[raw.count - 1]
        }
        var segment = 0
        var walked = 0.0
        let lastSeg = raw.count - 2
        var span = segLen[0]
        var invSpan = invSegLen[0]
        for i in 1..<(count - 1) {
            let target = step * Double(i)
            while walked + span < target, segment < lastSeg {
                walked += span
                segment += 1
                span = segLen[segment]
                invSpan = invSegLen[segment]
            }
            let t = span > 0 ? min(1.0, max(0.0, (target - walked) * invSpan)) : 0.0
            let a = raw[segment]
            let b = raw[segment + 1]
            points[i] = Vec(x: a.x + t * (b.x - a.x), y: a.y + t * (b.y - a.y))
            if let times {
                at[i] = times[segment] + t * (times[segment + 1] - times[segment])
            }
        }

        var score = [Double](repeating: 0, count: count)
        let k = max(1, Int((p.turnWindow / step).rounded()))
        if count > 2 * k {
            let turnRange = p.turnFull - p.turnFrom
            let invTurnRange = turnRange > 0 ? 1.0 / turnRange : 0.0
            let useTanPrecheck = p.turnFrom > 0 && p.turnFrom < 90
            let tanTurnFrom = useTanPrecheck ? tan(p.turnFrom * .pi / 180) : 0.0
            let radToDeg = 180.0 / .pi
            let lo = max(k, guardCount)
            let hi = min(count - k, count - guardCount)
            if lo < hi {
                for i in lo..<hi {
                    let ax = points[i].x - points[i - k].x
                    let ay = points[i].y - points[i - k].y
                    let bx = points[i + k].x - points[i].x
                    let by = points[i + k].y - points[i].y
                    let cross = abs(ax * by - ay * bx)
                    let dot = ax * bx + ay * by
                    if useTanPrecheck, dot >= 0, cross <= dot * tanTurnFrom { continue }
                    let angle = atan2(cross, dot) * radToDeg
                    if angle > p.turnFrom {
                        score[i] = min(1.0, (angle - p.turnFrom) * invTurnRange)
                    }
                }
            }
        }
        if times != nil {
            let w = max(1, Int((p.dwellWindow / step).rounded()))
            let invStep = 1.0 / step
            let midCount = (count - guardCount) - guardCount
            var perPitch = [Double](repeating: 0, count: midCount)
            for idx in 0..<midCount {
                let i = guardCount + idx
                let lo = max(0, i - w)
                let hi = min(count - 1, i + w)
                perPitch[idx] = (at[hi] - at[lo]) * invStep / Double(hi - lo)
            }
            var middle = perPitch
            middle.sort()
            let median = middle[middle.count / 2]
            if median > 0 {
                let invMedian = 1.0 / median
                let threshold = median * p.dwellFrom
                let from = log(p.dwellFrom)
                let invLogRange = 1.0 / (log(p.dwellFull) - from)
                for idx in 0..<midCount {
                    let pp = perPitch[idx]
                    if pp > threshold {
                        let dwell = min(1.0, (log(pp * invMedian) - from) * invLogRange)
                        let i = guardCount + idx
                        if dwell > score[i] { score[i] = dwell }
                    }
                }
            }
        }
        // The strongest first, each keeping its neighbours within the spacing out.
        let spacing = max(1, Int((p.evidenceSpacing / step).rounded()))
        var order: [Int] = []
        order.reserveCapacity(count - 2 * guardCount)
        for i in guardCount..<(count - guardCount) where score[i] >= p.evidenceFloor {
            order.append(i)
        }
        guard !order.isEmpty else { return [] }
        order.sort { score[$0] != score[$1] ? score[$0] > score[$1] : $0 < $1 }
        var taken: [Int] = []
        taken.reserveCapacity(min(order.count, 32))
        for i in order where taken.allSatisfy({ abs($0 - i) >= spacing }) {
            taken.append(i)
        }
        taken.sort()
        return taken.map { Evidence(point: points[$0], strength: score[$0]) }
    }

    /// Nats for how well a word's keys (`keys[0..<count]`, in pitches) account for the
    /// path's turns and pauses, in order: an edit distance where a key accounts for the turns
    /// or pauses near it (by how far it lies from each), a turn or pause no key accounts for
    /// costs by its strength, and a key with none costs `cornerKeyCost` where the word
    /// turns, `straightKeyCost` where it goes straight on (and the path's times would have
    /// shown a pause). The first and last keys cost nothing without one.
    private static func evidenceCost(
        _ keys: [Vec],
        count m: Int,
        gesture: Gesture,
        unexplainedCosts: [Double],
        parameters p: Parameters,
        rows: inout ([Double], [Double])
    ) -> Double {
        let evidence = gesture.evidence
        let n = evidence.count
        guard m >= 2 else { return 0 }
        let reach = p.evidenceReach * p.evidenceReach
        let invSpread = 1.0 / (2 * p.evidenceSigma * p.evidenceSigma)
        let straight = cos(p.straightAngle * .pi / 180)
        let straightSq = straight * straight
        let straightCost = gesture.timed ? p.straightKeyCost : 0.0
        let cornerCost = p.cornerKeyCost

        @inline(__always) func missing(_ i: Int) -> Double {
            guard i > 0, i < m - 1 else { return 0 }
            let ax = keys[i].x - keys[i - 1].x
            let ay = keys[i].y - keys[i - 1].y
            let bx = keys[i + 1].x - keys[i].x
            let by = keys[i + 1].y - keys[i].y
            let la2 = ax * ax + ay * ay
            let lb2 = bx * bx + by * by
            guard la2 > 1e-12, lb2 > 1e-12 else { return 0 }
            let dot = ax * bx + ay * by
            let goesStraight: Bool
            if straight >= 0 {
                goesStraight = dot >= 0 && dot * dot >= straightSq * la2 * lb2
            }
            else {
                goesStraight = dot >= 0 || dot * dot <= straightSq * la2 * lb2
            }
            return goesStraight ? straightCost : cornerCost
        }

        // Fast path when no evidence points exist: only column 0 accumulates `missing(i)`.
        if n == 0 {
            var total = 0.0
            for i in 1..<(m - 1) { total += missing(i) }
            return total
        }

        // Row i: keys 0...i placed; column j: the first j turns and pauses read.
        rows.0[0] = 0
        let k0 = keys[0]
        for j in 0..<n {
            let d = squared(k0, evidence[j].point)
            let acc = d <= reach ? d * invSpread : Double.infinity
            rows.0[j + 1] = rows.0[j] + min(unexplainedCosts[j], acc)
        }
        for i in 1..<m {
            let skip = missing(i)
            let ki = keys[i]
            rows.1[0] = rows.0[0] + skip
            for j in 0..<n {
                let d = squared(ki, evidence[j].point)
                let near = d <= reach ? d * invSpread : Double.infinity
                var best = rows.0[j + 1] + skip
                let diag = rows.0[j] + near
                if diag < best { best = diag }
                let stay = rows.1[j] + min(unexplainedCosts[j], near)
                if stay < best { best = stay }
                rows.1[j + 1] = best
            }
            swap(&rows.0, &rows.1)
        }
        return rows.0[n]
    }

    @inline(__always) static func distance(_ a: Vec, _ b: Vec) -> Double {
        ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
    }

    @inline(__always) private static func squared(_ a: Vec, _ b: Vec) -> Double {
        (a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)
    }

    /// Computes squared distance from every key centre to `gesture.raw`, skipping keys outside
    /// the gesture's expanded bounding box and setting `farMask` for keys beyond `nearRadius`.
    private static func computeNearSquared(
        centres: [Vec],
        gesture: Gesture,
        nearRadius: Double,
        nearRadiusSq: Double,
        nearSq: inout [Double],
        farMask: inout UInt64
    ) {
        let minX = gesture.minX - nearRadius
        let maxX = gesture.maxX + nearRadius
        let minY = gesture.minY - nearRadius
        let maxY = gesture.maxY + nearRadius
        let keyCount = centres.count

        // Identify keys inside expanded AABB.
        var activeKeys: [Int] = []
        activeKeys.reserveCapacity(keyCount)
        for k in 0..<keyCount {
            let c = centres[k]
            if c.x < minX || c.x > maxX || c.y < minY || c.y > maxY {
                farMask |= 1 << UInt64(k)
            }
            else {
                activeKeys.append(k)
            }
        }
        guard !activeKeys.isEmpty else { return }

        let raw = gesture.raw
        let segCount = raw.count - 1
        // Outer loop over segments so dx/dy/invSpan are computed once per segment instead of K times.
        for i in 0..<segCount {
            let a = raw[i]
            let b = raw[i + 1]
            let dx = b.x - a.x
            let dy = b.y - a.y
            let span = dx * dx + dy * dy
            let invSpan = span > 0 ? 1.0 / span : 0.0
            for k in activeKeys {
                let c = centres[k]
                let t =
                    span > 0
                    ? min(1.0, max(0.0, ((c.x - a.x) * dx + (c.y - a.y) * dy) * invSpan)) : 0.0
                let px = a.x + t * dx - c.x
                let py = a.y + t * dy - c.y
                let d2 = px * px + py * py
                if d2 < nearSq[k] { nearSq[k] = d2 }
            }
        }
        for k in activeKeys where nearSq[k] > nearRadiusSq {
            farMask |= 1 << UInt64(k)
        }
    }

    /// The keys within `radius` of `point`, nearest first, at most `limit`, with their
    /// squared distances; the nearest two however far.
    private static func nearest(_ centres: [Vec], to point: Vec, radius: Double, limit: Int) -> [(
        Int, Double
    )] {
        guard limit > 0 else { return [] }
        let radiusSq = radius * radius
        var top: [(Int, Double)] = []
        top.reserveCapacity(limit + 1)
        for k in centres.indices {
            let d2 = squared(centres[k], point)
            if top.count == limit, d2 >= top[limit - 1].1 { continue }
            var pos = top.count
            while pos > 0, top[pos - 1].1 > d2 { pos -= 1 }
            top.insert((k, d2), at: pos)
            if top.count > limit { top.removeLast() }
        }
        var withinCount = 0
        while withinCount < top.count, top[withinCount].1 <= radiusSq {
            withinCount += 1
        }
        let keep = max(withinCount, min(2, top.count))
        if keep < top.count { top.removeLast(top.count - keep) }
        return top
    }

    /// Linear-time partial selection so the `k` smallest elements by `.rough` occupy `0..<k`.
    private static func quickSelect(_ items: inout [(handle: Int32, rough: Float)], k: Int) {
        guard k > 0, k < items.count else { return }
        var lo = 0
        var hi = items.count - 1
        while lo < hi {
            let mid = (lo + hi) >> 1
            if items[mid].rough < items[lo].rough { items.swapAt(lo, mid) }
            if items[hi].rough < items[lo].rough { items.swapAt(lo, hi) }
            if items[hi].rough < items[mid].rough { items.swapAt(mid, hi) }
            let pivot = items[mid].rough
            var i = lo
            var j = hi
            while i <= j {
                while items[i].rough < pivot { i += 1 }
                while items[j].rough > pivot { j -= 1 }
                if i <= j {
                    items.swapAt(i, j)
                    i += 1
                    j -= 1
                }
            }
            if j >= k {
                hi = j
            }
            else if i <= k {
                lo = i
            }
            else {
                break
            }
        }
    }

    static func distance(from point: Vec, toPolyline line: [Vec]) -> Double {
        var best = Double.infinity
        for i in 1..<line.count {
            let a = line[i - 1]
            let b = line[i]
            let dx = b.x - a.x
            let dy = b.y - a.y
            let span = dx * dx + dy * dy
            var t = span > 0 ? ((point.x - a.x) * dx + (point.y - a.y) * dy) / span : 0
            t = min(1, max(0, t))
            best = min(best, squared(point, Vec(x: a.x + t * dx, y: a.y + t * dy)))
        }
        return best.squareRoot()
    }

    /// `count` points of `line` (`length` long) evenly spaced along it into `out`,
    /// first and last included.
    static func resample(_ line: [Vec], count: Int, length: Double, into out: inout [Vec]) {
        let samples = out.count
        out[0] = line[0]
        out[samples - 1] = line[count - 1]
        guard samples > 2 else { return }
        let step = length / Double(samples - 1)
        var segment = 0
        var walked = 0.0
        var span = distance(line[0], line[min(1, count - 1)])
        var invSpan = span > 0 ? 1.0 / span : 0.0
        for i in 1..<(samples - 1) {
            let target = step * Double(i)
            while walked + span < target, segment < count - 2 {
                walked += span
                segment += 1
                span = distance(line[segment], line[segment + 1])
                invSpan = span > 0 ? 1.0 / span : 0.0
            }
            let a = line[segment]
            let b = line[min(segment + 1, count - 1)]
            let t = span > 0 ? min(1, max(0, (target - walked) * invSpan)) : 0
            out[i] = Vec(x: a.x + t * (b.x - a.x), y: a.y + t * (b.y - a.y))
        }
    }

    private static func resample(
        _ line: [Vec],
        segLen: [Double],
        invSegLen: [Double],
        length: Double,
        into out: inout [Vec]
    ) {
        let samples = out.count
        let count = line.count
        out[0] = line[0]
        out[samples - 1] = line[count - 1]
        guard samples > 2 else { return }
        let step = length / Double(samples - 1)
        var segment = 0
        var walked = 0.0
        var span = segLen[0]
        var invSpan = invSegLen[0]
        for i in 1..<(samples - 1) {
            let target = step * Double(i)
            while walked + span < target, segment < count - 2 {
                walked += span
                segment += 1
                span = segLen[segment]
                invSpan = invSegLen[segment]
            }
            let a = line[segment]
            let b = line[segment + 1]
            let t = span > 0 ? min(1.0, max(0.0, (target - walked) * invSpan)) : 0.0
            out[i] = Vec(x: a.x + t * (b.x - a.x), y: a.y + t * (b.y - a.y))
        }
    }

    @inline(__always) private static func unpackTemplate32(
        _ tPtr: UnsafePointer<Template32>,
        into out: inout [Vec]
    ) {
        let tx0 = tPtr.pointee.tx0
        let tx1 = tPtr.pointee.tx1
        let tx2 = tPtr.pointee.tx2
        let tx3 = tPtr.pointee.tx3
        let ty0 = tPtr.pointee.ty0
        let ty1 = tPtr.pointee.ty1
        let ty2 = tPtr.pointee.ty2
        let ty3 = tPtr.pointee.ty3
        for i in 0..<8 {
            out[i] = Vec(x: Double(tx0[i]), y: Double(ty0[i]))
            out[i &+ 8] = Vec(x: Double(tx1[i]), y: Double(ty1[i]))
            out[i &+ 16] = Vec(x: Double(tx2[i]), y: Double(ty2[i]))
            out[i &+ 24] = Vec(x: Double(tx3[i]), y: Double(ty3[i]))
        }
    }

    private static func resampleIndexed(
        seq: [UInt8],
        from: Int,
        count: Int,
        length: Double,
        centres: [Vec],
        pairDist: [Double],
        invPairDist: [Double],
        keyCount: Int,
        into out: inout [Vec]
    ) {
        let samples = out.count
        let k0 = Int(seq[from])
        let kLast = Int(seq[from + count - 1])
        out[0] = centres[k0]
        out[samples - 1] = centres[kLast]
        guard samples > 2 else { return }
        let step = length / Double(samples - 1)
        let lastSeg = from + count - 2
        var seg = from
        var walked = 0.0
        var ka = k0
        var kb = Int(seq[from + 1])
        var pairIdx = ka * keyCount + kb
        var span = pairDist[pairIdx]
        var invSpan = invPairDist[pairIdx]
        var a = centres[ka]
        var b = centres[kb]
        var segDx = (b.x - a.x) * invSpan
        var segDy = (b.y - a.y) * invSpan
        for i in 1..<(samples - 1) {
            let target = step * Double(i)
            while walked + span < target, seg < lastSeg {
                walked += span
                seg += 1
                ka = kb
                kb = Int(seq[seg + 1])
                pairIdx = ka * keyCount + kb
                span = pairDist[pairIdx]
                invSpan = invPairDist[pairIdx]
                a = b
                b = centres[kb]
                segDx = (b.x - a.x) * invSpan
                segDy = (b.y - a.y) * invSpan
            }
            let along = span > 0 ? min(span, max(0.0, target - walked)) : 0.0
            out[i] = Vec(x: a.x + along * segDx, y: a.y + along * segDy)
        }
    }

    /// The points moved to their centroid and scaled so their bounding box's longer side is 1.
    static func normalized(_ points: [Vec]) -> [Vec] {
        let (centre, scale) = frame(points)
        return points.map { Vec(x: ($0.x - centre.x) * scale, y: ($0.y - centre.y) * scale) }
    }

    @inline(__always) private static func frame(_ points: [Vec]) -> (Vec, Double) {
        var sx = 0.0
        var sy = 0.0
        var minX = Double.infinity
        var maxX = -Double.infinity
        var minY = Double.infinity
        var maxY = -Double.infinity
        for v in points {
            sx += v.x
            sy += v.y
            minX = min(minX, v.x)
            maxX = max(maxX, v.x)
            minY = min(minY, v.y)
            maxY = max(maxY, v.y)
        }
        let side = max(maxX - minX, maxY - minY)
        let n = Double(points.count)
        return (Vec(x: sx / n, y: sy / n), side > 1e-6 ? 1 / side : 1)
    }

    /// Dynamic time warping of two equally long point lists within a band, symmetric steps
    /// (a diagonal step counts twice), as a mean squared distance.
    private static func warpedDistance(
        _ a: [Vec],
        _ b: [Vec],
        band: Int,
        rows: inout ([Double], [Double])
    ) -> Double {
        let n = a.count
        let inf = Double.infinity
        // Row 0: only cells `0...min(n-1, band)` are active, plus sentinel at `band + 1`.
        let hi0 = min(n - 1, band)
        let a0 = a[0]
        var left = 2.0 * squared(a0, b[0])
        rows.0[0] = left
        if hi0 >= 1 {
            for j in 1...hi0 {
                left += squared(a0, b[j])
                rows.0[j] = left
            }
        }
        if hi0 + 1 < n { rows.0[hi0 + 1] = inf }

        for i in 1..<n {
            let ai = a[i]
            let lo = max(0, i - band)
            let hi = min(n - 1, i + band)
            if lo > 0 { rows.1[lo - 1] = inf }
            if hi + 1 < n { rows.1[hi + 1] = inf }

            var leftVal: Double
            var jStart: Int
            if lo == 0 {
                let c0 = squared(ai, b[0])
                leftVal = rows.0[0] + c0
                rows.1[0] = leftVal
                jStart = 1
            }
            else {
                leftVal = inf
                jStart = lo
            }
            if jStart <= hi {
                var prevDiag = rows.0[jStart - 1]
                for j in jStart...hi {
                    let c = squared(ai, b[j])
                    let up = rows.0[j]
                    var best = prevDiag + 2.0 * c
                    let fromUp = up + c
                    if fromUp < best { best = fromUp }
                    let fromLeft = leftVal + c
                    if fromLeft < best { best = fromLeft }
                    rows.1[j] = best
                    leftVal = best
                    prevDiag = up
                }
            }
            swap(&rows.0, &rows.1)
        }
        return rows.0[n - 1] / Double(2 * n)
    }
}

// MARK: - Keys
nonisolated extension SwipeDecoder {
    /// The layout's letter keys: each one's centre, and the distance between neighbouring keys'
    /// centres (a key plus its gap) across and down.
    struct Keys: Equatable, Sendable {
        var centres: [Character: CGPoint]
        var pitch: CGSize
    }
}

// MARK: - NeverSuggest
nonisolated extension SwipeDecoder {
    /// Model words and two-word readings never offered (`OffensiveWords`): still scored as
    /// words, but never a reading.
    struct NeverSuggest: Equatable, Sendable {
        struct Pair: Hashable, Sendable {
            var first: Int
            var second: Int
        }

        var words: Set<Int> = []
        var pairs: Set<Pair> = []

        init() {}

        // MARK: - Expressions
        /// Whether `word` after `previous` makes a blocked two-word expression.
        func follows(_ word: Int, after previous: Int?) -> Bool {
            guard let previous, !pairs.isEmpty else { return false }
            return pairs.contains(Pair(first: previous, second: word))
        }

        // MARK: - Loading
        /// `blocked`'s words and two-word phrases that are in `model`.
        init(_ blocked: [String], model: TypingDecoderModel) {
            for entry in blocked {
                let parts = entry.split(separator: " ").map(String.init)
                switch parts.count {
                case 1:
                    if let i = model.index(of: entry) { words.insert(i) }
                case 2:
                    if let a = model.index(of: parts[0]), let b = model.index(of: parts[1]) {
                        pairs.insert(Pair(first: a, second: b))
                    }
                default:
                    break
                }
            }
        }
    }
}
