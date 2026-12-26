import Foundation

/// Captures A1 references outside strings. The same walk powers the dependency graph,
/// normalized copy patterns and Excel-style fill of mixed and absolute references.
public enum FormulaRefs {
    private static let tokens = try! NSRegularExpression(
        pattern:
            #""(?:[^"]|"")*"|\[(?:[^\[\]]|\[[^\]]*\])*\]|(?<![\p{L}\p{N}_.])((?:'(?:[^']|'')+'|[\p{L}_\\][\p{L}\p{N}_.\\]*)!)?(\$?[A-Za-z]{1,3}\$?[1-9][0-9]{0,6})(?::(\$?[A-Za-z]{1,3}\$?[1-9][0-9]{0,6}))?(?![\p{L}\p{N}_.(])"#
    )
    private static let names = try! NSRegularExpression(pattern: #"[\p{L}_\\][\p{L}\p{N}_.\\]*"#)
    private static let external = try! NSRegularExpression(pattern: #"\[[^\]]+\][^!"+*/^&=<>(),]*!"#)
    private static let strings = try! NSRegularExpression(pattern: #""(?:[^"]|"")*""#)
    public static func operatorsOnly(_ f: String) -> String {
        guard f.contains("\"") else { return f }
        return strings.stringByReplacingMatches(
            in: f, range: NSRange(location: 0, length: f.utf16.count), withTemplate: "")
    }
    public static func linked(_ f: String) -> Bool {
        guard f.contains("[") else { return false }
        let code = operatorsOnly(f)
        return external.firstMatch(in: code, range: NSRange(location: 0, length: code.utf16.count)) != nil
    }
    private static func matches(_ formula: String) -> [NSTextCheckingResult] {
        tokens.matches(in: formula, range: NSRange(location: 0, length: formula.utf16.count))
    }
    private static func part(_ m: NSTextCheckingResult, _ n: Int, _ s: NSString) -> String {
        m.range(at: n).location == NSNotFound ? "" : s.substring(with: m.range(at: n))
    }
    public static func blocks(_ formula: String, on sheet: String, in book: Workbook) -> [Block] {
        let s = formula as NSString
        let results = matches(formula)
        var ranges = [Block]()
        for result in results where result.range(at: 2).location != NSNotFound {
            let r = result.range
            if r.location > 0 && s.character(at: r.location - 1) == 93 { continue }
            if let range = book.block(s.substring(with: r), sheet: sheet) { ranges.append(range) }
        }
        if !book.names.isEmpty {
            let rest = NSMutableString(string: formula)
            for result in results.reversed() { rest.replaceCharacters(in: result.range, with: " ") }
            for m in names.matches(in: rest as String, range: NSRange(location: 0, length: rest.length)) {
                let key = rest.substring(with: m.range).uppercased()
                if let range = book.names[sheet.uppercased() + "!" + key] ?? book.names[key] { ranges.append(range) }
            }
        }
        return ranges
    }

    private static func transform(_ f: String, origin: Address, destination: Address?) -> String {
        let str = f as NSString
        var result = ""
        var cursor = 0
        func translate(_ a: String) -> String {
            guard let addr = Address(a) else { return a }
            let x = a.hasPrefix("$")
            let y = a.dropFirst().contains("$")
            if let dest = destination {
                let other = addr.offset(y ? 0 : dest.row - origin.row, x ? 0 : dest.col - origin.col)
                guard other.valid else { return "#REF!" }
                return (x ? "$" : "") + Address.letters(other.col) + (y ? "$" : "") + String(other.row)
            }
            let row = y ? "\(addr.row)" : "[\(addr.row-origin.row)]"
            let col = x ? "\(addr.col)" : "[\(addr.col-origin.col)]"
            return "R\(row)C\(col)"
        }
        func syntax(_ r: NSRange) -> String {
            let text = str.substring(with: r)
            return destination == nil ? text.uppercased().replacingOccurrences(of: " ", with: "") : text
        }
        for m in matches(f) {
            result += syntax(.init(location: cursor, length: m.range.location - cursor))
            cursor = NSMaxRange(m.range)
            guard m.range(at: 2).location != NSNotFound else {
                result += str.substring(with: m.range)
                continue
            }
            let end = part(m, 3, str)
            let qualifier = part(m, 1, str)
            result += (destination == nil ? qualifier.uppercased() : qualifier) + translate(part(m, 2, str))
            if !end.isEmpty { result += ":" + translate(end) }
        }
        result += syntax(.init(location: cursor, length: str.length - cursor))
        return result
    }
    public static func shifted(_ f: String, from: Address, to: Address) -> String {
        transform(f, origin: from, destination: to)
    }
    public static func pattern(_ f: String, at: Address) -> String {
        transform(f, origin: at, destination: nil)
    }

    /// Never let raw model text become a formula. For fill and repairs allow only
    /// a restricted set of ordinary worksheet functions copied from the same file.
    public static func allowed(_ f: String) -> Bool {
        guard f.hasPrefix("="), f.utf8.count < 8193,
            !f.contains("["), !f.contains("]"), !f.contains("|"), !f.contains("#"),
            !f.contains("{"), !f.contains("}"), !f.contains(";"), !f.contains("@"),
            !f.contains("\n"), !f.contains("\r")
        else { return false }
        let rest = NSMutableString(string: f)
        for m in matches(f).reversed() {
            if m.range(at: 2).location != NSNotFound, Address(part(m, 2, f as NSString)) == nil { return false }
            rest.replaceCharacters(in: m.range, with: "0")
        }
        let s = rest as String
        for m in names.matches(in: s, range: NSRange(location: 0, length: rest.length)) {
            let fn = rest.substring(with: m.range).uppercased()
            let tail = rest.substring(from: NSMaxRange(m.range)).trimmingCharacters(in: .whitespaces)
            if fn == "TRUE" || fn == "FALSE" { continue }
            if !tail.hasPrefix("(") || !FormulaEngine.functions.contains(fn) { return false }
        }
        return !s.contains("!") && !s.contains("'") && !s.contains("\"") && !s.contains("\\")
    }
}

public struct DependencyGraph: Sendable {
    public private(set) var inputs = [Ref: [Ref]]()
    public private(set) var outputs = [Ref: [Ref]]()
    public private(set) var truncated = Set<Ref>()
    public private(set) var cycles = Set<Ref>()
    // A lookup table can be reused thousands of times. Keep its reverse
    // references in one buffer and separate formula edges from literal data
    // once, so cycle detection and every following scenario skip raw inputs.
    private(set) var formulaInputs = [Ref: [Ref]]()
    private struct RangeMembers {
        let refs: [Ref]
        let formulaRefs: [Ref]
        var owners = [Ref]()
    }
    public init(_ book: Workbook) {
        var budget = 1_500_000
        var rangeBudget = 120_000
        var shared = [Block: RangeMembers]()
        for sheet in book.order {
            let cells = book.sheets[sheet]!.cells
            for addr in cells.keys.sorted() {
                guard let f = cells[addr]?.formula else { continue }
                let ref = Ref(sheet, addr)
                if budget <= 0 {
                    truncated.insert(ref)
                    continue
                }
                let blocks = FormulaRefs.blocks(f, on: sheet, in: book)
                var seen = Set<Ref>()
                var list = [Ref]()
                var formulas = [Ref]()
                for (i, block) in blocks.enumerated() {
                    guard block.count <= min(20000, budget) else {
                        truncated.insert(ref)
                        continue
                    }
                    budget -= block.count
                    if block.count >= 24, blocks.count <= 16,
                        !blocks.indices.contains(where: { $0 != i && block.intersects(blocks[$0]) })
                    {
                        if shared[block] == nil, rangeBudget >= block.count, let refs = try? block.refs() {
                            shared[block] = RangeMembers(
                                refs: refs, formulaRefs: refs.filter { book[$0].formula != nil })
                            rangeBudget -= block.count
                        }
                        if shared[block] != nil {
                            shared[block]!.owners.append(ref)
                            let group = shared[block]!
                            if list.isEmpty { list = group.refs } else { list += group.refs }
                            if formulas.isEmpty { formulas = group.formulaRefs } else { formulas += group.formulaRefs }
                            continue
                        }
                    }
                    let members = block.count == 1 ? [block.first] : (try? block.refs()) ?? []
                    for child in members where blocks.count == 1 || seen.insert(child).inserted {
                        list.append(child)
                        outputs[child, default: []].append(ref)
                        if book[child].formula != nil { formulas.append(child) }
                    }
                }
                inputs[ref] = list
                formulaInputs[ref] = formulas
            }
        }
        for block in shared.keys.sorted(by: { ($0.first, $0.last) < ($1.first, $1.last) }) {
            let group = shared[block]!
            for ref in group.refs {
                if outputs[ref] == nil {
                    outputs[ref] = group.owners
                } else {
                    outputs[ref]!.append(contentsOf: group.owners)
                }
            }
        }
        identifyCycles()
    }

    // Kosaraju's two passes find every member of overlapping cycles. Both
    // traversals use a heap stack even on long vertical forecast schedules.
    private mutating func identifyCycles() {
        var seen = Set<Ref>()
        var finished = [Ref]()
        for root in formulaInputs.keys where seen.insert(root).inserted {
            var stack: [(Ref, Int)] = [(root, 0)]
            while let (node, i) = stack.last {
                guard let edges = formulaInputs[node], i < edges.count else {
                    finished.append(node)
                    stack.removeLast()
                    continue
                }
                stack[stack.count - 1].1 += 1
                let child = edges[i]
                if seen.insert(child).inserted { stack.append((child, 0)) }
            }
        }
        seen.removeAll(keepingCapacity: true)
        for root in finished.reversed() where seen.insert(root).inserted {
            var members = [root]
            var i = 0
            while i < members.count {
                let node = members[i]
                for parent in outputs[node] ?? [] where seen.insert(parent).inserted {
                    members.append(parent)
                }
                i += 1
            }
            if members.count > 1 || formulaInputs[root]?.contains(root) == true { cycles.formUnion(members) }
        }
    }
    public func walk(from start: [Ref], downstream: Bool, limit: Int = 10000) -> [Ref] {
        var seen = Set(start)
        var queue = start
        var cursor = 0
        while cursor < queue.count, queue.count - start.count < limit {
            let next = downstream ? outputs[queue[cursor]] : inputs[queue[cursor]]
            for ref in (next ?? []).sorted() where seen.insert(ref).inserted {
                queue.append(ref)
                if queue.count - start.count >= limit { break }
            }
            cursor += 1
        }
        return Array(queue.dropFirst(start.count))
    }
}
