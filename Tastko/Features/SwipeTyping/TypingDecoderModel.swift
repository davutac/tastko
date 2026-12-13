// Ported from Hex (github.com/anomalyco/hex, revision 9338afc,
// ios/HEXShared/FullKeyboard/TypingDecoder.swift). MIT license: see
// Resources/TypingModel/LICENSE-hex.txt and SOURCE-hex.md.

import CoreGraphics
import Darwin
import Foundation

// MARK: - TypingDecoderModel
/// A language's word list and bigram language model (`Resources/TypingModel/<code>.hextm`, HXTM
/// v3 as Hex's `build-typing-model.py` writes it), memory-mapped read-only. Mapped pages are clean
/// and file-backed, so the system can drop them under pressure.
nonisolated final class TypingDecoderModel: @unchecked Sendable {
    let wordCount: Int
    let bigramCount: Int
    let byteCount: Int
    /// The language it was built for ("en", "es").
    let language: String
    /// Letter codes (1…) by character, each letter's character, and its unaccented letter's code.
    let codes: [Character: UInt8]
    let characters: [Character]
    let baseCodes: [UInt8]
    let apostropheCode: UInt8?
    let asciiCodes: [UInt8]
    private let characterUTF8: [[UInt8]]
    private let base: UnsafeRawPointer
    private let offsetsPtr: UnsafePointer<UInt32>
    private let unigramPtr: UnsafePointer<UInt8>
    private let pairRowsPtr: UnsafePointer<UInt32>
    private let pairWordsPtr: UnsafePointer<UInt32>
    private let pairCostsPtr: UnsafePointer<UInt8>
    private let blobPtr: UnsafePointer<UInt8>

    // MARK: - Loading
    init?(url: URL) {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_size >= 28 else { return nil }
        let size = Int(info.st_size)
        guard let mapped = mmap(nil, size, PROT_READ, MAP_PRIVATE, fd, 0), mapped != MAP_FAILED
        else { return nil }
        let base = UnsafeRawPointer(mapped)
        func u32(_ at: Int) -> Int { Int(base.loadUnaligned(fromByteOffset: at, as: UInt32.self)) }
        let magic = base.loadUnaligned(as: UInt32.self)
        guard magic == 0x4D54_5848, u32(4) == 3 else {
            munmap(mapped, size)
            return nil
        }  // "HXTM" v3
        let words = u32(8)
        let bigrams = u32(12)
        let blob = u32(16)
        let letters = u32(20)
        guard letters < 255, 28 + 8 * letters <= size else {
            munmap(mapped, size)
            return nil
        }
        let languageBytes = (0..<4).map { base.load(fromByteOffset: 24 + $0, as: UInt8.self) }
            .filter { $0 != 0 }
        var codes: [Character: UInt8] = [:]
        var characters = [Character](repeating: " ", count: letters + 1)
        var baseCodes = [UInt8](repeating: 0, count: letters + 1)
        var asciiCodes = [UInt8](repeating: 0, count: 128)
        var characterUTF8 = [[UInt8]](repeating: [], count: letters + 1)
        for i in 0..<letters {
            let at = 28 + 8 * i
            guard let scalar = Unicode.Scalar(u32(at)) else {
                munmap(mapped, size)
                return nil
            }
            let code = Int(base.load(fromByteOffset: at + 4, as: UInt8.self))
            let baseCode = base.load(fromByteOffset: at + 5, as: UInt8.self)
            guard code >= 1, code <= letters, baseCode >= 1, Int(baseCode) <= letters else {
                munmap(mapped, size)
                return nil
            }
            let character = Character(scalar)
            codes[character] = UInt8(code)
            characters[code] = character
            baseCodes[code] = baseCode
            if scalar.value < 128 {
                asciiCodes[Int(scalar.value)] = UInt8(code)
            }
            characterUTF8[code] = Array(String(scalar).utf8)
        }
        let offsetsAt = 28 + 8 * letters
        let unigramAt = offsetsAt + 4 * (words + 1)
        var rowsAt = unigramAt + words
        rowsAt += (4 - rowsAt % 4) % 4
        let pairWordsAt = rowsAt + 4 * (words + 1)
        let pairCostsAt = pairWordsAt + 4 * bigrams
        let blobAt = pairCostsAt + bigrams
        guard blobAt + blob == size else {
            munmap(mapped, size)
            return nil
        }
        self.base = base
        self.byteCount = size
        self.language = String(decoding: languageBytes, as: UTF8.self)
        self.codes = codes
        self.characters = characters
        self.baseCodes = baseCodes
        self.apostropheCode = codes["'"]
        self.asciiCodes = asciiCodes
        self.characterUTF8 = characterUTF8
        self.wordCount = words
        self.bigramCount = bigrams
        self.offsetsPtr = base.advanced(by: offsetsAt).assumingMemoryBound(to: UInt32.self)
        self.unigramPtr = base.advanced(by: unigramAt).assumingMemoryBound(to: UInt8.self)
        self.pairRowsPtr = base.advanced(by: rowsAt).assumingMemoryBound(to: UInt32.self)
        self.pairWordsPtr = base.advanced(by: pairWordsAt).assumingMemoryBound(to: UInt32.self)
        self.pairCostsPtr = base.advanced(by: pairCostsAt).assumingMemoryBound(to: UInt8.self)
        self.blobPtr = base.advanced(by: blobAt).assumingMemoryBound(to: UInt8.self)
    }

    deinit {
        munmap(UnsafeMutableRawPointer(mutating: base), byteCount)
    }

    // MARK: - Words
    @inline(__always) private func start(_ i: Int) -> Int {
        Int(offsetsPtr[i])
    }

    @inline(__always) func length(_ i: Int) -> Int { Int(offsetsPtr[i &+ 1]) &- Int(offsetsPtr[i]) }

    /// The word's byte at `depth`, or -1 past its end.
    @inline(__always) func byte(_ i: Int, _ depth: Int) -> Int {
        let s = Int(offsetsPtr[i])
        guard depth < Int(offsetsPtr[i &+ 1]) &- s else { return -1 }
        return Int(blobPtr[s &+ depth])
    }

    func word(_ i: Int) -> String {
        let s = Int(offsetsPtr[i])
        let e = Int(offsetsPtr[i &+ 1])
        var utf8: [UInt8] = []
        utf8.reserveCapacity((e &- s) &* 2)
        for pos in s..<e {
            let code = Int(blobPtr[pos])
            utf8.append(contentsOf: characterUTF8[code])
        }
        return String(decoding: utf8, as: UTF8.self)
    }

    /// The word's letter codes, read in place from the mapped file (Swipe typing reads
    /// thousands a swipe).
    @inline(__always) func withCodes<R>(_ i: Int, _ body: (UnsafeRawBufferPointer) -> R) -> R {
        let s = Int(offsetsPtr[i])
        return body(
            UnsafeRawBufferPointer(
                start: blobPtr.advanced(by: s),
                count: Int(offsetsPtr[i &+ 1]) &- s
            )
        )
    }

    @inline(__always) func withCodeBytes<R>(
        _ i: Int,
        _ body: (UnsafeBufferPointer<UInt8>) -> R
    ) -> R {
        let s = Int(offsetsPtr[i])
        return body(
            UnsafeBufferPointer(start: blobPtr.advanced(by: s), count: Int(offsetsPtr[i &+ 1]) &- s)
        )
    }

    /// The word's letter codes, or nil when it has a letter the model doesn't.
    func encode(_ word: String) -> [UInt8]? {
        var out: [UInt8] = []
        out.reserveCapacity(word.utf8.count)
        var isAllASCII = true
        for b in word.utf8 {
            if b < 128 {
                let code = asciiCodes[Int(b)]
                guard code != 0 else { return nil }
                out.append(code)
            }
            else {
                isAllASCII = false
                break
            }
        }
        if isAllASCII { return out }
        out.removeAll(keepingCapacity: true)
        for c in word {
            guard let code = codes[c] else { return nil }
            out.append(code)
        }
        return out
    }

    // MARK: - Costs
    /// Raw quantized unigram byte for fast bulk indexing.
    @inline(__always) func unigramByte(_ i: Int) -> UInt8 {
        unigramPtr[i]
    }

    /// -ln P(word), in nats.
    @inline(__always) func unigramCost(_ i: Int) -> Double {
        Double(unigramPtr[i]) * 0.125
    }

    /// Pre-fetched bigram row bounds for word `a`, reusable across many candidate lookups.
    @inline(__always) func bigramRow(for a: Int) -> (lo: Int, end: Int) {
        guard a >= 0, a < wordCount else { return (0, 0) }
        let lo = Int(pairRowsPtr[a])
        let end = Int(pairRowsPtr[a &+ 1])
        guard lo <= end, end <= bigramCount else { return (0, 0) }
        return (lo, end)
    }

    /// -ln P(b | a), in nats, searching a pre-fetched bigram row for `a`.
    @inline(__always) func bigramCost(inRow row: (lo: Int, end: Int), word b: Int) -> Double? {
        var lo = row.lo
        let end = row.end
        guard lo < end else { return nil }
        var hi = end
        let target = UInt32(b)
        while lo < hi {
            let mid = (lo &+ hi) &>> 1
            if pairWordsPtr[mid] < target {
                lo = mid &+ 1
            }
            else {
                hi = mid
            }
        }
        guard lo < end, pairWordsPtr[lo] == target else { return nil }
        return Double(pairCostsPtr[lo]) * 0.125
    }

    /// -ln P(b | a), in nats, when the pair is in the model.
    func bigramCost(_ a: Int, _ b: Int) -> Double? {
        bigramCost(inRow: bigramRow(for: a), word: b)
    }

    // MARK: - Lookup
    func index(of word: String) -> Int? {
        let utf8Count = word.utf8.count
        guard utf8Count > 0 else { return nil }
        if utf8Count <= 64 {
            var isAllASCII = true
            let asciiResult: Int? = withUnsafeTemporaryAllocation(
                of: UInt8.self,
                capacity: utf8Count
            ) {
                buf in
                var i = 0
                for b in word.utf8 {
                    if b < 128 {
                        let code = asciiCodes[Int(b)]
                        guard code != 0 else { return nil }
                        buf[i] = code
                        i &+= 1
                    }
                    else {
                        isAllASCII = false
                        return nil
                    }
                }
                return index(ofCodeBuffer: UnsafeBufferPointer(buf))
            }
            if isAllASCII { return asciiResult }
        }
        guard let bytes = encode(word) else { return nil }
        return index(ofCodes: bytes)
    }

    func index(ofCodes bytes: [UInt8]) -> Int? {
        bytes.withUnsafeBufferPointer { index(ofCodeBuffer: $0) }
    }

    private func index(ofCodeBuffer bytes: UnsafeBufferPointer<UInt8>) -> Int? {
        let targetCount = bytes.count
        let targetBase = bytes.baseAddress
        var lo = 0
        var hi = wordCount
        while lo < hi {
            let mid = (lo &+ hi) &>> 1
            let s = Int(offsetsPtr[mid])
            let len = Int(offsetsPtr[mid &+ 1]) &- s
            let minLen = min(len, targetCount)
            var cmp: Int32 = 0
            if minLen > 0, let targetBase {
                cmp = memcmp(blobPtr.advanced(by: s), targetBase, minLen)
            }
            if cmp == 0 {
                if len == targetCount { return mid }
                if len < targetCount {
                    lo = mid &+ 1
                }
                else {
                    hi = mid
                }
            }
            else if cmp < 0 {
                lo = mid &+ 1
            }
            else {
                hi = mid
            }
        }
        return nil
    }
}

// MARK: - TypingDecoderWords
/// A word list sorted by letter codes, searchable letter by letter: the model's, or yours.
nonisolated protocol TypingDecoderWords {
    var wordCount: Int { get }
    func length(_ i: Int) -> Int
    /// The word's letter code at `depth`, or -1 past its end.
    func byte(_ i: Int, _ depth: Int) -> Int
}

// MARK: - Prefix Search
nonisolated extension TypingDecoderWords {
    /// The words in `lo..<hi` (which share their first `depth` codes) whose next code is `byte`.
    func narrow(_ lo: Int, _ hi: Int, depth: Int, byte target: Int) -> (Int, Int) {
        var a = lo
        var b = hi
        while a < b {
            let mid = (a + b) / 2
            if byte(mid, depth) < target {
                a = mid + 1
            }
            else {
                b = mid
            }
        }
        var c = a
        var d = hi
        while c < d {
            let mid = (c + d) / 2
            if byte(mid, depth) <= target {
                c = mid + 1
            }
            else {
                d = mid
            }
        }
        return (a, c)
    }
}

nonisolated extension TypingDecoderModel: TypingDecoderWords {}
