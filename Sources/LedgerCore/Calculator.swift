import Foundation

/// Parse formulas once per open snapshot. A sensitivity sweep, input preview
/// or goal seek changes numbers only, so those requests may share the syntax
/// trees and evaluation order. No calculated value is shared across scenarios.
struct PreparedFormulas: Sendable {
    fileprivate struct Formula: Sendable {
        let expression: Expr?
        let dependencies: [Ref]
    }
    fileprivate var formulas = [Ref: Formula]()
    init(book: Workbook, graph: DependencyGraph) {
        guard graph.inputs.count <= 32_000 else { return }
        var allowedBytes = 1_500_000
        for ref in graph.inputs.keys.sorted() where !graph.truncated.contains(ref) {
            guard let source = book[ref].formula else { continue }
            allowedBytes -= source.utf8.count
            if allowedBytes < 0 { break }
            var parser = try? Parser(source, sheet: ref.sheet, book: book)
            let syntax = try? parser?.parse()
            let links = graph.formulaInputs[ref] ?? []
            formulas[ref] = Formula(expression: syntax, dependencies: links)
        }
    }
}

/// A conservative engine for instantaneous what-if previews. Unsupported expressions,
/// external links, volatile lookups and structured references must recalculate in Excel.
/// No cached value may stand in for an unsupported expression in a new scenario.
public final class FormulaEngine {
    public static let functions: Set<String> = [
        "SUM", "MIN", "MAX", "AVERAGE", "COUNT", "PRODUCT", "SUMPRODUCT", "ABS", "ROUND", "ROUNDUP", "ROUNDDOWN",
        "IF", "IFERROR", "AND", "OR", "NOT", "POWER", "SQRT", "NPV", "PV", "PMT", "IRR", "SIGN", "INT", "MEDIAN",
        "ISNUMBER", "ISBLANK", "SUMSQ", "EXP", "LN", "VLOOKUP", "HLOOKUP", "INDEX", "MATCH", "XLOOKUP",
        "SUMIF", "SUMIFS", "COUNTIF", "COUNTIFS", "AVERAGEIF", "AVERAGEIFS",
        "DATE", "EDATE", "EOMONTH", "YEAR", "MONTH", "DAY", "DAYS",
        "XIRR", "XNPV", "FV", "NORM.S.DIST", "NORMSDIST", "IFNA", "ISERROR", "CHOOSE", "TRUE", "FALSE",
    ]
    private let book: Workbook
    private var memo: [Ref: Scalar] = [:]
    private var unavailable = Set<Ref>()
    private var evaluations = 0
    private let prepared: PreparedFormulas?
    public init(_ book: Workbook) {
        self.book = book
        prepared = nil
    }
    init(_ book: Workbook, prepared: PreparedFormulas) {
        self.book = book
        self.prepared = prepared
    }
    // A forecast can contain thousands of cells in a dependency chain. Schedule
    // those cells on a heap stack, leaving the thread stack for a single formula.
    public func value(_ ref: Ref) -> Scalar? {
        if let v = memo[ref] { return v }
        if unavailable.contains(ref) || !available(ref) { return nil }
        if book[ref].formula == nil { return book[ref].value }
        var pending: [(Ref, Expr?)] = [(ref, nil)]
        var visiting = Set<Ref>()
        while let (node, compiled) = pending.popLast() {
            if memo[node] != nil || unavailable.contains(node) { continue }
            if let expr = compiled {
                visiting.remove(node)
                do {
                    let x = try evaluate(expr, node.sheet, 0)
                    memo[node] = x == .blank ? .number(0) : x
                } catch CalcFault.excel(let error) { memo[node] = .error(error) } catch { unavailable.insert(node) }
                continue
            }
            if visiting.contains(node) { continue }
            guard let f = book[node].formula else { continue }
            guard evaluations < 3_000_000, pending.count < 120_000 else {
                unavailable.insert(node)
                continue
            }
            do {
                if let plan = prepared?.formulas[node] {
                    guard let expr = plan.expression else { throw CalcFault.unsupported }
                    visiting.insert(node)
                    pending.append((node, expr))
                    evaluations += 1 + plan.dependencies.count
                    for child in plan.dependencies
                    where memo[child] == nil && !visiting.contains(child) && !unavailable.contains(child) {
                        pending.append((child, nil))
                    }
                    continue
                }
                var parser = try Parser(f, sheet: node.sheet, book: book)
                let expr = try parser.parse()
                visiting.insert(node)
                pending.append((node, expr))
                evaluations += 1
                for range in FormulaRefs.blocks(f, on: node.sheet, in: book) {
                    guard let addresses = try? range.refs() else { continue }
                    guard evaluations + addresses.count <= 3_000_000 else { throw CalcFault.unsupported }
                    evaluations += addresses.count
                    for child in addresses
                    where memo[child] == nil && !visiting.contains(child) && !unavailable.contains(child)
                        && book[child].formula != nil
                    {
                        pending.append((child, nil))
                    }
                }
            } catch { unavailable.insert(node) }
        }
        return memo[ref]
    }
    private func available(_ ref: Ref) -> Bool {
        book.sheets[ref.sheet] != nil && (book.limit?.contains(ref) ?? true)
    }
    public func recalculated(clearUnknown: Bool = false) -> Workbook {
        var updated = book
        for name in book.order {
            for (addr, cell) in book.sheets[name]!.cells where cell.formula != nil {
                let ref = Ref(name, addr)
                if let new = value(ref) {
                    updated[ref].value = new
                } else if clearUnknown {
                    updated[ref].value = .blank
                }
            }
        }
        return updated
    }

