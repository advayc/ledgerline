import Foundation

public struct Impact: Sendable, Identifiable {
    public var id: Ref { ref }
    public let ref: Ref
    public let label: String
    public let before: String
    public let after: String
}
public struct Preview: Sendable {
    public let changes: [Change]
    public let effects: [Impact]
    public let dependentCount: Int
    public let warnings: [String]
    public let blocked: Bool
    public let projected: Workbook
}
public struct OutputRow: Identifiable, Sendable {
    public let id = UUID()
    public let ref: Ref?
    public let title: String
    public let detail: String
    public let value: String
    public let change: Change?
    public init(_ title: String, _ detail: String = "", value: String = "", ref: Ref? = nil, change: Change? = nil) {
        self.title = title
        self.detail = detail
        self.value = value
        self.ref = ref
        self.change = change
    }
}
public struct Response: Sendable {
    public var title: String
    public var text: String
    public var rows: [OutputRow]
    public var preview: Preview?
    public var audit: AuditReport?
    public var path: [String]
    public var context: Ref?
    public var elapsed = 0.0
    public var languageModel = false
    public init(
        _ title: String, _ text: String = "", rows: [OutputRow] = [], preview: Preview? = nil,
        audit: AuditReport? = nil, path: [String] = [], context: Ref? = nil
    ) {
        self.title = title
        self.text = text
        self.rows = rows
        self.preview = preview
        self.audit = audit
        self.path = path
        self.context = context
    }
}

public enum EditMode: String, Sendable { case set, add, subtract, scaleUp, scaleDown }
public struct Quantity: Equatable, Sendable {
    public let value: Double
    public let unit: String
    public init(_ value: Double, unit: String = "") {
        self.value = value
        self.unit = unit
    }
    public static let expression =
        #"[+-]?\s*[$€£]?\s*(?:\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+(?:\.\d+)?|\.\d+)\s*(?:basis\s*points?|percentage\s*points?|percent(?:age)?|bps?|pts?|pp|%|[xX]|thousands?|millions?|billions?|mm|bn|k|m|b)?"#
    public init?(_ raw: String) {
        let clean = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.range(of: "^(?:" + Self.expression + ")$", options: .regularExpression) != nil else { return nil }
        let number = clean.filter { $0.isNumber || "+-.".contains($0) }
        guard let n = Double(number), n.isFinite, abs(n) < 1e18 else { return nil }
        if clean.hasSuffix("bp") || clean.hasSuffix("bps") || clean.contains("basis") {
            self.init(n / 10000, unit: "bp")
        } else if clean.contains("point") || clean.hasSuffix("pp") || clean.hasSuffix("pt") || clean.hasSuffix("pts") {
            self.init(n / 100, unit: "pt")
        } else if clean.contains("percent") || clean.contains("%") {
            self.init(n / 100, unit: "%")
        } else if clean.hasSuffix("x") {
            self.init(n, unit: "x")
        } else if clean.hasSuffix("m") || clean.contains("million") {
            self.init(n, unit: "millions")
        } else if clean.hasSuffix("b") || clean.hasSuffix("bn") || clean.contains("billion") {
            self.init(n, unit: "billions")
        } else if clean.hasSuffix("k") || clean.contains("thousand") {
            self.init(n, unit: "thousands")
        } else {
            self.init(n)
        }
    }
    static let scales = ["thousands": 1e3, "millions": 1e6, "billions": 1e9]
    var magnitude: Double? { Self.scales[unit] }
    public func applied(to old: Double, mode: EditMode) -> Double {
        switch mode {
        case .set: return value
        case .add: return old + value
        case .subtract: return old - value
        case .scaleUp: return old * (1 + value)
        case .scaleDown: return old * (1 - value)
        }
    }
}

