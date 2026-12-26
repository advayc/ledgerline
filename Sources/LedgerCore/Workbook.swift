import Foundation

public struct LedgerError: LocalizedError, CustomStringConvertible, Equatable, Sendable {
    public let description: String
    public var errorDescription: String? { description }
    public init(_ text: String) { description = text }
}

public struct Address: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
    public var row: Int
    public var col: Int
    public init(_ row: Int, _ col: Int) {
        self.row = row
        self.col = col
    }
    public init?(_ text: String) {
        var r = 0
        var c = 0
        var digits = false
        var rowAnchor = false
        var columnAnchor = false
        let s = text.utf8
        guard s.count <= 12 else { return nil }
        for b in s {
            switch b {
            case 36:
                guard !digits && !rowAnchor else { return nil }
                if c == 0 {
                    guard !columnAnchor else { return nil }
                    columnAnchor = true
                } else {
                    rowAnchor = true
                }
                continue
            case 65...90, 97...122:
                guard !digits && !rowAnchor else { return nil }
                c = c * 26 + Int(b & 31)
                guard c <= 16384 else { return nil }
            case 48...57:
                guard c > 0, digits || b != 48 else { return nil }
                digits = true
                r = r * 10 + Int(b - 48)
                guard r <= 1_048_576 else { return nil }
            default: return nil
            }
        }
        guard r > 0, c > 0 else { return nil }
        self.init(r, c)
    }
    public static func letters(_ col: Int) -> String {
        var x = col
        var bytes = [UInt8]()
        while x > 0 {
            x -= 1
            bytes.append(65 + UInt8(x % 26))
            x /= 26
        }
        return String(decoding: bytes.reversed(), as: UTF8.self)
    }
    public var valid: Bool { (1...1_048_576).contains(row) && (1...16384).contains(col) }
    public var description: String { Self.letters(col) + String(row) }
    public static func < (lhs: Address, rhs: Address) -> Bool { (lhs.row, lhs.col) < (rhs.row, rhs.col) }
    public func offset(_ rows: Int, _ columns: Int) -> Address { .init(row + rows, col + columns) }
}