    private func load(_ ref: Ref) throws -> Scalar {
        guard available(ref) else { throw CalcFault.unsupported }
        let cell = book[ref]
        guard let x = cell.formula == nil ? cell.value : memo[ref] else { throw CalcFault.unsupported }
        if case .error(let msg) = x { throw CalcFault.excel(msg) }
        return x
    }
    private func number(_ scalar: Scalar) throws -> Double {
        switch scalar {
        case .blank: return 0
        case .bool(let b): return b ? 1 : 0
        case .number(let n): return n
        case .text(let s):
            guard let x = Double(s), x.isFinite else { throw CalcFault.unsupported }
            return x
        case .error(let msg): throw CalcFault.excel(msg)
        }
    }
    private func checked(_ x: Double) throws -> Scalar {
        guard x.isFinite else { throw CalcFault.excel("#NUM!") }
        return .number(x)
    }
    // Keep matrix access lazy. An error somewhere else in a lookup table
    // must not flow through the selected result.
    private func matrix(_ arg: Expr, _ sheet: String) throws -> Block {
        guard case .reference(let b?) = arg else { throw CalcFault.unsupported }
        guard b.count <= 20_000, evaluations + b.count <= 3_000_000 else { throw CalcFault.unsupported }
        evaluations += b.count
        return b
    }

