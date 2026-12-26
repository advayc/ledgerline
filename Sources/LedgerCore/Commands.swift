import Foundation

extension String {
    func capture(_ pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
            let m = regex.firstMatch(in: self, range: NSRange(location: 0, length: utf16.count))
        else { return nil }
        let s = self as NSString
        return (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? "" : s.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
    func replacingRegex(_ pattern: String, with: String) -> String {
        replacingOccurrences(of: pattern, with: with, options: [.regularExpression, .caseInsensitive])
    }
}

public struct Commands: Sendable {
    public let model: ModelIndex
    public let context: Ref?
    public let watch: [Ref]
    private var book: Workbook { model.book }
    public init(_ model: ModelIndex, context: Ref? = nil, watch: [Ref] = []) {
        self.model = model
        self.context = context
        self.watch = watch
    }

    public static func normalize(_ raw: String) -> String {
        var s = SpokenNumbers.normalize(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        s = s.replacingRegex(
            #"^(?:(?:hey |okay |ok )?ledgerline[, ]+)?(?:(?:can|could|would) you (?:please )?|please )?"#, with: "")
        s = s.replacingRegex(#"[.!?]+\s*$"#, with: "")
        s = s.replacingRegex(#"\b(?:whack|wack|w a c c)\b"#, with: "WACC")
        s = s.replacingRegex(#"\bD C F\b"#, with: "DCF")
        s = s.replacingRegex(#"(?<=\d)\s+per cent\b"#, with: "%")
        s = s.replacingRegex(#"\b(?:basis poin?t|base point)(s?)\b"#, with: "basis point$1")
        s = s.replacingRegex(#"(?<![\p{L}\d])([a-z])\s+(\d+)\b(?=\s+(?:to|by)|$)"#, with: "$1$2")
        return s
    }
    public func preview(_ changes: [Change], whatIf: Bool = false) throws -> Response {
        let result = try model.preview(changes, watch: watch)
        let n = changes.count
        var message = "\(n) cell\(n == 1 ? "" : "s") would change. \(result.dependentCount) downstream cells traced."
        if whatIf { message += " Nothing has been written." }
        return Response(
            whatIf ? "What-if analysis" : "Review changes", message, preview: result,
            path: ["Resolve inputs", "Recalculate affected cells", "Check changes"], context: changes.first?.ref)
    }
    func direct(_ text: String) throws -> Response? {
        let s = Self.normalize(text)
        let key = cleanLabel(s)
        if [
            "audit", "audit model", "audit workbook", "audit this", "audit this model", "audit the model",
            "audit my model", "audit this workbook", "audit the workbook", "audit all", "scan", "find errors",
            "check my model", "check the model", "check formulas", "check for errors", "find broken formulas",
            "run audit", "check workbook",
        ].contains(key) {
            return model.findings()
        }
        if ["audit selection", "check selection", "audit this selection", "audit selected cells"].contains(key) {
            guard let block = book.selection else { throw LedgerError("Select cells in Excel and refresh first.") }
            return model.findings(scope: block)
        }
        if let match = s.capture(#"^(?:audit|check)\s+(.+)$"#), let block = book.block(match[1]) {
            return model.findings(scope: block)
        }
        if key == "inputs" || key == "assumptions" || key == "list assumptions" || key == "show inputs"
            || key == "show assumptions" || key == "show me the assumptions"
        {
            return inputs()
        }
        if ["summary", "summarize", "overview", "summarize workbook", "summarize the model"].contains(key) {
            return summary()
        }
        if [
            "fix", "fix all", "repair", "repair all", "fix formulas", "repair formulas", "fix errors",
            "fix broken formulas", "repair broken formulas", "fix the model", "repair the model", "fix all formulas",
            "fix all errors", "repair all formulas",
        ].contains(key) {
            return try preview(model.audit().repairs)
        }
        if let match = s.capture(#"^(?:fix|repair|restore)(?: the formula (?:at|in))?\s+(.+)$"#),
            let target = book.block(match[1])
        {
            return try preview(model.audit(scope: target).repairs)
        }
        if let match = s.capture(
            #"^(?:fill|copy|extend)(?: formula)?(?: from)?\s+(.+?)\s+(?:to|through|across|into)\s+(.+)$"#),
            let source = book.ref(match[1]), let target = book.block(match[2], sheet: source.sheet)
        {
            let range = target.count == 1 ? Block(source, target.first) : target
            return try preview(model.fill(from: source, into: range))
        }
        if let match = s.capture(
            #"^(?:find|search(?: for)?|locate|show)\s+(?:inputs|assumptions)\s+(?:for|matching|named|containing)\s+(.+)$"#
        ) {
            return inputs(matching: match[1])
        }
        if let match = s.capture(#"^(?:find|search(?: for)?|locate)\s+(.+)$"#) { return search(match[1]) }
        if let match = s.capture(
            #"^(trace inputs (?:of|for)|trace dependents (?:of|for)|trace|dependents of|what feeds|what drives|what depends on|what changes if i change|inspect|show|read|what is|what's|go to)\s+(.+)$"#
        ) {
            let verb = match[1].lowercased()
            let term = match[2].replacingRegex(#"^(?:the|cell)\s+"#, with: "")
            if let range = book.block(term), range.count > 1 { return try display(range) }
            if !model.candidates(term, editable: false, context: context).isEmpty {
                let ref = try model.resolve(term, context: context)[0]
                return model.show(ref, downstream: verb.contains("depend") || verb.contains("changes"))
            }
        }
        if let block = book.block(s) {
            if block.count == 1 { return model.show(block.first) }
            return try display(block)
        }
        if let match = s.capture(
            #"^(?:run |show |do )?(?:a )?(?:sensitivity(?: analysis)?|stress(?: test)?)(?: on| for)?\s+(.+?)\s+from\s+(.+?)\s+to\s+(.+?)(?:\s+(?:for|on|watching)\s+(.+))?$"#
        ),
            let low = Quantity(match[2]), let high = Quantity(match[3])
        {
            return try sensitivity(target: match[1], low: low, high: high, output: match[4])
        }
        if let match = s.capture(
            #"^(?:goal seek|solve(?: for)?|target)\s+(.+?)\s+(?:to|at|=|of)\s*(.+?)\s+(?:by changing|by varying|with|using)\s+(.+)$"#
        ),
            let desired = Quantity(match[2])
        {
            guard desired.magnitude == nil else {
                throw LedgerError("Give the goal in the units shown in the output cell.")
            }
            return try solve(output: match[1], goal: desired.value, input: match[3])
        }
        if model.isNativeModel {
            if let m = s.capture(
                #"^(?:use |show |switch to |run |set (?:the )?scenario to )?(?:the )?(base|downside|upside|bear|bull)(?: case| scenario)?$"#
            ) {
                let scenarios = ["base": 1.0, "downside": 2, "upside": 3, "bear": 2, "bull": 3]
                if let n = scenarios[m[1].lowercased()] {
                    return try preview(model.edits(target: "Assumptions!D5", amount: .init(n), mode: .set))
                }
            }
            if [
                "compare cases", "compare scenarios", "all cases", "all scenarios", "show scenarios",
                "compare base upside and downside",
            ].contains(key) {
                return try cases()
            }
            if [
                "use exit multiple", "use the exit multiple", "switch to exit multiple", "use perpetuity growth",
                "use the perpetuity method", "switch to perpetuity growth",
            ].contains(key) {
                return try preview(
                    model.edits(target: "Assumptions!D20", amount: .init(key.contains("exit") ? 2 : 1), mode: .set))
            }
        }
        let whatIf = s.capture(#"^(?:what if|what happens if|model|simulate|test)\s+(.+)$"#)
        let instruction = whatIf?[1] ?? s
        if instruction.localizedCaseInsensitiveContains(" and "),
            let single = try parseEdit(instruction)
        {
            return try preview(single, whatIf: whatIf != nil)
        }
        let chunks = instruction.replacingRegex(#"\s+(?:and then|and|then|plus)\s+|;\s*|,\s+(?!\d)"#, with: "\n")
            .split(separator: "\n").map(String.init)
        var changes = [Change]()
        for chunk in chunks {
            guard let edit = try parseEdit(chunk) else { return nil }
            changes += edit
        }
        if !chunks.isEmpty { return try preview(changes, whatIf: whatIf != nil) }
        return nil
    }

    private func parseEdit(_ s: String) throws -> [Change]? {
        let amount = Quantity.expression
        let command =
            #"(?:(?:set|change|update|make|assume|use|take|move|put|switch|adjust|bump|raise|increase|cut|reduce|decrease|lower|drop|lift|add|trim|grow)\s+)?"#
        if let m = s.capture(
            #"^(?:(?:move|take|push|bring|nudge|adjust) )?(?:the )?(.+?)\s+(up|down)(?: by)?\s+("# + amount + ")$"),
            let q = Quantity(m[3]), !model.candidates(m[1], editable: false, context: context).isEmpty
        {
            let up = m[2].lowercased() == "up"
            let mode: EditMode = q.unit == "%" ? (up ? .scaleUp : .scaleDown) : (up ? .add : .subtract)
            return try model.edits(target: m[1], amount: q, mode: mode, context: context)
        }
        if let parts = s.capture(
            "^(" + command + ")" + #"(?:the )?(.+?)\s+from\s+("# + amount + #")\s+to\s+("# + amount + ")$"),
            let old = Quantity(parts[3]), let new = Quantity(parts[4])
        {
            return try model.edits(target: parts[2], amount: new, mode: .set, context: context, expected: old)
        }
        if let m = s.capture(#"^(?:knock|take|shave|trim)\s+("# + amount + #")\s+off\s+(?:the )?(.+)$"#),
            let n = Quantity(m[1])
        {
            return try model.edits(
                target: m[2], amount: n, mode: n.unit == "%" ? .scaleDown : .subtract, context: context)
        }
        if let m = s.capture(#"^(?:add|subtract)\s+("# + amount + #")\s+(?:to|from)\s+(.+)$"#), let n = Quantity(m[1]) {
            return try model.edits(
                target: m[2], amount: n, mode: s.lowercased().hasPrefix("add") ? .add : .subtract, context: context)
        }
        let pattern =
            "^(" + command + ")"
            + #"(?:the )?(.+?)\s*(\s+to\s+|\s+at\s+|\s+by\s+|\s+is\s+|\s+of\s+|\s+goes to\s+|\s+was\s+|\s+rises by\s+|\s+falls by\s+|=|\+|\s+-\s*|\s+)\s*("#
            + amount + ")$"
        guard let m = s.capture(pattern), let quantity = Quantity(m[4]), !m[2].isEmpty else { return nil }
        let verb = m[1].lowercased()
        let join = m[3].lowercased()
        let target = m[2].replacingRegex(#"^(?:my |our |cell )"#, with: "")
        let up =
            ["raise", "increase", "bump", "lift", "add", "grow"].contains(verb) || ["+", "rises by"].contains(join)
        let down =
            ["cut", "reduce", "decrease", "lower", "drop", "trim"].contains(verb) || ["-", "falls by"].contains(join)
        if join == "by" && !up && !down { return nil }
        if verb.isEmpty && join.isEmpty && model.candidates(target, editable: true, context: context).isEmpty {
            return nil
        }
        if model.candidates(target, editable: false, context: context).isEmpty { return nil }
        var mode = EditMode.set
        if (up || down) && !["to", "at", "="].contains(join) {
            if quantity.value < 0 { throw LedgerError("Use a positive amount with a directional change.") }
            let relative = quantity.unit == "%"
            mode = down ? (relative ? .scaleDown : .subtract) : (relative ? .scaleUp : .add)
        }
        return try model.edits(target: target, amount: quantity, mode: mode, context: context)
    }
    public func inputs(matching term: String = "", limit: Int = 250) -> Response {
        var rows = [OutputRow]()
        var visited = Set<Ref>()
        let filter = term.trimmingCharacters(in: .whitespacesAndNewlines)
        let priority = Set(
            book.order.filter { name in
                let s = cleanLabel(name)
                return ["input", "assumption", "driver", "parameter"].contains { s.contains($0) }
            })
        let metrics = Metric.allCases.flatMap { model.metrics[$0] ?? [] }
        let all = book.refs
        let candidates =
            metrics.filter { priority.contains($0.sheet) } + all.filter { priority.contains($0.sheet) } + metrics + all
        var count = 0
        for ref in candidates where visited.insert(ref).inserted {
            if Task.isCancelled { break }
            let cell = book[ref]
            guard cell.formula == nil, cell.value.number != nil,
                let uses = model.graph.outputs[ref], !uses.isEmpty
            else { continue }
            if !filter.isEmpty && !ref.description.localizedCaseInsensitiveContains(filter)
                && !book.label(ref).localizedCaseInsensitiveContains(filter)
            {
                continue
            }
            count += 1
            guard rows.count < limit else { continue }
            let label = book.label(ref)
            let native = model.isNativeModel && ref.sheet == "Assumptions"
            let period = native && ref.address.col == 4 ? "" : book.forecastYear(ref).map { " · \($0)" } ?? ""
            let driver =
                native && (32...34).contains(ref.address.row)
                ? "Revenue growth · " : native && (37...39).contains(ref.address.row) ? "EBIT margin · " : ""
            let title = label.isEmpty ? ref.description : driver + label + period
            rows.append(OutputRow(title, "Used by \(uses.count) formulas", value: cell.displayed, ref: ref))
        }
        return Response(
            "Model inputs",
            "\(count.formatted()) numeric inputs feed formulas."
                + (count > limit ? " First \(limit) shown. Type a name or address to narrow the search." : ""),
            rows: rows, path: ["Trace source cells"])
    }
    public func summary() -> Response {
        let rows = book.order.map { name in
            let sheet = book.sheets[name]!
            let formulas = sheet.cells.values.filter { $0.formula != nil }.count
            return OutputRow(
                name,
                "\(sheet.cells.count.formatted()) cells" + (sheet.hidden ? " · Hidden" : "")
                    + (sheet.protected ? " · Protected" : ""), value: "\(formulas.formatted()) formulas")
        }
        return Response(
            book.name, "\(book.order.count) sheets. \(book.formulaCount.formatted()) formulas.", rows: rows,
            path: ["Read workbook"])
    }
    public func search(_ text: String) -> Response {
        let term = text.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        var rows = [OutputRow]()
        var seen = Set<Ref>()
        for ref in model.candidates(term, editable: false) + book.refs where seen.insert(ref).inserted {
            let cell = book[ref]
            guard
                cell.content.localizedCaseInsensitiveContains(term)
                    || cell.value.string.localizedCaseInsensitiveContains(term)
                    || ref.description.localizedCaseInsensitiveContains(term)
                    || book.label(ref).localizedCaseInsensitiveContains(term)
            else { continue }
            let label = cell.formula == nil && cell.value.number == nil ? cell.value.string : book.label(ref)
            rows.append(
                .init(
                    label.isEmpty ? ref.description : label, cell.formula ?? "",
                    value: cell.value.number != nil ? cell.displayed : "", ref: ref))
            if rows.count == 150 { break }
        }
        return Response(
            "Find “\(term)”", rows.count == 150 ? "First 150 matches" : "\(rows.count) matches", rows: rows,
            path: ["Search values and formulas"])
    }
    private func display(_ range: Block) throws -> Response {
        let refs = try range.refs(limit: 500)
        let numbers = refs.compactMap { book[$0].value.number }
        let summary =
            numbers.isEmpty
            ? "\(refs.count) cells"
            : "\(numbers.count) numbers. Sum \(pretty(numbers.reduce(0,+))). Average \(pretty(numbers.reduce(0,+)/Double(numbers.count)))."
        let rows = refs.map { r in OutputRow(r.description, book[r].formula ?? "", value: book[r].displayed, ref: r) }
        return Response(range.description, summary, rows: rows, path: ["Read range"])
    }
    private func cases() throws -> Response {
        let selector = Ref("Assumptions", .init(5, 4))
        var rows = [OutputRow]()
        for (i, name) in ["Base", "Downside", "Upside"].enumerated() {
            var scenario = book
            scenario[selector] = book[selector].withNumber(Double(i + 1))
            let engine = FormulaEngine(scenario, prepared: model.prepared)
            guard let price = engine.value(Ref("Valuation", .init(6, 4)))?.number,
                let ev = engine.value(Ref("Valuation", .init(18, 4)))?.number
            else {
                throw LedgerError("Resolve the valuation errors before comparing cases.")
            }
            rows.append(OutputRow(name, "Enterprise value $\(pretty(ev))m", value: "$\(pretty(price))", ref: selector))
        }
        return Response(
            "Scenario comparison", "Value per share in USD. The active case is unchanged.", rows: rows,
            path: ["Read case selector", "Evaluate each case locally"])
    }
    public func sensitivity(target: String, low: Quantity, high: Quantity, output: String) throws -> Response {
        let input = try model.resolve(target, editable: true, context: context)[0]
        guard book[input].formula == nil, book[input].value.number != nil, high.value > low.value,
            low.unit == high.unit
        else { throw LedgerError("Choose one numeric input and two increasing values with matching units.") }
        let low = try model.inWorkbookUnits(low, input)
        let high = try model.inWorkbookUnits(high, input)
        let choices = model.graph.walk(from: [input], downstream: true)
        let selected: Ref?
        if output.isEmpty {
            selected = (watch + model.watch).first(where: { choices.contains($0) }) ?? choices.last
        } else {
            selected = try model.resolve(output, context: context)[0]
        }
        guard let result = selected, choices.contains(result) else {
            throw LedgerError("Choose an output that depends on \(input).")
        }
        var rows = [OutputRow]()
        for i in 0...4 {
            let number = low.value + (high.value - low.value) * Double(i) / 4
            var changed = book
            changed[input] = book[input].withNumber(number)
            let calc = FormulaEngine(changed, prepared: model.prepared)
            guard let value = calc.value(result) else {
                throw LedgerError("This output needs Excel to recalculate. Try a simpler result cell.")
            }
            let key = pretty(number, percent: book[input].percent || low.unit == "%", places: 4)
            let text = value.number.map { pretty($0, percent: book[result].percent, places: 4) } ?? value.string
            rows.append(.init(key, "", value: text, ref: input))
        }
        return Response(
            "Sensitivity", "\(target) at \(input) → \(book.label(result)) at \(result). No edits applied.", rows: rows,
            path: ["Trace dependencies", "Calculate five scenarios"], context: input)
    }

    public func solve(output: String, goal: Double, input: String) throws -> Response {
        let x = try model.resolve(input, editable: true, context: context)[0]
        let y = try model.resolve(output, context: context)[0]
        guard let original = book[x].value.number, book[x].formula == nil,
            model.graph.walk(from: [x], downstream: true).contains(y)
        else {
            throw LedgerError("Choose an input that drives the target formula.")
        }
        func delta(_ n: Double) -> Double? {
            var copy = book
            copy[x] = book[x].withNumber(n)
            guard let answer = FormulaEngine(copy, prepared: model.prepared).value(y)?.number else { return nil }
            return answer - goal
        }
        var solutions = [Double]()
        let isRate = book[x].percent || Metric.match(book.label(x))?.rate == true
        let scale = isRate ? 0.01 : max(1, abs(original) * 0.1)
        var points = [original]
        for i in -5...11 {
            let step = pow(2, Double(i)) * scale
            points += [original - step, original + step]
        }
        var previous: (Double, Double)?
        for point in points.sorted() where !isRate || (-0.99...1).contains(point) {
            guard let diff = delta(point) else {
                previous = nil
                continue
            }
            if abs(diff) < 1e-8 { solutions.append(point) }
            if let (prior, d) = previous, d.sign != diff.sign {
                var l = prior
                var h = point
                for _ in 0..<60 {
                    let m = (l + h) / 2
                    guard let test = delta(m) else { break }
                    if abs(test) <= max(1e-8, abs(goal) * 1e-9) {
                        solutions.append(m)
                        break
                    }
                    if test.sign == d.sign { l = m } else { h = m }
                }
            }
            previous = (point, diff)
        }
        guard let n = solutions.min(by: { abs($0 - original) < abs($1 - original) }) else {
            throw LedgerError("No verified solution nearby. Check the target, input or unsupported Excel functions.")
        }
        var reply = try preview([Change(x, book[x], book[x].withNumber(n), "Solve \(y) for \(pretty(goal,places:5))")])
        reply.title = "Goal seek"
        reply.text =
            "The nearest solution found sets \(x) to \(pretty(n,percent:isRate,places:6)) for a target of \(pretty(goal)) at \(y)."
        reply.path = ["Trace \(y)", "Find a solution", "Verify target"]
        return reply
    }
}
