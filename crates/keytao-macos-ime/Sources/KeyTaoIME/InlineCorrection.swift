import Foundation

enum InlineCorrection {
    static func range(before selection: NSRange, length: Int) -> NSRange? {
        guard selection.location != NSNotFound, selection.length == 0,
              length > 0, selection.location >= length else { return nil }
        return NSRange(location: selection.location - length, length: length)
    }

    static func matches(actual: String?, expected: String?) -> Bool {
        guard let actual, let expected else { return true }
        return actual.utf16.elementsEqual(expected.utf16)
    }
}