    private func lookup(_ fn: String, _ args: [Expr], _ sheet: String, _ depth: Int) throws -> Scalar {
        func value(_ i: Int) throws -> Scalar {
            guard args.indices.contains(i) else { throw CalcFault.unsupported }
            return try evaluate(args[i], sheet, depth + 1)
        }
        func numeric(_ i: Int, _ fallback: Double) throws -> Double {
            guard args.indices.contains(i) else { return fallback }
            return try number(value(i))
        }
        func offset(_ index: Double, _ size: Int) throws -> Int {
            guard index > 0, index.rounded() == index else { throw CalcFault.unsupported }
            guard index <= Double(size) else { throw CalcFault.excel("#REF!") }
            return Int(index) - 1
        }
        if fn == "INDEX" {
            guard (2...3).contains(args.count) else { throw CalcFault.unsupported }
            let block = try matrix(args[0], sheet)
            let h = block.last.address.row - block.first.address.row + 1
            let w = block.last.address.col - block.first.address.col + 1
            if h == 1 && args.count == 2 { return try load(block.first.offset(0, offset(numeric(1, 1), w))) }
            guard args.count == 3 || w == 1 else { throw CalcFault.unsupported }
            return try load(block.first.offset(offset(numeric(1, 1), h), offset(numeric(2, 1), w)))
        }

        guard args.count >= 2 else { throw CalcFault.unsupported }
        let needle = try value(0)
        let table = try matrix(args[1], sheet)
        let height = table.last.address.row - table.first.address.row + 1
        let width = table.last.address.col - table.first.address.col + 1
        let vertical: Bool
        let approximate: Bool
        var column = 0
        switch fn {
        case "VLOOKUP", "HLOOKUP":
            guard (3...4).contains(args.count) else { throw CalcFault.unsupported }
            vertical = fn == "VLOOKUP"
            column = try offset(numeric(2, 0), vertical ? width : height)
            approximate = try numeric(3, 1) != 0
        case "MATCH":
            guard (2...3).contains(args.count), height == 1 || width == 1 else { throw CalcFault.unsupported }
            let mode = try numeric(2, 1)
            guard mode == 0 || mode == 1 else { throw CalcFault.unsupported }
            vertical = width == 1
            approximate = mode == 1
        case "XLOOKUP":
            guard (3...6).contains(args.count), height == 1 || width == 1,
                try numeric(4, 0) == 0, try numeric(5, 1) == 1
            else { throw CalcFault.unsupported }
            vertical = width == 1
            approximate = false
        default: throw CalcFault.unsupported
        }
        if case .text(let term) = needle, fn != "XLOOKUP", term.contains(where: { "*?~".contains($0) }) {
            throw CalcFault.unsupported
        }
        // Excel's approximate search assumes sorted keys. Defer unfamiliar
        // collations, non-monotonic or mixed tables to Excel.
        var best: Int?
        var last: Scalar?
        for i in 0..<(vertical ? height : width) {
            let ref = table.first.offset(vertical ? i : 0, vertical ? 0 : i)
            let key = try load(ref)
            if key == .blank {
                if needle == .blank || needle == .number(0) || needle == .text("") { throw CalcFault.unsupported }
                continue
            }
            func compare(_ lhs: Scalar, _ rhs: Scalar) -> ComparisonResult? {
                switch (lhs, rhs) {
                case (.number(let a), .number(let b)):
                    return a == b ? .orderedSame : a < b ? .orderedAscending : .orderedDescending
                case (.text(let a), .text(let b)): return a.caseInsensitiveCompare(b)
                case (.bool(let a), .bool(let b)):
                    return a == b ? .orderedSame : a ? .orderedDescending : .orderedAscending
                default: return nil
                }
            }
            guard let order = compare(key, needle) else {
                if approximate { throw CalcFault.unsupported }
                continue
            }
            if approximate {
                if let last, compare(last, key) == .orderedDescending { throw CalcFault.unsupported }
                last = key
                if order != .orderedDescending { best = i }
            } else if order == .orderedSame {
                best = i
                break
            }
        }
        guard let i = best else {
            if fn == "XLOOKUP", args.count >= 4 { return try value(3) }
            throw CalcFault.excel("#N/A")
        }
        if fn == "MATCH" { return .number(Double(i + 1)) }
        if fn == "XLOOKUP" {
            let output = try matrix(args[2], sheet)
            guard output.count == table.count,
                output.last.address.row - output.first.address.row == height - 1
            else { throw CalcFault.unsupported }
            return try load(output.first.offset(vertical ? i : 0, vertical ? 0 : i))
        }
        return try load(table.first.offset(vertical ? i : column, vertical ? column : i))
    }

