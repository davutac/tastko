import Darwin

// MARK: - PredictionSpace
struct PredictionSpace {
    let before: PredictionContext
    /// The field text up to the cursor once the accepted word and its space land.
    let expectedText: String
    /// The text after the cursor, which the accepted word must not change.
    let followingText: String
    private let expectedUTF8Count: Int
    private let followingUTF8Count: Int
    private let expectedUTF16Count: Int
    var awaitingInsertion = true

    // MARK: - Accepted Prediction
    init?(insertion: PredictionInsertion, context: PredictionContext) {
        guard context.source == .accessibility, context.input.isAtLineEnd,
            insertion.text.hasSuffix(" "),
            let text = context.value.text,
            let location = context.value.selectedRange?.location,
            let utf16Cursor = text.utf16.index(
                text.startIndex,
                offsetBy: location,
                limitedBy: text.endIndex
            ),
            let cursor = utf16Cursor.samePosition(in: text)
        else { return nil }
        before = context
        let prefixSlice = text[..<cursor].dropLast(insertion.deleteBackwardCount)
        var expected = String()
        expected.reserveCapacity(prefixSlice.utf8.count + insertion.text.utf8.count)
        expected.append(contentsOf: prefixSlice)
        expected.append(insertion.text)
        expectedText = expected
        followingText = String(text[cursor...])
        expectedUTF8Count = expectedText.utf8.count
        followingUTF8Count = followingText.utf8.count
        expectedUTF16Count = expectedText.utf16.count
    }

    // MARK: - Field Comparison
    /// Whether the field shows the accepted word and its space, and nothing more.
    func isInserted(in context: PredictionContext) -> Bool {
        typedAfterSpace(in: context) == ""
    }

    /// The text typed right after the automatic space, when nothing else changed.
    func typedAfterSpace(in context: PredictionContext) -> String? {
        guard let selectedRange = context.value.selectedRange,
            selectedRange.isInsertionPoint,
            selectedRange.location >= expectedUTF16Count,
            let text = context.value.text
        else { return nil }
        let textUTF8Count = text.utf8.count
        if textUTF8Count >= expectedUTF8Count + followingUTF8Count,
            matchesUTF8PrefixAndSuffix(in: text, textUTF8Count: textUTF8Count)
        {
            let start = text.utf8.index(text.startIndex, offsetBy: expectedUTF8Count)
            let end = text.utf8.index(text.endIndex, offsetBy: -followingUTF8Count)
            // `expectedText` always ends with ASCII `" "`, which cannot merge with any ASCII byte.
            let prefixBoundarySafe = start == text.endIndex || text.utf8[start] < 0x80
            let suffixBoundarySafe =
                followingUTF8Count == 0
                || (end > text.startIndex
                    && text.utf8[text.utf8.index(before: end)] < 0x80
                    && text.utf8[text.utf8.index(before: end)] != 0x0D)
            if (prefixBoundarySafe || text.hasPrefix(expectedText))
                && (suffixBoundarySafe || text.hasSuffix(followingText))
            {
                guard start <= end else { return nil }
                let typedSlice = text[start..<end]
                guard selectedRange.location == expectedUTF16Count + typedSlice.utf16.count else {
                    return nil
                }
                return String(typedSlice)
            }
        }
        return fallbackTypedAfterSpace(in: text, selectedLocation: selectedRange.location)
    }

    // MARK: - Fast UTF-8 Matching
    private func matchesUTF8PrefixAndSuffix(in text: String, textUTF8Count: Int) -> Bool {
        let matched = text.utf8.withContiguousStorageIfAvailable { tBuf -> Bool in
            guard let tBase = tBuf.baseAddress else { return false }
            if expectedUTF8Count > 0 {
                let prefixMatch = expectedText.utf8.withContiguousStorageIfAvailable { pBuf in
                    guard let pBase = pBuf.baseAddress else { return false }
                    return memcmp(tBase, pBase, expectedUTF8Count) == 0
                }
                guard prefixMatch == true else { return false }
            }
            if followingUTF8Count > 0 {
                let suffixOffset = textUTF8Count - followingUTF8Count
                let suffixMatch = followingText.utf8.withContiguousStorageIfAvailable { sBuf in
                    guard let sBase = sBuf.baseAddress else { return false }
                    return memcmp(tBase.advanced(by: suffixOffset), sBase, followingUTF8Count) == 0
                }
                guard suffixMatch == true else { return false }
            }
            return true
        }
        return matched ?? false
    }

    private func fallbackTypedAfterSpace(in text: String, selectedLocation: Int) -> String? {
        guard text.hasPrefix(expectedText), text.hasSuffix(followingText) else { return nil }
        let typed = text.dropFirst(expectedText.count).dropLast(followingText.count)
        let cursor = expectedUTF16Count + typed.utf16.count
        guard selectedLocation == cursor else { return nil }
        return String(typed)
    }
}
