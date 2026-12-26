import Foundation
import Synchronization

public enum Severity: Int, CaseIterable, Sendable {
    case error, review, info
    public var label: String { self == .error ? "Error" : self == .review ? "Review" : "Note" }
}
public struct Finding: Identifiable, Sendable {
    public let severity: Severity
    public let kind: String
    public let ref: Ref
    public let title: String
    public let detail: String
    public let repair: Change?
    public var id: String { "\(kind)/\(ref)" }
    public init(
        _ severity: Severity, _ kind: String, _ ref: Ref, _ title: String, _ detail: String, repair: Change? = nil
    ) {
        self.severity = severity
        self.kind = kind
        self.ref = ref
        self.title = title
        self.detail = detail
        self.repair = repair
    }
}

public struct AuditReport: Sendable {
    public let findings: [Finding]
    public let formulaCount: Int
    public let cells: Int
    public let recalculated: Int
    public let notes: [String]
    public let downstreamErrors: [Ref]
    public var errors: Int { findings.lazy.filter { $0.severity == .error }.count }
    public var reviews: Int { findings.lazy.filter { $0.severity == .review }.count }
    public var repairs: [Change] {
        var seen = Set<Ref>()
        return findings.compactMap(\.repair).filter { seen.insert($0.ref).inserted }
    }
    public var summary: String {
        "\(errors) error\(errors == 1 ? "" : "s"), \(reviews) to review across \(formulaCount.formatted()) formulas."
    }
}

public enum Metric: String, CaseIterable, Sendable {
    case wacc, terminal, revenueGrowth, margin, grossMargin, ebitdaMargin, tax, capex, da, nwc, debt, cash, shares,
        price, ev, equity, revenue, ebit, fcf, ebitda, operatingCashFlow
    public var title: String {
        switch self {
        case .wacc: return "WACC"
        case .terminal: return "Terminal growth"
        case .revenueGrowth: return "Revenue growth"
        case .margin: return "EBIT margin"
        case .grossMargin: return "Gross margin"
        case .ebitdaMargin: return "EBITDA margin"
        case .tax: return "Tax rate"
        case .capex: return "Capex / revenue"
        case .da: return "D&A / revenue"
        case .nwc: return "NWC / revenue"
        case .debt: return "Debt"
        case .cash: return "Cash"
        case .shares: return "Diluted shares"
        case .price: return "Value per share"
        case .ev: return "Enterprise value"
        case .equity: return "Equity value"
        case .revenue: return "Revenue"
        case .ebit: return "EBIT"
        case .fcf: return "Free cash flow"
        case .operatingCashFlow: return "Operating cash flow"
        case .ebitda: return "EBITDA"
        }
    }
    var aliases: [String] {
        switch self {
        case .wacc:
            return ["wacc", "discount rate", "hurdle rate", "weighted average cost of capital", "cost of capital"]
        case .terminal:
            return [
                "terminal growth", "terminal g", "perpetual growth", "perpetuity growth", "perpetual growth rate",
                "long term growth", "stable growth rate", "growth rate in perpetuity",
            ]
        case .revenueGrowth:
            return ["revenue growth", "sales growth", "top line growth", "growth in revenue", "growth in sales"]
        case .margin: return ["ebit margin", "operating margin", "operating profit margin"]
        case .grossMargin: return ["gross margin", "gross profit margin"]
        case .ebitdaMargin: return ["ebitda margin"]
        case .tax: return ["tax rate", "cash tax rate", "effective tax rate", "marginal tax rate"]
        case .capex:
            return [
                "capex revenue", "capex sales", "capex as a of revenue", "capex as a percent of sales", "capex ratio",
            ]
        case .da: return ["d a revenue", "depreciation sales", "depreciation revenue", "d a sales"]
        case .nwc:
            return [
                "nwc revenue", "nwc sales", "working capital revenue", "working capital sales", "working capital ratio",
            ]
        case .debt: return ["total debt", "gross debt", "debt", "interest bearing debt"]
        case .cash: return ["cash", "cash and equivalents", "cash and cash equivalents", "excess cash"]
        case .shares:
            return [
                "shares", "diluted shares", "shares outstanding", "share count", "diluted shares outstanding",
                "number of shares",
            ]
        case .price:
            return [
                "implied share price", "value per share", "implied price", "price per share", "fair value per share",
                "equity value per share", "intrinsic value per share", "implied value per share", "share price",
                "fair value", "target price",
            ]
        case .ev: return ["enterprise value", "ev", "value of operating assets", "firm value"]
        case .equity: return ["equity value", "value of equity", "common equity value"]
        case .revenue: return ["revenue", "sales", "revenues", "net sales", "total revenue"]
        case .ebit: return ["ebit", "operating income", "operating profit"]
        case .fcf:
            return ["fcf", "fcff", "ufcf", "free cash flow", "unlevered free cash flow", "free cash flow to firm"]
        case .operatingCashFlow:
            return [
                "cash from operations", "operating cash flow", "cash flow from operations",
                "net cash provided by operating activities", "cfo",
            ]
        case .ebitda: return ["ebitda"]
        }
    }
    public var rate: Bool {
        [.wacc, .terminal, .revenueGrowth, .margin, .grossMargin, .ebitdaMargin, .tax, .capex, .da, .nwc].contains(self)
    }
    static let lookup: [String: Metric] = {
        var d = [String: Metric]()
        for m in allCases { for alias in m.aliases { d[alias] = m } }
        return d
    }()
    public static func match(_ raw: String) -> Metric? {
        let key = cleanLabel(raw)
        if let m = lookup[key] { return m }
        for suffix in [
            " rate", " usd", " mm", " m", " millions", " million", " input", " assumption", " base case", " diluted",
        ] where key.hasSuffix(suffix) {
            if let value = lookup[String(key.dropLast(suffix.count))] { return value }
        }
        return nil
    }
}
private let separators = try! NSRegularExpression(pattern: "[^a-z0-9]+")
public func cleanLabel(_ text: String) -> String {
    let lowered = text.lowercased()
    return separators.stringByReplacingMatches(
        in: lowered, range: NSRange(location: 0, length: lowered.utf16.count),
        withTemplate: " "
    ).trimmingCharacters(in: .whitespaces)
}