public struct Ref: Hashable, Sendable, Codable, CustomStringConvertible, Comparable, Identifiable {
    public var sheet: String
    public var address: Address
    public var id: Ref { self }
    public init(_ sheet: String, _ address: Address) {
        self.sheet = sheet
        self.address = address
    }
    public init?(_ raw: String, defaultSheet: String) {
        let parts = splitRef(raw, defaultSheet)
        guard let a = Address(parts.1) else { return nil }
        self.init(parts.0, a)
    }
    public var description: String {
        let name =
            sheet.range(of: #"[^A-Za-z0-9_.]"#, options: .regularExpression) != nil
            ? "'" + sheet.replacingOccurrences(of: "'", with: "''") + "'" : sheet
        return name + "!" + address.description
    }
    public func offset(_ rows: Int, _ columns: Int) -> Ref { Ref(sheet, address.offset(rows, columns)) }
    public static func < (lhs: Ref, rhs: Ref) -> Bool { (lhs.sheet, lhs.address) < (rhs.sheet, rhs.address) }
}

func splitRef(_ raw: String, _ defaultSheet: String) -> (String, String) {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let divider = s.lastIndex(of: "!") else { return (defaultSheet, s) }
    var sheet = String(s[..<divider])
    if sheet.hasPrefix("'"), sheet.hasSuffix("'"), sheet.count > 1 {
        sheet = String(sheet.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
    }
    return (sheet, String(s[s.index(after: divider)...]))
}

public struct Block: Hashable, Sendable, CustomStringConvertible {
    public let first: Ref
    public let last: Ref
    public init(_ a: Ref, _ b: Ref) {
        first = .init(a.sheet, Address(min(a.address.row, b.address.row), min(a.address.col, b.address.col)))
        last = .init(a.sheet, Address(max(a.address.row, b.address.row), max(a.address.col, b.address.col)))
    }
    public init?(_ raw: String, defaultSheet: String) {
        let parts = splitRef(raw, defaultSheet)
        let edges = parts.1.split(separator: ":", omittingEmptySubsequences: false)
        guard edges.count == 1 || edges.count == 2, let a = Address(String(edges[0])),
            let b = Address(String(edges.last!))
        else { return nil }
        self.init(.init(parts.0, a), .init(parts.0, b))
    }
    public var description: String { first.description + (first == last ? "" : ":" + last.address.description) }
    public var count: Int { (last.address.row - first.address.row + 1) * (last.address.col - first.address.col + 1) }
    func intersects(_ other: Block) -> Bool {
        first.sheet == other.first.sheet && first.address.row <= other.last.address.row
            && other.first.address.row <= last.address.row && first.address.col <= other.last.address.col
            && other.first.address.col <= last.address.col
    }
    public func contains(_ ref: Ref) -> Bool {
        ref.sheet == first.sheet && (first.address.row...last.address.row).contains(ref.address.row)
            && (first.address.col...last.address.col).contains(ref.address.col)
    }
    public func refs(limit: Int = 20000) throws -> [Ref] {
        guard first.address.valid, last.address.valid, count <= limit else {
            throw LedgerError("This operation is limited to \(limit) cells. Choose a smaller range.")
        }
        var refs = [Ref]()
        refs.reserveCapacity(count)
        for r in first.address.row...last.address.row {
            for c in first.address.col...last.address.col { refs.append(Ref(first.sheet, Address(r, c))) }
        }
        return refs
    }
}

public enum Scalar: Equatable, Codable, Sendable {
    case blank
    case number(Double)
    case text(String)
    case bool(Bool)
    case error(String)
    public var number: Double? {
        if case .number(let n) = self { return n }
        return nil
    }
    public var string: String {
        switch self {
        case .blank: return ""
        case .number(let x): return decimal(x)
        case .text(let x), .error(let x): return x
        case .bool(let b): return b ? "TRUE" : "FALSE"
        }
    }
    public var isError: Bool {
        if case .error = self { return true }
        return false
    }
}

public func decimal(_ x: Double) -> String {
    if x.isFinite, x.rounded() == x, abs(x) < 9e15 { return String(Int64(x)) }
    return String(format: "%.15g", x)
}

public func pretty(_ x: Double, percent: Bool = false, places: Int = 2) -> String {
    let n = (percent ? x * 100 : x).formatted(
        .number.locale(Locale(identifier: "en_US"))
            .precision(.fractionLength(0...places)))
    return n + (percent ? "%" : "")
}

public struct Cell: Equatable, Codable, Sendable {
    public var value: Scalar
    /// Invariant A1 expression including '='. A literal that starts with '=' stays a literal.
    public var formula: String?
    public var style: Int
    public var percent: Bool
    public var special: Bool
    public init(
        _ value: Scalar = .blank, formula: String? = nil, style: Int = 0,
        percent: Bool = false, special: Bool = false
    ) {
        self.value = value
        self.formula = formula
        self.style = style
        self.percent = percent
        self.special = special
    }
    public var empty: Bool { formula == nil && value == .blank }
    public var content: String { formula ?? value.string }
    public var displayed: String {
        if let n = value.number { return pretty(n, percent: percent, places: 4) }
        return value == .blank && formula != nil ? "Recalculate in Excel" : value.string
    }
    public func sameInput(as b: Cell) -> Bool {
        if formula != nil || b.formula != nil { return formula == b.formula }
        return value == b.value
    }
    public func withNumber(_ n: Double) -> Cell {
        var copy = self
        copy.formula = nil
        copy.value = .number(n)
        return copy
    }
    public func withFormula(_ f: String) -> Cell {
        var copy = self
        copy.formula = f
        copy.value = .blank
        return copy
    }
}

public struct Sheet: Sendable {
    public let name: String
    public var cells: [Address: Cell] = [:]
    public var hidden = false
    public var protected = false
    public var part = ""
    public var restricted: [Block] = []
    public init(_ name: String) { self.name = name }
    public subscript(_ address: String) -> Cell {
        get { Address(address).flatMap { cells[$0] } ?? Cell() }
        set { if let a = Address(address) { cells[a] = newValue } }
    }
}

public struct Workbook: Sendable {
    public var name: String
    public var sheets: [String: Sheet]
    public private(set) var order: [String]
    public var active: String
    public var selection: Block?
    public var limit: Block?
    public var partial = false
    public var date1904 = false
    public var names: [String: Block] = [:]
    public var notes: [String] = []
    public var manualCalculation = false
    public var iteration = false
    public var identity: String?
    public init(_ name: String, sheets initial: [Sheet]) {
        self.name = name
        order = []
        sheets = [:]
        active = initial.first?.name ?? ""
        for s in initial {
            if sheets[s.name] == nil { order.append(s.name) }
            sheets[s.name] = s
        }
    }
    public var count: Int { sheets.values.reduce(0) { $0 + $1.cells.count } }
    public var formulaCount: Int {
        sheets.values.reduce(0) { n, s in n + s.cells.values.lazy.filter { $0.formula != nil }.count }
    }
    public var refs: [Ref] { order.flatMap { name in sheets[name]!.cells.keys.sorted().map { Ref(name, $0) } } }
    public func sheetName(_ target: String) -> String? {
        if sheets[target] != nil { return target }
        return order.first { $0.caseInsensitiveCompare(target) == .orderedSame }
    }
    public func block(_ raw: String, sheet: String? = nil) -> Block? {
        let defaultSheet = sheet ?? active
        if let range = names[defaultSheet.uppercased() + "!" + raw.uppercased()] ?? names[raw.uppercased()] {
            return range
        }
        guard let b = Block(raw, defaultSheet: defaultSheet), let name = sheetName(b.first.sheet) else { return nil }
        return Block(.init(name, b.first.address), .init(name, b.last.address))
    }
    public func ref(_ raw: String) -> Ref? {
        guard let b = block(raw), b.count == 1 else { return nil }
        return b.first
    }
    public subscript(_ ref: Ref) -> Cell {
        get { sheets[ref.sheet]?.cells[ref.address] ?? Cell() }
        set {
            guard ref.address.valid, sheets[ref.sheet] != nil else { return }
            sheets[ref.sheet]?.cells[ref.address] = newValue
        }
    }
    public func label(_ ref: Ref) -> String {
        let a = ref.address
        guard let sheet = sheets[ref.sheet] else { return "" }
        if a.col > 1 {
            for col in stride(from: min(a.col - 1, 24), through: 1, by: -1) {
                if let cell = sheet.cells[.init(a.row, col)], cell.formula == nil,
                    case .text(let t) = cell.value, !t.isEmpty
                {
                    return String(t.prefix(100))
                }
            }
        }
        return ""
    }
    public func applying(_ changes: [Change]) throws -> Workbook {
        var out = self
        var seen = Set<Ref>()
        for change in changes {
            let ref = change.ref
            guard seen.insert(ref).inserted else { throw LedgerError("Two changes target \(ref). Split the request.") }
            guard limit?.contains(ref) ?? true else {
                throw LedgerError("\(ref) is outside the connected Excel selection.")
            }
            guard let sheet = sheets[ref.sheet], ref.address.valid, !sheet.protected, !self[ref].special,
                !sheet.restricted.contains(where: { $0.contains(ref) })
            else {
                throw LedgerError(
                    "\(ref) is protected, merged, or part of a shared, array or table formula. Edit it in Excel.")
            }
            guard self[ref].sameInput(as: change.before) else {
                throw LedgerError("\(ref) changed after the preview. Refresh and try again.")
            }
            out[ref] = change.after
        }
        return out
    }
}

public struct Change: Sendable, Identifiable, Equatable {
    public let ref: Ref
    public let before: Cell
    public let after: Cell
    public let reason: String
    public var id: Ref { ref }
    public init(_ ref: Ref, _ before: Cell, _ after: Cell, _ reason: String) {
        self.ref = ref
        self.before = before
        self.after = after
        self.reason = reason
    }
    public var reversed: Change { Change(ref, after, before, "Undo \(reason)") }
}
