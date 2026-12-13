import Darwin

// MARK: - SwipeAlternatives
/// A swiped word just inserted, and its other readings that the suggestion strip offers in its
/// place. Only a field Accessibility can read gets them: replacing the word deletes it first.
struct SwipeAlternatives {
    let before: PredictionContext
    let inserted: SwipedWordParts
    /// The other readings, best first.
    let readings: [String]
    /// The field text up to the cursor once the word lands.
    let expectedText: String
    /// The text after the cursor, which the word must not change.
    let followingText: String
    private let fullExpectedText: String
    private let fullExpectedUTF8Count: Int
    private let expectedSelectionRange: AccessibilityTextRange
    var awaitingInsertion = true

    // MARK: - Inserted Word
    /// `inserted`, put in at `context`'s cursor after deleting `deletedCount` characters.
    init?(
        inserted: SwipedWordParts,
        readings: [String],
        deletedCount: Int = 0,
        context: PredictionContext
    ) {
        guard context.source == .accessibility, !readings.isEmpty,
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
        self.inserted = inserted
        self.readings = readings
        let prefixSlice = text[..<cursor].dropLast(deletedCount)
        let suffixSlice = text[cursor...]
        var expected = String()
        expected.reserveCapacity(prefixSlice.utf8.count + inserted.text.utf8.count)
        expected.append(contentsOf: prefixSlice)
        expected.append(inserted.text)
        expectedText = expected
        followingText = String(suffixSlice)
        var full = String()
        full.reserveCapacity(expected.utf8.count + suffixSlice.utf8.count)
        full.append(expected)
        full.append(contentsOf: suffixSlice)
        fullExpectedText = full
        fullExpectedUTF8Count = full.utf8.count
        expectedSelectionRange = AccessibilityTextRange(
            location: expected.utf16.count,
            length: 0
        )
    }

    // MARK: - Field Comparison
    /// Whether the field shows the word where it went in, with the cursor right after it.
    func isShown(in context: PredictionContext) -> Bool {
        guard context.source == .accessibility,
            context.value.selectedRange == expectedSelectionRange,
            context.target.hasSameFocus(as: before.target),
            let text = context.value.text
        else { return false }
        if text.utf8.count == fullExpectedUTF8Count {
            let fastMatch = text.utf8.withContiguousStorageIfAvailable { tBuf in
                fullExpectedText.utf8.withContiguousStorageIfAvailable { eBuf in
                    guard let tBase = tBuf.baseAddress, let eBase = eBuf.baseAddress else {
                        return eBuf.isEmpty && tBuf.isEmpty
                    }
                    return memcmp(tBase, eBase, tBuf.count) == 0
                }
            }
            if fastMatch == true { return true }
        }
        return text == fullExpectedText
    }

    // MARK: - Replacement
    /// Puts `reading` in the word's place, with the same spaces around it.
    func replacement(with reading: String) -> PredictionInsertion {
        PredictionInsertion(
            text: inserted.replacingWord(with: reading).text,
            deleteBackwardCount: inserted.text.count
        )
    }

    /// The alternatives once `reading` replaced the word at `context`: the word it replaced
    /// comes first among them, so a second click can go back.
    func swapped(to reading: String, at context: PredictionContext) -> Self? {
        Self(
            inserted: inserted.replacingWord(with: reading),
            readings: [inserted.word] + readings.filter { $0 != reading },
            deletedCount: inserted.text.count,
            context: context
        )
    }
}