// ModelIndex owns one immutable snapshot. Repeated requests for the same
// full audit share its finished report. A changed workbook gets a new index.
private final class AuditCache: Sendable {
    let report = Mutex<AuditReport?>(nil)
}

public struct ModelIndex: Sendable {
    private let cache = AuditCache()
    public let graph: DependencyGraph
    let prepared: PreparedFormulas
    public let labels: [String: [Ref]]
    public let metrics: [Metric: [Ref]]
    public let book: Workbook
    public init(_ book: Workbook) {
        self.book = book
        graph = DependencyGraph(book)
        prepared = PreparedFormulas(book: book, graph: graph)
        var labels = [String: [Ref]]()
        var metrics = [Metric: [Ref]]()
        for sheet in book.order {
            let cells = book.sheets[sheet]!.cells
            var label = ""
            var priorRow = -1
            var metric: Metric?
            for a in cells.keys.sorted() {
                guard let cell = cells[a] else { continue }
                if a.row != priorRow {
                    label = ""
                    metric = nil
                    priorRow = a.row
                }
                if case .text(let text) = cell.value, cell.formula == nil, !text.isEmpty {
                    let v = cleanLabel(String(text.prefix(120)))
                    if !v.isEmpty {
                        label = v
                        metric = Metric.match(v)
                    }
                } else if cell.value.number != nil || cell.formula != nil {
                    let ref = Ref(sheet, a)
                    if !label.isEmpty { labels[label, default: []].append(ref) }
                    if let metric { metrics[metric, default: []].append(ref) }
                    // Also recognize a column-oriented assumptions table.
                    if a.row > 1, case .text(let above)? = cells[a.offset(-1, 0)]?.value,
                        let vertical = Metric.match(above), vertical != metric
                    {
                        metrics[vertical, default: []].append(ref)
                    }
                }
            }
        }
        for (name, range) in book.names where range.count == 1 {
            let key = cleanLabel(String(name.split(separator: "!").last ?? ""))
            if labels[key]?.contains(range.first) != true { labels[key, default: []].append(range.first) }
            if let m = Metric.match(key), metrics[m]?.contains(range.first) != true {
                metrics[m, default: []].append(range.first)
            }
        }
        self.labels = labels
        self.metrics = metrics
    }
    public var watch: [Ref] {
        var refs = [Ref]()
        for m in [Metric.price, .ev, .equity, .fcf, .ebitda, .revenue] {
            guard let values = metrics[m], let ref = values.first(where: { book[$0].formula != nil }) ?? values.first
            else { continue }
            if !refs.contains(ref) { refs.append(ref) }
        }
        return Array(refs.prefix(5))
    }
    public func audit(scope: Block? = nil) -> AuditReport {
        if let scope { return performAudit(scope: scope) }
        return cache.report.withLock { value in
            if let value { return value }
            let report = performAudit(scope: nil)
            value = report
            return report
        }
    }
    private func performAudit(scope: Block?) -> AuditReport {
        var findings = [Finding]()
        var notes = book.notes
        var seen = Set<String>()
        var count = 0
        var calculations = 0
        var tested = 0
        var iterativeCells = 0
        let engine = FormulaEngine(book, prepared: prepared)
        func add(_ finding: Finding) {
            guard scope?.contains(finding.ref) ?? true, seen.insert(finding.id).inserted else { return }
            findings.append(finding)
        }
        if book.manualCalculation { notes.append("Excel calculation is manual. Values may be out of date.") }
        if !graph.truncated.isEmpty {
            notes.append("Dependency tracing was limited for \(graph.truncated.count) large formulas.")
        }
        for sheetName in book.order {
            let sheet = book.sheets[sheetName]!
            if let scope, scope.first.sheet != sheetName { continue }
            let cells = sheet.cells
            var patterns = [Address: String]()
            var suspects = Set<Address>()
            for (addr, cell) in cells {
                guard let f = cell.formula else { continue }
                if f.utf8.count <= 8193 && !f.contains("[") && f.count > 1 {
                    patterns[addr] = FormulaRefs.pattern(f, at: addr)
                    for (r, c) in [(0, 1), (1, 0)] where cells[addr.offset(2 * r, 2 * c)]?.formula != nil {
                        suspects.insert(addr.offset(r, c))
                    }
                }
            }
            for a in cells.keys.sorted() {
                guard let c = cells[a] else { continue }
                let ref = Ref(sheetName, a)
                guard scope?.contains(ref) ?? true, !c.empty else { continue }
                count += 1
                guard let f = c.formula else {
                    if c.value.isError {
                        add(.init(.error, "excel", ref, c.value.string, "Excel returned an error here."))
                    }
                    continue
                }
                calculations += 1
                let actual = engine.value(ref)
                if actual != nil { tested += 1 }
                let expression = FormulaRefs.operatorsOnly(f)
                if expression.uppercased().contains("#REF!") {
                    add(
                        .init(
                            .error, "broken", ref, "Broken reference",
                            "The formula contains #REF!. Check the source row or sheet."))
                } else if graph.cycles.contains(ref) {
                    if book.iteration {
                        iterativeCells += 1
                    } else {
                        add(
                            .init(
                                .review, "circular", ref, "Circular reference",
                                "This cell feeds back into itself. Check whether iteration is intentional."))
                    }
                } else if c.value.isError || actual?.isError == true {
                    let error = c.value.isError ? c.value.string : actual!.string
                    add(
                        .init(
                            .error, "excel", ref, error,
                            c.value.isError
                                ? "Saved Excel result. Inspect the inputs to this formula."
                                : "The local recalculation returned \(error). Confirm in Excel."))
                } else if let cached = c.value.number, let local = actual?.number,
                    abs(cached - local) > max(0.00001, abs(cached) * 1e-7)
                {
                    add(
                        .init(
                            .review, "cache", ref, "Recalculation differs",
                            "Saved \(c.displayed). Local result \(pretty(local,percent:c.percent,places:4)). Recalculate in Excel to verify."
                        ))
                }
                if FormulaRefs.linked(f) {
                    add(
                        .init(
                            .review, "external", ref, "External workbook link",
                            "This calculation depends on a different file. Check its source and refresh date."))
                }
                if f.count > 2 && f.count < 180
                    && expression.range(of: #"(?i)(?:[*/+\-]\s*|^\s*=\s*)\d+(?:\.\d+)?%"#, options: .regularExpression)
                        != nil
                {
                    add(
                        .init(
                            .info, "rate", ref, "Rate inside a formula",
                            "Consider moving the percentage into an editable assumption."))
                }
                let label = cleanLabel(book.label(ref))
                if [
                    "balance check", "balance sheet check", "check balance sheet", "cash flow check", "cash check",
                    "debt check", "sources uses check", "check", "bs check", "cash reconciliation",
                ].contains(label),
                    let n = (actual ?? c.value).number, abs(n) > 0.0001
                {
                    add(
                        .init(
                            .error, "check", ref, "Check does not balance",
                            "\(book.label(ref)) differs from zero by \(pretty(n,places:4))."))
                }
            }
            for a in suspects {
                let ref = Ref(sheetName, a)
                guard scope?.contains(ref) ?? true else { continue }
                let cell = book[ref]
                if cell.formula == nil, !cell.empty, cell.value.number == nil { continue }
                var proposals = [(String, String)]()
                for (r, c) in [(0, 1), (1, 0)] {
                    let left = a.offset(-r, -c)
                    let right = a.offset(r, c)
                    guard let p = patterns[left], p == patterns[right], p != patterns[a],
                        let l = cells[left]?.formula, let h = cells[right]?.formula
                    else { continue }
                    // Vertical fills often cross subtotal boundaries. Require four peers
                    // for those and never infer a formula solely from two constants.
                    let n1 = patterns[a.offset(-2 * r, -2 * c)] == p
                    let n2 = patterns[a.offset(2 * r, 2 * c)] == p
                    // An intentionally blank margin between a dollar total
                    // and a percentage total is not a missing forecast period.
                    if cell.empty, cells[left]?.percent != cells[right]?.percent { continue }
                    if cell.empty, cell.style > 0, cells[left]?.style == cells[right]?.style,
                        cell.style != cells[left]?.style, book.forecastYear(ref) == nil
                    {
                        continue
                    }
                    if cell.empty, r == 0, l.uppercased().hasPrefix("=SUM("),
                        let first = FormulaRefs.blocks(l, on: sheetName, in: book).first?.first,
                        first.sheet == sheetName,
                        first.address.row > 1, book.forecastYear(ref) == nil
                    {
                        let header = first.address.row - 1
                        let words = (-1...1).compactMap { dc -> String? in
                            guard case .text(let heading) = cells[Address(header, a.col + dc)]?.value else {
                                return nil
                            }
                            let key = cleanLabel(heading)
                            return key.isEmpty || key.contains(where: \.isNumber) ? nil : key
                        }
                        if Set(words).count == 3 { continue }
                    }
                    if cell.empty, book.forecastYear(ref) == nil,
                        l.uppercased().hasPrefix("=SUM("), cells[a.offset(-1, 0)]?.percent == true
                    {
                        continue
                    }
                    guard r == 0 ? (n1 || n2 || cell.empty || cell.value.isError) : n1 && n2,
                        !l.contains("#REF!"), !h.contains("#REF!"),
                        !FormulaRefs.blocks(l, on: sheetName, in: book).isEmpty
                    else { continue }
                    let suggestion = FormulaRefs.shifted(l, from: left, to: a)
                    guard suggestion.uppercased() == FormulaRefs.shifted(h, from: right, to: a).uppercased(),
                        FormulaRefs.allowed(suggestion)
                    else { continue }
                    proposals.append((suggestion, "\(left) and \(right)"))
                }
                guard let (formula, witnesses) = proposals.first, Set(proposals.map(\.0)).count == 1 else { continue }
                let title =
                    cell.empty
                    ? "Missing formula"
                    : cell.formula == nil ? "Possible hardcoded override" : "Formula breaks the pattern"
                let crossSheetOverride =
                    cell.formula?.contains("!") == true && !formula.contains("!") && !cell.value.isError
                    && cell.formula?.uppercased().contains("#REF!") != true
                let fixable =
                    !crossSheetOverride && !sheet.protected && !cell.special
                    && !sheet.restricted.contains(where: { $0.contains(ref) })
                let patch = Change(ref, cell, cell.withFormula(formula), title)
                let detail =
                    crossSheetOverride
                    ? "This period links to another worksheet. \(witnesses) would imply \(formula). Check whether the linked assumption is intentional."
                    : "\(witnesses) both imply \(formula). Confirm the exception is unintended."
                add(.init(.review, "pattern", ref, title, detail, repair: fixable ? patch : nil))
            }
            // Compare actual balances independently, without assuming that a check row exists.
            var lines = [String: Int]()
            for (a, c) in cells where c.formula == nil {
                guard case .text(let text) = c.value else { continue }
                let label = cleanLabel(text)
                if [
                    "total assets", "total liabilities", "total equity", "total shareholders equity",
                    "total stockholders equity",
                    "total liabilities and equity", "total liabilities and shareholders equity",
                    "total liabilities and stockholders equity",
                ].contains(label) {
                    if lines[label] == nil { lines[label] = a.row } else { lines[label] = -1 }
                }
            }
            if let assets = lines["total assets"], assets > 0 {
                let combined =
                    lines["total liabilities and equity"] ?? lines["total liabilities and shareholders equity"]
                    ?? lines["total liabilities and stockholders equity"]
                let liabilities = lines["total liabilities"]
                let equity =
                    lines["total equity"] ?? lines["total shareholders equity"] ?? lines["total stockholders equity"]
                for (a, c) in cells where a.row == assets {
                    func amount(_ row: Int?) -> Double? {
                        guard let row, row > 0 else { return nil }
                        let ref = Ref(sheetName, Address(row, a.col))
                        return (engine.value(ref) ?? book[ref].value).number
                    }
                    guard let total = amount(assets) else { continue }
                    var rhs = amount(combined)
                    if rhs == nil, let l = amount(liabilities), let e = amount(equity) { rhs = l + e }
                    if let rhs, abs(total - rhs) > max(0.01, abs(total) * 1e-8) {
                        add(
                            .init(
                                .error, "balance", Ref(sheetName, a), "Balance sheet mismatch",
                                "Assets less liabilities and equity equals \(pretty(total-rhs,places:4)). Check rounding and units."
                            ))
                    }
                    _ = c
                }
            }
        }
        let waccs = metrics[.wacc] ?? []
        let terms = metrics[.terminal] ?? []
        func read(_ r: Ref) -> Double? { (engine.value(r) ?? book[r].value).number }
        for growth in terms {
            let same = waccs.filter { $0.sheet == growth.sheet && $0.address.col == growth.address.col }
            let choices = same.isEmpty ? waccs : same
            guard choices.count == 1, let rate = read(choices[0]), let g = read(growth) else { continue }
            if rate <= g, !isNativeModel || book.sheets["Assumptions"]?["D20"].value.number != 2 {
                add(
                    .init(
                        .error, "spread", growth, "Terminal growth reaches WACC",
                        "\(choices[0]) is \(pretty(rate,percent:true)). A perpetuity-growth DCF needs WACC above \(pretty(g,percent:true))."
                    ))
            }
        }
        for ref in metrics[.shares] ?? [] {
            if let n = read(ref), n <= 0 {
                add(
                    .init(
                        .error, "shares", ref, "Invalid share count",
                        "Per-share valuation needs a positive number of shares."))
            }
        }
        for m in [Metric.tax, .wacc] {
            for ref in metrics[m] ?? [] {
                if book[ref].formula == nil, let n = read(ref), n < 0 || n > 1 || (n == 0 && m == .wacc) {
                    add(
                        .init(
                            .review, "scale", ref, "Check rate units",
                            "\(m.title) is \(pretty(n,percent:true)). Check percentage scaling."))
                }
            }
        }
        if iterativeCells > 0 {
            notes.append(
                "Excel iteration is enabled. \(iterativeCells) cells participate in circular calculations. Verify convergence in Excel."
            )
        }
        if tested < calculations {
            notes.append(
                "Locally evaluated \(tested.formatted()) of \(calculations.formatted()) formulas. Use Excel for the rest. Structural checks still apply."
            )
        }
        // Surface root formulas before their symptoms. A fault in a forecast
        // should not bury the repair under every price in a sensitivity table.
        let bad = Set(findings.filter { $0.severity == .error }.map(\.ref))
        var affected = Set<Ref>()
        let fixes = Dictionary(
            uniqueKeysWithValues: findings.compactMap { finding in
                finding.repair.map { (finding.ref, $0) }
            })
        findings = findings.compactMap { finding in
            if finding.kind == "excel", fixes[finding.ref] == nil,
                graph.inputs[finding.ref]?.contains(where: { bad.contains($0) }) == true
            {
                affected.insert(finding.ref)
                return nil
            }
            if finding.kind == "pattern", bad.contains(finding.ref) { return nil }
            if finding.severity == .error, let repair = fixes[finding.ref] {
                return Finding(
                    .error, finding.kind, finding.ref, finding.title,
                    finding.detail + " Adjacent periods agree on " + repair.after.content + ".", repair: repair)
            }
            return finding
        }
        if !affected.isEmpty {
            notes.append("\(affected.count) downstream errors are grouped under their upstream formulas.")
        }
        let rank = Dictionary(uniqueKeysWithValues: book.order.enumerated().map { ($1, $0) })
        findings.sort {
            ($0.severity.rawValue, rank[$0.ref.sheet] ?? 0, $0.ref.address, $0.kind) < (
                $1.severity.rawValue, rank[$1.ref.sheet] ?? 0, $1.ref.address, $1.kind
            )
        }
        return AuditReport(
            findings: findings, formulaCount: calculations, cells: count, recalculated: tested, notes: notes,
            downstreamErrors: affected.sorted())
    }
}
