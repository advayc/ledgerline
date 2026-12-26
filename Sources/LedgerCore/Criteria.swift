import Foundation

/// A checked subset of Excel's criteria syntax. Unsupported or ambiguous
/// conversions are left to Excel instead of counted as a failed match.
struct ExcelCriterion {
    let op: String
    let operand: Scalar

    init?(_ raw: Scalar) {
        switch raw {
        case .number, .bool:
            op = "="
            operand = raw
        case .text(let text):
            guard text.utf16.count <= 255 else { return nil }
            let symbol = ["<>", "<=", ">=", "=", "<", ">"].first(where: { text.hasPrefix($0) }) ?? ""
            op = symbol.isEmpty ? "=" : symbol
            let remainder = String(text.dropFirst(symbol.count))
            guard !remainder.contains(where: { "*?~".contains($0) }) else { return nil }
            if let n = Double(remainder), n.isFinite {
                operand = .number(n)
            } else if remainder.last == "%", let n = Double(remainder.dropLast()), n.isFinite {
                operand = .number(n / 100)
            } else if ["true", "false"].contains(remainder.lowercased()) {
                operand = .bool(remainder.lowercased() == "true")
            } else {
                guard op == "=" || op == "<>" else { return nil }
                operand = .text(remainder)
            }
        default: return nil
        }
    }

    func matches(_ raw: Scalar) -> Bool? {
        let order: ComparisonResult
        switch (raw, operand) {
        case (.number(let a), .number(let b)):
            order = a == b ? .orderedSame : a < b ? .orderedAscending : .orderedDescending
        case (.text(let a), .text(let b)):
            order = a.caseInsensitiveCompare(b)
        case (.bool(let a), .bool(let b)):
            guard op == "=" || op == "<>" else { return nil }
            return (a == b) == (op == "=")
        case (.blank, .text(let b)):
            return (b.isEmpty) == (op == "=")
        case (.blank, .number(let b)):
            guard b != 0 else { return nil }
            if op == "<>" { return true }
            if op == "=" { return false }
            // A bound whose zero-comparison would include a blank is
            // ambiguous across COUNTIF and COUNTIFS.
            if (op.hasPrefix("<") && b > 0) || (op.hasPrefix(">") && b < 0) { return nil }
            return false
        case (.text(let a), .number):
            guard Double(a) == nil, !a.isEmpty else { return nil }
            return op == "<>"
        case (.number, .text), (.bool, .text), (.number, .bool), (.text, .bool):
            return op == "<>"
        default: return nil
        }
        switch op {
        case "=": return order == .orderedSame
        case "<>": return order != .orderedSame
        case "<": return order == .orderedAscending
        case ">": return order == .orderedDescending
        case "<=": return order != .orderedDescending
        case ">=": return order != .orderedAscending
        default: return nil
        }
    }
}
