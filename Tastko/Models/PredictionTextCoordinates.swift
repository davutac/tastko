// MARK: - Prediction Text Coordinates
nonisolated enum PredictionTextCoordinates {
    // MARK: - AX Range to AXValue Mapping
    static func selection(
        in text: String,
        range: AccessibilityTextRange,
        textForRange: (AccessibilityTextRange) -> String?
    ) -> AccessibilityTextRange? {
        guard range.isInsertionPoint, range.location >= 0 else { return range }

        // Single scalar pass to locate the first line break. Without a break before or at the
        // cursor, AXValue and omitted-newline coordinates are identical there.
        let scalars = text.unicodeScalars
        var firstBreakOffset = 0
        var firstBreakIndex: String.UnicodeScalarView.Index?
        var idx = scalars.startIndex
        while idx < scalars.endIndex {
            let scalar = scalars[idx]
            if isNewlineScalar(scalar) {
                firstBreakIndex = idx
                break
            }
            if firstBreakOffset >= range.location { return range }
            firstBreakOffset += utf16Width(of: scalar)
            idx = scalars.index(after: idx)
        }
        guard let firstBreakIndex else { return range }

        // Probe a tiny prefix spanning the first line break instead of copying the entire
        // document over Accessibility IPC. Native fields return the break; omitted-newline
        // web editors skip it. Fall back to full-document probes only when a provider rejects
        // subrange requests (e.g. returns nil).
        var probeEndIndex = firstBreakIndex
        var probeUTF16Length = firstBreakOffset
        var newlineRunUTF16 = 0
        while probeEndIndex < scalars.endIndex, isNewlineScalar(scalars[probeEndIndex]) {
            let w = utf16Width(of: scalars[probeEndIndex])
            probeUTF16Length += w
            newlineRunUTF16 += w
            probeEndIndex = scalars.index(after: probeEndIndex)
        }
        let afterNewlineIndex = probeEndIndex
        // Avoid splitting a leading supplementary scalar in compact mode when the newline run is 1 unit.
        if newlineRunUTF16 == 1, probeEndIndex < scalars.endIndex,
            utf16Width(of: scalars[probeEndIndex]) == 2
        {
            probeUTF16Length += 2
            probeEndIndex = scalars.index(after: probeEndIndex)
        }

        if let probe = textForRange(
            AccessibilityTextRange(location: 0, length: probeUTF16Length)
        ) {
            if probe == text[..<probeEndIndex] { return range }
            switch matchCompactPrefix(
                probe,
                in: text,
                firstBreakIndex: firstBreakIndex,
                firstBreakOffset: firstBreakOffset,
                afterBreakIndex: afterNewlineIndex,
                probeUTF16Length: probeUTF16Length
            ) {
            case .matched:
                return mapOmittedNewlineOffset(range.location, in: text)
            case .mismatch:
                // Non-nil response matched neither native nor omitted-newline prefix.
                return range
            case .ambiguousBoundary:
                // Compact prefix ended mid-surrogate; fall through to full-text check.
                break
            }
        }

        // Subrange probe returned nil (some AX providers only accept the full range length).
        let textUTF16Count = text.utf16.count
        let fullText =
            probeUTF16Length == textUTF16Count
            ? nil
            : textForRange(AccessibilityTextRange(location: 0, length: textUTF16Count))
        if fullText == text { return range }
        let rangeText = strippedNewlines(from: text)
        let reportedText =
            fullText
            ?? textForRange(
                AccessibilityTextRange(location: 0, length: rangeText.utf16.count)
            )
        guard reportedText == rangeText else { return range }
        return mapOmittedNewlineOffset(range.location, in: text)
    }

    // MARK: - Helpers
    private enum CompactPrefixMatch {
        case matched
        case mismatch
        case ambiguousBoundary
    }

    private static func matchCompactPrefix(
        _ probe: String,
        in text: String,
        firstBreakIndex: String.UnicodeScalarView.Index,
        firstBreakOffset: Int,
        afterBreakIndex: String.UnicodeScalarView.Index,
        probeUTF16Length: Int
    ) -> CompactPrefixMatch {
        let probeScalars = probe.unicodeScalars
        let textScalars = text.unicodeScalars
        var pIdx = probeScalars.startIndex
        var tIdx = textScalars.startIndex
        // Compare scalars before the first break directly (zero allocation).
        while tIdx < firstBreakIndex {
            guard pIdx < probeScalars.endIndex, probeScalars[pIdx] == textScalars[tIdx] else {
                return .mismatch
            }
            pIdx = probeScalars.index(after: pIdx)
            tIdx = textScalars.index(after: tIdx)
        }
        // Compare remaining probe scalars against non-newline scalars following the first break.
        var compactUTF16 = firstBreakOffset
        tIdx = afterBreakIndex
        while tIdx < textScalars.endIndex, compactUTF16 < probeUTF16Length {
            let scalar = textScalars[tIdx]
            if !isNewlineScalar(scalar) {
                let w = utf16Width(of: scalar)
                if compactUTF16 + w > probeUTF16Length {
                    return .ambiguousBoundary
                }
                guard pIdx < probeScalars.endIndex, probeScalars[pIdx] == scalar else {
                    return .mismatch
                }
                pIdx = probeScalars.index(after: pIdx)
                compactUTF16 += w
            }
            tIdx = textScalars.index(after: tIdx)
        }
        if compactUTF16 == probeUTF16Length, pIdx == probeScalars.endIndex {
            return .matched
        }
        return .mismatch
    }

    private static func mapOmittedNewlineOffset(
        _ targetRangeOffset: Int,
        in text: String
    ) -> AccessibilityTextRange? {
        if let mapped = text.utf8.withContiguousStorageIfAvailable({
            buf -> AccessibilityTextRange? in
            let count = buf.count
            var i = 0
            var rangeOffset = 0
            var valueOffset = 0
            while i < count {
                let b0 = buf[i]
                var width = 1
                var newline = false
                if b0 < 0x80 {
                    newline = b0 == 0x0A || b0 == 0x0B || b0 == 0x0C || b0 == 0x0D
                    i &+= 1
                }
                else if b0 < 0xE0 {
                    if b0 == 0xC2, i &+ 1 < count, buf[i &+ 1] == 0x85 {
                        newline = true
                    }
                    i &+= 2
                }
                else if b0 < 0xF0 {
                    if b0 == 0xE2, i &+ 2 < count, buf[i &+ 1] == 0x80 {
                        let b2 = buf[i &+ 2]
                        newline = b2 == 0xA8 || b2 == 0xA9
                    }
                    i &+= 3
                }
                else {
                    width = 2
                    i &+= 4
                }
                if rangeOffset == targetRangeOffset {
                    // Both sides of an omitted newline share one AX offset. Without
                    // cursor affinity there is no safe way to pick either side.
                    if newline { return nil }
                    return AccessibilityTextRange(location: valueOffset, length: 0)
                }
                valueOffset &+= width
                if !newline { rangeOffset &+= width }
            }
            guard rangeOffset == targetRangeOffset else { return nil }
            return AccessibilityTextRange(location: valueOffset, length: 0)
        }) {
            return mapped
        }
        var rangeOffset = 0
        var valueOffset = 0
        for scalar in text.unicodeScalars {
            let newline = isNewlineScalar(scalar)
            if rangeOffset == targetRangeOffset {
                guard !newline else { return nil }
                return AccessibilityTextRange(location: valueOffset, length: 0)
            }
            let width = utf16Width(of: scalar)
            valueOffset += width
            if !newline { rangeOffset += width }
        }
        guard rangeOffset == targetRangeOffset else { return nil }
        return AccessibilityTextRange(location: valueOffset, length: 0)
    }

    private static func strippedNewlines(from text: String) -> String {
        var out = String()
        out.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars where !isNewlineScalar(scalar) {
            out.unicodeScalars.append(scalar)
        }
        return out
    }

    @inline(__always) private static func utf16Width(of scalar: Unicode.Scalar) -> Int {
        scalar.value > 0xFFFF ? 2 : 1
    }

    @inline(__always) private static func isNewlineScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x000A, 0x000B, 0x000C, 0x000D, 0x0085, 0x2028, 0x2029:
            true
        default:
            false
        }
    }
}
