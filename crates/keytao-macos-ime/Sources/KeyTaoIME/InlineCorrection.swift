import Foundation

enum InlineCorrection {
    private static let placeholderScalar = "\u{200B}"

    static func range(before selection: NSRange, length: Int) -> NSRange? {
        guard selection.location != NSNotFound, selection.length == 0,
              length > 0, selection.location >= length else { return nil }
        return NSRange(location: selection.location - length, length: length)
    }

    /// Computes both the verification range (preceding committed text) and the
    /// atomic replacement range (preceding text plus active placeholder marked
    /// text) so IMKit can replace both in a single `insertText` IPC call without
    /// racing an asynchronous `setMarkedText("")` clear in Chromium/Electron.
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
        // Clients such as Chromium/Electron may return an empty attributed
        // substring when surrounding text is unavailable; treat that as
        // unverifiable rather than a text mismatch.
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
        // If a client still counts our zero-width placeholder inside the range,
        // probe one UTF-16 code unit earlier and include it in the replacement.
        if let actual, actual.contains(placeholderScalar), verifyRange.location >= 1 {
            let shiftedVerify = NSRange(location: verifyRange.location - 1, length: verifyRange.length)
            if matches(actual: read(shiftedVerify), expected: expected) {
                return NSRange(location: replaceRange.location - 1, length: replaceRange.length + 1)
            }
        }
        return nil
    }
}