    private func dated(_ fn: String, _ args: [Expr], _ sheet: String, _ depth: Int) throws -> Scalar {
        let irr = fn == "XIRR"
        guard (irr ? (2...3) : (3...3)).contains(args.count) else { throw CalcFault.unsupported }
        func array(_ expr: Expr) throws -> [Double] {
            try matrix(expr, sheet).refs().map { ref in
                guard let n = try load(ref).number else { throw CalcFault.unsupported }
                return n
            }
        }
        let flows = try array(args[irr ? 0 : 1])
        let days = try array(args[irr ? 1 : 2]).map { $0.rounded(.towardZero) }
        guard let first = days.first, first > 0, days.count == flows.count,
            days.allSatisfy({ $0 >= first && $0 <= 2_958_465 })
        else { throw CalcFault.excel("#NUM!") }
        let years = days.map { ($0 - first) / 365 }
        func pv(_ rate: Double) -> (Double, Double) {
            var total = 0.0
            var slope = 0.0
            for (i, flow) in flows.enumerated() {
                let amount = flow / pow(1 + rate, years[i])
                total += amount
                slope -= years[i] * amount / (1 + rate)
            }
            return (total, slope)
        }
        if !irr {
            let rate = try number(evaluate(args[0], sheet, depth + 1))
            guard rate > -1 else { throw CalcFault.unsupported }
            return try checked(pv(rate).0)
        }
        guard flows.contains(where: { $0 < 0 }), flows.contains(where: { $0 > 0 }) else {
            throw CalcFault.excel("#NUM!")
        }
        var rate = args.count == 3 ? try number(evaluate(args[2], sheet, depth + 1)) : 0.1
        let tolerance = max(1e-9, flows.map(abs).reduce(0, +) * 1e-12)
        for _ in 0..<100 {
            guard rate.isFinite, rate > -1 else { break }
            let (value, derivative) = pv(rate)
            if abs(value) <= tolerance { return .number(rate) }
            guard derivative != 0, derivative.isFinite else { break }
            rate -= value / derivative
        }
        throw CalcFault.unsupported
    }

    private func aggregate(_ fn: String, _ args: [Expr], _ sheet: String, _ depth: Int) throws -> Scalar {
        let countOnly = fn.hasPrefix("COUNT")
        let averaging = fn.hasPrefix("AVERAGE")
        let plural = fn.hasSuffix("IFS")
        let values: Block?
        let conditions: [Expr]
        if plural {
            let head = countOnly ? 0 : 1
            guard args.count >= head + 2, (args.count - head) % 2 == 0 else { throw CalcFault.unsupported }
            values = countOnly ? nil : try matrix(args[0], sheet)
            conditions = Array(args.dropFirst(head))
        } else {
            guard args.count == 2 || (!countOnly && args.count == 3) else { throw CalcFault.unsupported }
            values = countOnly ? nil : try matrix(args[args.count == 2 ? 0 : 2], sheet)
            conditions = Array(args.prefix(2))
        }
        var filters = [(Ref, ExcelCriterion)]()
        var shape = values
        for i in stride(from: 0, to: conditions.count, by: 2) {
            let range = try matrix(conditions[i], sheet)
            if let shape {
                guard shape.count == range.count,
                    shape.last.address.col - shape.first.address.col == range.last.address.col - range.first.address.col
                else { throw CalcFault.unsupported }
            } else {
                shape = range
            }
            let raw = try evaluate(conditions[i + 1], sheet, depth + 1)
            guard let criterion = ExcelCriterion(raw) else { throw CalcFault.unsupported }
            filters.append((range.first, criterion))
        }
        guard let shape else { throw CalcFault.unsupported }
        let width = shape.last.address.col - shape.first.address.col + 1
        var count = 0
        var total = 0.0
        outer: for i in 0..<shape.count {
            let row = i / width
            let col = i % width
            for (origin, condition) in filters {
                guard let candidate = try? load(origin.offset(row, col)),
                    let matches = condition.matches(candidate)
                else { throw CalcFault.unsupported }
                if !matches { continue outer }
            }
            if let values {
                let item = try load(values.first.offset(row, col))
                if case .bool = item { throw CalcFault.unsupported }
                guard let n = item.number else { continue }
                total += n
            }
            count += 1
        }
        if countOnly { return .number(Double(count)) }
        if averaging {
            guard count > 0 else { throw CalcFault.excel("#DIV/0!") }
            return try checked(total / Double(count))
        }
        return try checked(total)
    }

