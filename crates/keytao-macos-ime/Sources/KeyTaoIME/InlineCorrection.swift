import Foundation

enum InlineCorrection {
    private static let placeholderScalar = "\u{200B}"

    struct DiffSegments: Equatable {
        let prefix: String
        let wrong: String
        let fixed: String
        let suffix: String
        let isWholeWord: Bool
    }

    static func diff(replace: String, text: String) -> DiffSegments {
        let hasCjk = replace.unicodeScalars.contains(where: isCjkScalar)
            || text.unicodeScalars.contains(where: isCjkScalar)
        guard hasCjk else {
            return DiffSegments(prefix: "", wrong: replace, fixed: text, suffix: "", isWholeWord: true)
        }
        let a = Array(replace)
        let b = Array(text)
        var prefixCount = 0
        while prefixCount < a.count && prefixCount < b.count && a[prefixCount] == b[prefixCount] {
            prefixCount += 1
        }
        var suffixCount = 0
        while suffixCount < a.count - prefixCount
            && suffixCount < b.count - prefixCount
            && a[a.count - 1 - suffixCount] == b[b.count - 1 - suffixCount]
        {
            suffixCount += 1
        }
        let wrong = String(a[prefixCount..<(a.count - suffixCount)])
        let fixed = String(b[prefixCount..<(b.count - suffixCount)])
        guard !wrong.isEmpty, !fixed.isEmpty else {
            return DiffSegments(prefix: "", wrong: replace, fixed: text, suffix: "", isWholeWord: true)
        }
        return DiffSegments(
            prefix: String(a[0..<prefixCount]),
            wrong: wrong,
            fixed: fixed,
            suffix: String(a[(a.count - suffixCount)...]),
            isWholeWord: false
        )
    }

    static func estimatedAdvance(of text: String, lineHeight: CGFloat) -> CGFloat {
        let base = max(12, min(lineHeight, 36))
        var total: CGFloat = 0
        for scalar in text.unicodeScalars {
            total += isCjkScalar(scalar) ? base * 0.90 : base * 0.52
        }
        return total
    }

    private static func isCjkScalar(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2FA1F,
             0x3000...0x303F, 0xFF00...0xFFEF:
            return true
        default:
            return false
        }
    }

    static func range(before selection: NSRange, length: Int) -> NSRange? {
        guard selection.location != NSNotFound, selection.length == 0,
              length > 0, selection.location >= length else { return nil }
        return NSRange(location: selection.location - length, length: length)
    }

    static func atomicRange(before marked: NSRange, length: Int) -> (verify: NSRange, replace: NSRange)? {
        guard marked.location != NSNotFound, length > 0, marked.location >= length else { return nil }
        let start = marked.location - length
        return (
            verify: NSRange(location: start, length: length),
            replace: NSRange(location: start, length: length + marked.length)
        )
    }

    static func matches(actual: String?, expected: String?) -> Bool {
        guard let actual, let expected else { return true }
        let cleaned = actual.replacingOccurrences(of: placeholderScalar, with: "")
        guard !cleaned.isEmpty else { return true }
        return cleaned.utf16.elementsEqual(expected.utf16)
    }

    static func resolveReplacement(
        verifyRange: NSRange,
        replaceRange: NSRange,
        expected: String?,
        read: (NSRange) -> String?
    ) -> NSRange? {
        let actual = read(verifyRange)
        if matches(actual: actual, expected: expected) {
            return replaceRange
        }
        if let actual, actual.contains(placeholderScalar), verifyRange.location >= 1 {
            let shiftedVerify = NSRange(location: verifyRange.location - 1, length: verifyRange.length)
            if matches(actual: read(shiftedVerify), expected: expected) {
                return NSRange(location: replaceRange.location - 1, length: replaceRange.length + 1)
            }
        }
        return nil
    }
}