extension ModelIndex {
    public func candidates(_ raw: String, editable: Bool, context: Ref? = nil) -> [Ref] {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = cleanLabel(text)
        if ["it", "this", "that", "this cell", "that cell", "same cell"].contains(key),
            let context
        {
            return [context]
        }
        if [
            "this", "selection", "this selection", "selected cells", "selected cell", "current cell", "active cell",
            "my selection", "the selection", "this cell", "here",
        ].contains(key) {
            if let block = book.selection { return (try? block.refs(limit: 5000)) ?? [] }
            return []
        }
        if let exact = book.block(text), let refs = try? exact.refs(limit: 5000) { return refs }
        if text.count < 200, let result = explicitYear(text, editable: editable, context: context) { return result }
        let metric = Metric.match(key)
        if isNativeModel {
            if ["exit multiple", "exit ev ebitda", "exit ev ebitda multiple", "terminal multiple"].contains(key) {
                return [Ref("Assumptions", .init(19, 4))]
            }
            if let metric, [.margin, .revenueGrowth].contains(metric),
                let active = book[Ref("Assumptions", .init(5, 4))].value.number, [1, 2, 3].contains(active)
            {
                let row = (metric == .margin ? 37 : 32) + Int(active) - 1
                let result = (5...14).map { Ref("Assumptions", .init(row, $0)) }
                    .filter { book[$0].value.number != nil && (!editable || book[$0].formula == nil) }
                if result.count >= 3 { return result }
            }
        }
        if let metric, let named = namedDriver(metric, editable: editable) { return named }
        // An exact label distinguishes, for example, marginal and effective
        // tax rates even though both are grouped under the tax metric.
        var list = (labels[key] ?? metric.flatMap { metrics[$0] }) ?? []
        if editable, !list.contains(where: { book[$0].formula == nil && book[$0].value.number != nil }),
            let metric, let inputs = metrics[metric]
        {
            list = inputs
        }
        if list.isEmpty, key.count >= 3 {
            let matches = labels.keys.filter { $0.contains(key) }.sorted()
            if matches.count == 1 { list = labels[matches[0]] ?? [] }
        }
        if editable { list = list.filter { book[$0].formula == nil && book[$0].value.number != nil } }
        let filtered = list.filter { book.sheets[$0.sheet]?.hidden != true }
        if !filtered.isEmpty { list = filtered }
        return list
    }
    private func namedDriver(_ metric: Metric, editable: Bool) -> [Ref]? {
        let key = metric.title.uppercased().replacingOccurrences(of: " ", with: "_")
        let options = [key] + metric.aliases.map { $0.uppercased().replacingOccurrences(of: " ", with: "_") }
        for option in options {
            guard let range = book.names[option], let matches = try? range.refs(limit: 200) else { continue }
            if !editable || matches.allSatisfy({ book[$0].formula == nil && book[$0].value.number != nil }) {
                return matches
            }
        }
        return nil
    }
    public var isNativeModel: Bool { book.isNativeDCF }
    public func resolve(_ target: String, editable: Bool = false, multiple: Bool = false, context: Ref? = nil) throws
        -> [Ref]
    {
        let raw = target.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = cleanLabel(raw)
        let matches = candidates(raw, editable: editable, context: context)
        guard !matches.isEmpty else {
            if editable, !candidates(raw, editable: false, context: context).isEmpty {
                throw LedgerError("“\(target)” is calculated. Trace it to choose an editable assumption.")
            }
            throw LedgerError(
                "I couldn’t locate “\(target)”. Use a sheet and cell such as Inputs!D12, or select it in Excel.")
        }
        let explicitRange = book.block(raw) != nil || key.contains("selection") || key == "selected cells"
        let activeCurve = isNativeModel && (Metric.match(key).map { [.margin, .revenueGrowth].contains($0) } ?? false)
        if matches.count > 1 && !(multiple && (explicitRange || activeCurve || book.names[raw.uppercased()] != nil)) {
            let sample = matches.prefix(6).map(\.description).joined(separator: ", ")
            throw LedgerError(
                "“\(target)” matches \(matches.count) cells, including \(sample). Specify one cell or a range.")
        }
        guard matches.count <= 200 else { throw LedgerError("Choose at most 200 cells per edit.") }
        return matches
    }
    func inWorkbookUnits(_ amount: Quantity, _ ref: Ref) throws -> Quantity {
        guard let scale = amount.magnitude else { return amount }
        if isNativeModel {
            guard ref.sheet == "Assumptions", ref.address.col == 4, (9...14).contains(ref.address.row) else {
                throw LedgerError("That input doesn’t use a monetary or share scale.")
            }
            return Quantity(amount.value * scale / 1e6)
        }
        let scales = book.headerUnits(ref.sheet).compactMap { Quantity.scales[$0] }
        guard scales.count == 1, let factor = scales.first, !book[ref].percent,
            Metric.match(book.label(ref))?.rate != true
        else {
            throw LedgerError(
                "I couldn’t verify the scale for \(ref). Enter the number in the units shown on that sheet.")
        }
        return Quantity(amount.value * scale / factor)
    }
    public func edits(target: String, amount: Quantity, mode: EditMode, context: Ref? = nil, expected: Quantity? = nil)
        throws -> [Change]
    {
        let targets = try resolve(target, editable: true, multiple: true, context: context)
        return try targets.compactMap { ref in
            let cell = book[ref]
            guard cell.formula == nil, let n = cell.value.number else {
                throw LedgerError("\(ref) is not a numeric input. Trace its formula or review a formula repair.")
            }
            let amount = try inWorkbookUnits(amount, ref)
            if mode != .set && amount.value < 0 {
                throw LedgerError("Give a positive amount for an increase or decrease.")
            }
            if let expected, try !almostEqual(inWorkbookUnits(expected, ref).value, n) {
                throw LedgerError("\(ref) is \(cell.displayed), different from the specified starting value.")
            }
            let new = amount.applied(to: n, mode: mode)
            guard new.isFinite else { throw LedgerError("Choose a finite number.") }
            if almostEqual(n, new) { return nil }
            let label = book.label(ref)
            let nativeRate = book.isDCFAssumptionRate(ref)
            let isRate = cell.percent || Metric.match(label)?.rate == true || nativeRate
            if isRate && amount.unit == "x" { throw LedgerError("Use a percentage for \(ref), not a multiple.") }
            if ["bp", "pt"].contains(amount.unit), !isRate {
                throw LedgerError("Confirm that \(ref) is a rate. For unformatted cells, specify the final value.")
            }
            if isNativeModel, !isRate && mode == .set && amount.unit == "%" {
                throw LedgerError("This input uses a quantity or multiple. Verify \(ref) before changing it.")
            }
            if isRate && amount.unit.isEmpty && abs(new) > 1 {
                throw LedgerError("Use a percentage for \(ref), for example 9% or 0.09.")
            }
            let reason: String
            switch mode {
            case .set:
                if nativeRate, ref.address.col >= 5 {
                    let name = ref.address.row < 36 ? "Revenue growth" : "EBIT margin"
                    reason = name + " · " + label + (book.forecastYear(ref).map { " · \($0)" } ?? "")
                } else {
                    reason = label.isEmpty ? "Replace numeric input" : label
                }
            case .add, .subtract:
                reason =
                    (mode == .add ? "Add " : "Subtract ")
                    + (amount.unit == "bp"
                        ? pretty(amount.value * 10000) + " bp"
                        : amount.unit == "pt"
                            ? pretty(amount.value * 100) + " percentage points" : pretty(amount.value))
            case .scaleUp, .scaleDown:
                reason =
                    (mode == .scaleUp ? "Increase " : "Decrease ") + pretty(amount.value, percent: true)
                    + " relative to the current value"
            }
            return Change(ref, cell, cell.withNumber(new), reason)
        }
    }
    public func fill(from: Ref, into block: Block) throws -> [Change] {
        guard let f = book[from].formula, FormulaRefs.allowed(f), from.sheet == block.first.sheet else {
            throw LedgerError("Choose a supported source formula on the same worksheet as your target.")
        }
        return try block.refs(limit: 200).compactMap { ref in
            let c = book[ref]
            guard ref != from else { return nil }
            guard c.empty || c.formula != nil else {
                throw LedgerError("\(ref) is an input. Fill will not replace it.")
            }
            let shifted = FormulaRefs.shifted(f, from: from.address, to: ref.address)
            guard FormulaRefs.allowed(shifted) else {
                throw LedgerError("The fill would create an invalid reference at \(ref).")
            }
            if shifted == c.formula { return nil }
            return Change(ref, c, c.withFormula(shifted), "Fill from \(from.address)")
        }
    }
    public func preview(_ changes: [Change], watch: [Ref] = []) throws -> Preview {
        guard !changes.isEmpty else {
            throw LedgerError("Nothing would change. The inputs already match, or no supported repairs were found.")
        }
        guard changes.count <= 200 else { throw LedgerError("Limit the request to 200 changed cells.") }
        let modified = try book.applying(changes)
        let before = FormulaEngine(book, prepared: prepared)
        let changesFormulas = changes.contains { $0.before.formula != nil || $0.after.formula != nil }
        let after = changesFormulas ? FormulaEngine(modified) : FormulaEngine(modified, prepared: prepared)
        let touched = changes.map(\.ref)
        let reachable = graph.walk(from: touched, downstream: true)
        let affected = Set(reachable)
        var shown = Set<Ref>()
        var effects = [Impact]()
        var warnings = [String]()
        var blocked = false
        var unknown = 0
        var newErrors = 0
        func fail(_ text: String) {
            blocked = true
            warnings.append(text)
        }
        let outputs = reachable.filter {
            (graph.outputs[$0]?.isEmpty ?? true) && !cleanLabel($0.sheet).contains("sensitivity")
        }
        let priced = reachable.filter {
            [Metric.price, .equity, .ev, .fcf, .ebitda, .revenue].contains(Metric.match(book.label($0)) ?? .cash)
        }
        let picks = watch + self.watch + outputs + priced + reachable
        for ref in picks where affected.contains(ref) && shown.insert(ref).inserted {
            let result = after.value(ref)
            guard let result else {
                unknown += 1
                continue
            }
            let original = before.value(ref) ?? book[ref].value
            if result.isError && !original.isError { newErrors += 1 }
            if original == result || almostEqual(original.number, result.number) { continue }
            guard effects.count < 8 else { continue }
            let old = book[ref]
            func render(_ x: Scalar) -> String {
                x.number.map { pretty($0, percent: old.percent, places: old.percent ? 3 : 2) } ?? x.string
            }
            effects.append(Impact(ref: ref, label: book.label(ref), before: render(original), after: render(result)))
        }
        for change in changes {
            let ref = change.ref
            if change.after.formula != nil {
                if after.value(ref)?.isError == true { fail("\(ref) would still return an error.") }
                if after.value(ref) == nil {
                    warnings.append("Verify \(ref) in Excel. Its formula needs Excel’s calculation engine.")
                }
            }
            if let n = change.after.value.number {
                if metrics[.shares]?.contains(ref) == true && n <= 0 { fail("Share count must be positive.") }
                if metrics[.wacc]?.contains(ref) == true && n <= 0 { fail("Use a positive discount rate.") }
                if metrics[.tax]?.contains(ref) == true && !(0...1).contains(n) {
                    fail("Tax rate must be between 0% and 100%.")
                }
            }
        }
        if changesFormulas {
            let newGraph = DependencyGraph(modified)
            if !newGraph.cycles.isSubset(of: graph.cycles) { fail("The repair would introduce a circular reference.") }
        }
        if isNativeModel {
            let s = modified.sheets["Assumptions"]!
            if s["D20"].value.number == 1 && (s["D17"].value.number ?? 0) <= (s["D18"].value.number ?? 0) {
                fail("WACC must exceed terminal growth for a perpetuity valuation.")
            }
            if ![1.0, 2.0, 3.0].contains(s["D5"].value.number ?? 0) { fail("Scenario must be 1, 2 or 3.") }
            if ![1.0, 2.0].contains(s["D20"].value.number ?? 0) { fail("Terminal method must be 1 or 2.") }
            if (s["D19"].value.number ?? 0) <= 0 { fail("Use a positive exit multiple.") }
            for change in changes where change.ref.sheet == "Assumptions" {
                let a = change.ref.address
                guard let n = change.after.value.number else { continue }
                if a.col == 4 {
                    switch a.row {
                    case 8 where n.rounded() != n || !(1900...9989).contains(n): fail("Use a valid base year.")
                    case 9 where n <= 0: fail("Base revenue must be positive.")
                    case 10, 11, 13, 14:
                        if n < 0 { fail("Enter cash, debt, investments and claims as positive balances.") }
                    case 17, 21, 22, 23:
                        if !(0...1).contains(n) { fail("Use 0% to 100% for \(book.label(change.ref)).") }
                    case 26, 27, 28:
                        if n <= 0 { fail("Use a positive sensitivity step.") }
                    default: break
                    }
                }
                if a.col >= 5, (32...34).contains(a.row), n <= -1 { fail("Revenue growth must exceed −100%.") }
                if a.col >= 5, (37...39).contains(a.row), n > 1 {
                    fail("Check the EBIT margin units. Use percentages up to 100%.")
                }
            }
        } else {
            let waccs = metrics[.wacc] ?? []
            let terms = metrics[.terminal] ?? []
            if waccs.count == 1, terms.count == 1, touched.contains(waccs[0]) || touched.contains(terms[0]),
                let w = after.value(waccs[0])?.number, let g = after.value(terms[0])?.number, w <= g
            {
                fail("WACC must be above terminal growth for the perpetuity formula.")
            }
        }
        if unknown > 0 { warnings.append("\(unknown) dependent cells need Excel to recalculate.") }
        if newErrors > 0 { fail("This change introduces \(newErrors) calculation errors.") }
        if reachable.count >= 10000 || !graph.truncated.isEmpty {
            warnings.append("Large dependency ranges limit this preview.")
        }
        if book.manualCalculation {
            warnings.append("The file uses manual calculation. Recalculate in Excel before relying on the result.")
        }
        if book.notes.contains(where: { $0.hasPrefix("Only the Excel") }) {
            warnings.append(
                "Only part of the workbook is connected. Other sheets and unselected cells may also change.")
        }
        return Preview(
            changes: changes, effects: effects, dependentCount: reachable.count, warnings: warnings, blocked: blocked,
            projected: modified)
    }

