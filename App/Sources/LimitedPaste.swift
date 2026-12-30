import Foundation

extension String {
    func limitedPaste(maxBytes: Int) -> String {
        guard utf8.count > maxBytes else { return self }
        var end = utf8.index(startIndex, offsetBy: maxBytes)
        while end.samePosition(in: unicodeScalars) == nil { end = utf8.index(before: end) }
        if let boundary = String.Index(end, within: self) { return String(self[..<boundary]) }
        // Remove the incomplete grapheme once, even for a long combining sequence.
        return String(String(decoding: utf8[..<end], as: UTF8.self).dropLast())
    }
}