    private func evaluate(_ expr: Expr, _ sheet: String, _ depth: Int) throws -> Scalar {
        guard depth < 16 else { throw CalcFault.unsupported }
        func get(_ x: Expr) throws -> Scalar { try evaluate(x, sheet, depth + 1) }
        func num(_ x: Expr) throws -> Double { try number(get(x)) }
        func series(_ x: Expr, keepBlanks: Bool = false) throws -> [Double] {
            guard case .reference(let a) = x else { return [try num(x)] }
            guard let a else { throw CalcFault.unsupported }
            let members = try a.refs()
            guard evaluations + members.count < 3_000_000 else { throw CalcFault.unsupported }
            evaluations += members.count
            var numbers = [Double]()
            for ref in members {
                let v = try load(ref)
                if let n = v.number { numbers.append(n) } else if keepBlanks { numbers.append(0) }
            }
            return numbers
        }
        switch expr {
        case .literal(let value):
            if case .error(let message) = value { throw CalcFault.excel(message) }
            return value
        case .reference(let range):
            guard let b = range, b.count == 1 else { throw CalcFault.unsupported }
            return try load(b.first)
        case .unary(let op, let a):
            let x = try num(a)
            return try checked(op == "-" ? -x : op == "%" ? x / 100 : x)
        case .binary(let op, let a, let b):
            let x = try get(a)
            let y = try get(b)
            if op == "&" { return .text(x.string + y.string) }
            if ["=", "<>", "<", ">", "<=", ">="].contains(op) {
                let cmp: ComparisonResult
                switch (x, y) {
                case (.text(let lhs), .text(let rhs)): cmp = lhs.caseInsensitiveCompare(rhs)
                case (.text(let lhs), .blank): cmp = lhs.isEmpty ? .orderedSame : .orderedDescending
                case (.blank, .text(let rhs)): cmp = rhs.isEmpty ? .orderedSame : .orderedAscending
                case (.bool, .bool), (.bool, .blank), (.blank, .bool):
                    let l = try number(x)
                    let r = try number(y)
                    cmp = l == r ? .orderedSame : l < r ? .orderedAscending : .orderedDescending
                case (.bool, _): cmp = .orderedDescending
                case (_, .bool): cmp = .orderedAscending
                case (.text, _): cmp = .orderedDescending
                case (_, .text): cmp = .orderedAscending
                default:
                    let l = try number(x)
                    let r = try number(y)
                    cmp = l == r ? .orderedSame : l < r ? .orderedAscending : .orderedDescending
                }
                switch op {
                case "=": return .bool(cmp == .orderedSame)
                case "<>": return .bool(cmp != .orderedSame)
                case ">": return .bool(cmp == .orderedDescending)
                case "<": return .bool(cmp == .orderedAscending)
                case ">=": return .bool(cmp != .orderedAscending)
                default: return .bool(cmp != .orderedDescending)
                }
            }
            let l = try number(x)
            let r = try number(y)
            switch op {
            case "+": return try checked(l + r)
            case "-": return try checked(l - r)
            case "*": return try checked(l * r)
            case "/":
                guard r != 0 else { throw CalcFault.excel("#DIV/0!") }
                return try checked(l / r)
            case "^": return try checked(pow(l, r))
            default: throw CalcFault.unsupported
            }
        case .call(let fn, let args):
            func require(_ low: Int, _ high: Int? = nil) throws {
                if !(low...(high ?? low)).contains(args.count) { throw CalcFault.unsupported }
            }
            func optional(_ index: Int, _ fallback: Double = 0) throws -> Double {
                try args.indices.contains(index) ? num(args[index]) : fallback
            }
            switch fn {
            case "TRUE", "FALSE":
                try require(0)
                return .bool(fn == "TRUE")
            case "INDEX", "MATCH", "VLOOKUP", "HLOOKUP", "XLOOKUP":
                return try lookup(fn, args, sheet, depth)
            case "DATE", "EDATE", "EOMONTH", "YEAR", "MONTH", "DAY", "DAYS":
                try require(fn == "DATE" ? 3 : ["EDATE", "EOMONTH", "DAYS"].contains(fn) ? 2 : 1)
                func exactDay(_ x: Expr) throws -> Double {
                    guard let raw = try get(x).number, raw.isFinite, abs(raw) <= 3_000_000 else {
                        throw CalcFault.unsupported
                    }
                    return raw.rounded(.towardZero)
                }
                if fn == "DAYS" { return .number(try exactDay(args[0]) - exactDay(args[1])) }
                if fn == "DATE" {
                    let y = Int(try exactDay(args[0]))
                    guard !book.date1904 || y >= 1904,
                        let number = try ExcelDate.serial(
                            year: y, month: Int(exactDay(args[1])), day: Int(exactDay(args[2])), base1904: book.date1904
                        )
                    else { throw CalcFault.unsupported }
                    return .number(Double(number))
                }
                guard let d = try ExcelDate(serial: exactDay(args[0]), base1904: book.date1904) else {
                    throw CalcFault.unsupported
                }
                if fn == "YEAR" { return .number(Double(d.year)) }
                if fn == "MONTH" { return .number(Double(d.month)) }
                if fn == "DAY" { return .number(Double(d.day)) }
                guard
                    let number = try d.shifted(
                        months: Int(exactDay(args[1])), toEnd: fn == "EOMONTH", base1904: book.date1904)
                else { throw CalcFault.unsupported }
                return .number(Double(number))
            case "XNPV", "XIRR":
                return try dated(fn, args, sheet, depth)
            case "NORMSDIST", "NORM.S.DIST":
                try require(fn == "NORMSDIST" ? 1 : 2)
                let z = try num(args[0])
                let cumulative = try optional(1, 1)
                return try checked(cumulative != 0 ? erfc(-z / sqrt(2)) / 2 : exp(-z * z / 2) / sqrt(2 * Double.pi))
            case "CHOOSE":
                try require(2, 255)
                let index = try num(args[0]).rounded(.towardZero)
                guard index >= 1, index < Double(args.count) else { throw CalcFault.excel("#VALUE!") }
                return try get(args[Int(index)])
            case "ISERROR":
                try require(1)
                do {
                    _ = try get(args[0])
                    return .bool(false)
                } catch CalcFault.excel { return .bool(true) }
            case "IFNA":
                try require(2)
                do { return try get(args[0]) } catch CalcFault.excel("#N/A") { return try get(args[1]) }
            case "IF":
                try require(2, 3)
                if try num(args[0]) != 0 { return try get(args[1]) }
                return try args.count > 2 ? get(args[2]) : .bool(false)
            case "IFERROR":
                try require(2)
                do { return try get(args[0]) } catch CalcFault.excel { return try get(args[1]) }
            case "ISNUMBER", "ISBLANK":
                try require(1)
                do {
                    let x = try get(args[0])
                    return .bool(fn == "ISNUMBER" ? x.number != nil : x == .blank)
                } catch CalcFault.excel { return .bool(false) }
            case "AND", "OR":
                try require(1, 255)
                let xs = try args.map(num)
                return .bool(fn == "AND" ? xs.allSatisfy { $0 != 0 } : xs.contains { $0 != 0 })
            case "NOT":
                try require(1)
                return .bool(try num(args[0]) == 0)
            case "SUMIF", "SUMIFS", "COUNTIF", "COUNTIFS", "AVERAGEIF", "AVERAGEIFS":
                return try aggregate(fn, args, sheet, depth)
            case "SUMPRODUCT":
                try require(1, 255)
                var acc = try series(args[0], keepBlanks: true)
                for arg in args.dropFirst() {
                    let row = try series(arg, keepBlanks: true)
                    guard acc.count == row.count else { throw CalcFault.excel("#VALUE!") }
                    for i in acc.indices { acc[i] *= row[i] }
                }
                return try checked(acc.reduce(0, +))
            case "MIN", "MAX", "SUM", "SUMSQ", "PRODUCT", "AVERAGE", "MEDIAN", "COUNT":
                let xs = try args.flatMap { try series($0) }
                switch fn {
                case "SUM": return try checked(xs.reduce(0, +))
                case "SUMSQ": return try checked(xs.reduce(0) { $0 + $1 * $1 })
                case "MIN": return .number(xs.min() ?? 0)
                case "MAX": return .number(xs.max() ?? 0)
                case "COUNT": return .number(Double(xs.count))
                case "PRODUCT": return try checked(xs.isEmpty ? 0 : xs.reduce(1, *))
                case "MEDIAN":
                    guard !xs.isEmpty else { throw CalcFault.excel("#NUM!") }
                    let sorted = xs.sorted()
                    return try checked((sorted[xs.count / 2] + sorted[(xs.count - 1) / 2]) / 2)
                default:
                    guard !xs.isEmpty else { throw CalcFault.excel("#DIV/0!") }
                    return try checked(xs.reduce(0, +) / Double(xs.count))
                }
            case "ABS", "INT", "SQRT", "SIGN", "EXP", "LN":
                try require(1)
                let x = try num(args[0])
                switch fn {
                case "ABS": return .number(abs(x))
                case "INT": return .number(floor(x))
                case "SQRT": return try checked(sqrt(x))
                case "EXP": return try checked(exp(x))
                case "LN": return try checked(log(x))
                default: return .number(x == 0 ? 0 : x < 0 ? -1 : 1)
                }
            case "ROUND", "ROUNDUP", "ROUNDDOWN":
                try require(2)
                let scale = pow(10, try num(args[1]).rounded(.towardZero))
                let x = try num(args[0]) * scale
                let mode: FloatingPointRoundingRule =
                    fn == "ROUND" ? .toNearestOrAwayFromZero : (fn == "ROUNDUP" ? .awayFromZero : .towardZero)
                return try checked(x.rounded(mode) / scale)
            case "POWER":
                try require(2)
                return try checked(pow(num(args[0]), num(args[1])))
            case "NPV":
                try require(2, 255)
                let rate = try num(args[0])
                let xs = try args.dropFirst().flatMap { try series($0) }
                if rate == -1 { throw CalcFault.excel("#DIV/0!") }
                return try checked(xs.reversed().reduce(0) { ($0 + $1) / (1 + rate) })
            case "PV", "PMT", "FV":
                try require(3, 5)
                let r = try num(args[0])
                let n = try num(args[1])
                let amount = try num(args[2])
                let future = try optional(3)
                let timing = try optional(4)
                guard timing == 0 || timing == 1 else { throw CalcFault.unsupported }
                let factor = pow(1 + r, n)
                let annuity = r == 0 ? n : (factor - 1) * (1 + r * timing) / r
                if fn == "PMT" { return try checked(-(future + amount * factor) / annuity) }
                if fn == "FV" { return try checked(-(future * factor + amount * annuity)) }
                return try checked(-(future + amount * annuity) / factor)
            case "IRR":
                try require(1, 2)
                let xs = try series(args[0])
                guard xs.contains(where: { $0 < 0 }), xs.contains(where: { $0 > 0 }) else {
                    throw CalcFault.excel("#NUM!")
                }
                var rate = try optional(1, 0.1)
                for _ in 0..<40 {
                    guard rate > -1, rate.isFinite else { break }
                    var value = 0.0
                    var derivative = 0.0
                    for (t, flow) in xs.enumerated() {
                        let pv = flow / pow(1 + rate, Double(t))
                        value += pv
                        derivative -= Double(t) * pv / (1 + rate)
                    }
                    if abs(value) < 1e-8 { return try checked(rate) }
                    if derivative == 0 { break }
                    rate -= value / derivative
                }
                throw CalcFault.unsupported
            default: throw CalcFault.unsupported
            }
        }
    }
}

