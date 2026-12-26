import Foundation

/// Handle the English rate phrases that on-device dictation may return as
/// words. Only replace phrases immediately followed by an explicit rate unit.
enum SpokenNumbers {
    private static let ones = [
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven",
        "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen",
    ]
    private static let tens = ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
    private static let small = Dictionary(uniqueKeysWithValues: ones.enumerated().map { ($0.element, $0.offset) })
    private static let decades = Dictionary(
        uniqueKeysWithValues: tens.enumerated().map { ($0.element, ($0.offset + 2) * 10) })
    private static let detector: NSRegularExpression = {
        let words = (ones + tens + ["hundred", "point", "half", "quarter"]).joined(separator: "|")
        let pattern =
            "\\b((?:(?:" + words
            + ")(?:[ -]+(?:(?:and(?: a)?|a)\\s+)?){0,1}){1,9})\\s+(?=(?:per ?cent(?:age)?(?: points?)?|basis points?|bps?)\\b)"
        return try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }()
    static func normalize(_ text: String) -> String {
        let original = text as NSString
        let copy = NSMutableString(string: text)
        for m in detector.matches(in: text, range: NSRange(location: 0, length: original.length)).reversed() {
            var words = original.substring(with: m.range(at: 1)).lowercased().split(whereSeparator: {
                $0 == " " || $0 == "-"
            }).map(String.init)
            if words.last == "a", words.count > 1 { words.removeLast() }
            var decimalPart = ""
            if let dot = words.firstIndex(of: "point") {
                let tail = words.dropFirst(dot + 1)
                if tail.isEmpty || !tail.allSatisfy({ (small[$0] ?? 99) < 10 }) { continue }
                decimalPart = "." + tail.map { String(small[$0]!) }.joined()
                words = Array(words.prefix(dot))
            } else if words.last == "half" || words.last == "quarter" {
                decimalPart = words.removeLast() == "half" ? ".5" : ".25"
                if words.last == "a" { words.removeLast() }
                if words.last == "and" { words.removeLast() }
            }
            var whole = 0
            if words.count >= 2, words[1] == "hundred", let n = small[words[0]], (1...9).contains(n) {
                whole = n * 100
                words.removeFirst(2)
                if words.first == "and" { words.removeFirst() }
            }
            if let first = words.first, let n = decades[first] {
                whole += n
                words.removeFirst()
                if let next = words.first, (small[next] ?? 10) > 9 { continue }
            }
            if let first = words.first, let n = small[first] {
                whole += n
                words.removeFirst()
            }
            guard words.isEmpty else { continue }
            copy.replaceCharacters(in: m.range(at: 1), with: String(whole) + decimalPart)
        }
        return copy as String
    }
}