    public func show(_ ref: Ref, downstream: Bool = false) -> Response {
        let cell = book[ref]
        let direct = (downstream ? graph.outputs[ref] : graph.inputs[ref]) ?? []
        let full = graph.walk(from: [ref], downstream: downstream)
        let directSet = Set(direct)
        var rows = [OutputRow]()
        for r in full.prefix(120) {
            let c = book[r]
            let line = (directSet.contains(r) ? "Direct" : "Indirect") + (c.formula.map { "  \($0)" } ?? " input")
            let label = book.label(r)
            rows.append(.init(label.isEmpty ? r.description : label, line, value: c.displayed, ref: r))
        }
        let heading = book.label(ref)
        var detail = (cell.formula ?? "Input") + "   →   " + (cell.empty ? "blank" : cell.displayed)
        detail += "\n\(direct.count) direct \(downstream ? "dependents" : "inputs"), \(full.count) total."
        if graph.truncated.contains(ref) { detail += " Some ranges exceed the tracing limit." }
        if full.count > rows.count { detail += " Showing the first \(rows.count)." }
        return Response(
            heading.isEmpty ? ref.description : "\(heading) · \(ref)", detail, rows: rows,
            path: ["Read \(ref)", "Trace \(downstream ? "dependents" : "inputs")"], context: ref)
    }
    public func findings(scope: Block? = nil) -> Response {
        let report = audit(scope: scope)
        return .init(
            scope.map { "Audit · \($0)" } ?? "Workbook audit", report.summary, audit: report,
            path: ["Inspect formulas", "Trace errors", "Check financial assumptions"])
    }
    public func differences(from old: Workbook, watch: [Ref] = []) -> Response {
        // Cells outside a live sheet or selection have not been inspected.
        // Never present them as removed from the workbook.
        let earlier = old.refs.filter { ref in
            guard book.partial || book.limit != nil else { return true }
            return book.sheets[ref.sheet] != nil && (book.limit?.contains(ref) ?? true)
        }
        let all = Set(earlier).union(book.refs).sorted()
        var rows = [OutputRow]()
        var altered = 0
        var results = 0
        for ref in all {
            let a = old[ref]
            let b = book[ref]
            if a.sameInput(as: b) {
                if a.value != b.value && !almostEqual(a.value.number, b.value.number) { results += 1 }
                continue
            }
            altered += 1
            let kind =
                a.empty
                ? "Added"
                : b.empty
                    ? "Removed"
                    : a.formula != nil && b.formula == nil
                        ? "Formula replaced by value" : b.formula != nil ? "Formula changed" : "Input changed"
            if rows.count < 500 {
                var restore: Change?
                if let f = a.formula, b.formula == nil, b.empty || b.value.number != nil,
                    !a.special, !b.special, !a.value.isError, FormulaRefs.allowed(f),
                    book.sheets[ref.sheet]?.protected == false, book.sheets[ref.sheet]?.hidden == false,
                    book.hasLabel(ref, matching: old),
                    book.sheets[ref.sheet]?.restricted.contains(where: { $0.contains(ref) }) == false
                {
                    let prior = FormulaRefs.blocks(f, on: ref.sheet, in: old)
                    let current = FormulaRefs.blocks(f, on: ref.sheet, in: book)
                    if !prior.isEmpty && prior == current {
                        restore = Change(ref, b, b.withFormula(f), "Restore formula from \(old.name)")
                    }
                }
                rows.append(
                    .init(
                        kind,
                        "\(a.content.isEmpty ? "Blank" : a.content)   →   \(b.content.isEmpty ? "Blank" : b.content)",
                        ref: ref, change: restore))
            }
        }
        var overview =
            "\(altered) input or formula changes and \(results) other result changes. Earlier file on the left, current model on the right."
        if book.partial || book.limit != nil { overview += " Only the connected range is compared." }
        if altered > 500 { overview += " First 500 shown." }
        var path = ["Match sheet names and addresses", "Compare inputs, formulas and results"]
        if altered == rows.count, let result = attribution(from: old, changed: rows.compactMap(\.ref), watching: watch)
        {
            let label = book.label(result.output)
            let name = label.isEmpty ? result.output.description : "\(label) (\(result.output))"
            let previous = result.format(result.before, in: self, signed: false)
            let revised = result.format(result.after, in: self, signed: false)
            let net = result.format(result.after - result.before, in: self, signed: true)
            overview +=
                "\n\n\(name) moved from \(previous) to \(revised) (\(net)). Each signed amount shows the effect of changing one more input in the order below. Order matters. Figures are rounded."
            rows = rows.map { row in
                guard let ref = row.ref, let delta = result.steps[ref] else { return row }
                var name = book.label(ref)
                if isNativeModel, ref.sheet == "Assumptions", ref.address.col >= 5 {
                    let role = ref.address.row < 36 ? "Revenue growth" : "EBIT margin"
                    name = role + " · " + name
                }
                if !(isNativeModel && ref.sheet == "Assumptions" && ref.address.col == 4),
                    let year = book.forecastYear(ref)
                {
                    name += " · \(year)"
                }
                return OutputRow(
                    name, old[ref].displayed + "   →   " + book[ref].displayed,
                    value: result.format(delta, in: self, signed: true), ref: ref)
            }
            path.append("Reconcile \(result.output)")
        }
        return .init("Compare with \(old.name)", overview, rows: rows, path: path)
    }
}