private enum CalcFault: Error {
    case unsupported
    case excel(String)
}
private indirect enum Expr: Sendable {
    case literal(Scalar)
    case reference(Block?)
    case unary(String, Expr)
    case binary(String, Expr, Expr)
    case call(String, [Expr])
}
private struct Parser {
    static let scan = try! NSRegularExpression(
        pattern:
            #"\s+|"(?:[^"]|"")*"|(?:'(?:[^']|'')+'|[\p{L}_\\][\p{L}\p{N}_.\\]*)!\$?[A-Za-z]{1,3}\$?\d+(?::\$?[A-Za-z]{1,3}\$?\d+)?|\$?[A-Za-z]{1,3}\$?\d+:\$?[A-Za-z]{1,3}\$?\d+|(?:\d+\.?\d*|\.\d+)(?:[Ee][+-]?\d+)?|[\p{L}_$\\][\p{L}\p{N}_.$\\]*|#(?:REF!|N/A|DIV/0!|VALUE!|NUM!|NAME\?|NULL!)|<>|<=|>=|[-+*/^%&=<>(),]"#
    )
    static let precedence = [
        "=": 1, "<>": 1, ">": 1, "<": 1, ">=": 1, "<=": 1, "&": 2, "+": 3, "-": 3, "*": 4, "/": 4, "^": 5,
    ]
    var tokens = [String]()
    var i = 0
    var current: String { i < tokens.count ? tokens[i] : "" }
    let sheet: String
    let book: Workbook
    init(_ f: String, sheet: String, book: Workbook) throws {
        self.sheet = sheet
        self.book = book
        guard f.utf8.count <= 8193, f.hasPrefix("=") else { throw CalcFault.unsupported }
        let s = f as NSString
        var index = 1
        for m in Self.scan.matches(in: f, range: NSRange(location: 1, length: s.length - 1)) {
            guard m.range.location == index, tokens.count < 1024 else { throw CalcFault.unsupported }
            let t = s.substring(with: m.range)
            if t.first?.isWhitespace != true { tokens.append(t) }
            index = NSMaxRange(m.range)
        }
        guard index == s.length else { throw CalcFault.unsupported }
    }
    mutating func parse() throws -> Expr {
        let expr = try read(0, 0)
        guard i == tokens.count else { throw CalcFault.unsupported }
        return expr
    }
    mutating func read(_ minPrec: Int, _ depth: Int) throws -> Expr {
        guard !current.isEmpty, depth < 32 else { throw CalcFault.unsupported }
        let t = current
        let raw = t.uppercased()
        let key = raw.hasPrefix("_XLFN.") ? String(raw.dropFirst(6)) : raw
        i += 1
        var left: Expr
        if t == "(" {
            left = try read(0, depth + 1)
            guard current == ")" else { throw CalcFault.unsupported }
            i += 1
        } else if t == "+" || t == "-" {
            left = .unary(t, try read(6, depth + 1))
        } else if let n = Double(t), n.isFinite {
            left = .literal(.number(n))
        } else if t.hasPrefix("\"") {
            left = .literal(.text(String(t.dropFirst().dropLast()).replacingOccurrences(of: "\"\"", with: "\"")))
        } else if t.hasPrefix("#") {
            left = .literal(.error(t))
        } else if current == "(" {
            guard FormulaEngine.functions.contains(key) else { throw CalcFault.unsupported }
            i += 1
            var args = [Expr]()
            if current != ")" {
                while true {
                    if key == "IF", current == "," || current == ")" {
                        args.append(.literal(.number(0)))
                    } else {
                        args.append(try read(0, depth + 1))
                    }
                    if current != "," { break }
                    i += 1
                }
            }
            guard current == ")" else { throw CalcFault.unsupported }
            i += 1
            left = .call(key, args)
        } else if key == "TRUE" || key == "FALSE" {
            left = .literal(.bool(key == "TRUE"))
        } else {
            left = .reference(book.block(t, sheet: sheet))
        }
        while current == "%" {
            i += 1
            left = .unary("%", left)
        }
        while let p = Self.precedence[current], p >= minPrec {
            let op = current
            i += 1
            left = .binary(op, left, try read(p + 1, depth + 1))
        }
        return left
    }
}
