import Foundation

extension Workbook {
    /// Look for a horizontal FY header. A matching neighbour avoids mistaking
    /// an isolated number in a financial statement for a calendar year.
    func forecastYear(_ ref: Ref) -> Int? {
        let a = ref.address
        guard a.row > 1, let sheet = sheets[ref.sheet] else { return nil }
        func year(_ a: Address) -> Int? {
            guard let raw = sheet.cells[a]?.value else { return nil }
            if let n = raw.number, n.rounded() == n, (1900...2200).contains(n) { return Int(n) }
            if let n = raw.number, n >= 10000 { return dateHeaderYear(Ref(ref.sheet, a)) }
            if case .text(let s) = raw, s.count < 20,
                let parts = s.capture(#"^(?:FY\s*)?((?:19|20|21)\d\d)(?:\s*[AEFP])?$"#)
            {
                return Int(parts[1])
            }
            return nil
        }
        for row in stride(from: a.row - 1, through: max(1, a.row - 64), by: -1) {
            let header = Address(row, a.col)
            guard let y = year(header) else { continue }
            if a.col > 1, case .text(let label) = sheet.cells[header.offset(0, -1)]?.value,
                ["base year", "fiscal year", "year ending"].contains(cleanLabel(label))
            {
                return y
            }
            if year(header.offset(0, -1)) == y - 1 || year(header.offset(0, 1)) == y + 1
                || year(header.offset(0, 1)) == y - 1 || year(header.offset(0, -1)) == y + 1
            {
                return y
            }
        }
        return nil
    }

    func headerUnits(_ sheet: String) -> Set<String> {
        var units = Set<String>()
        guard let page = sheets[sheet] else { return [] }
        for (a, cell) in page.cells where a.row <= 12 && a.col <= 16 && cell.formula == nil {
            guard case .text(let text) = cell.value else { continue }
            let words = Set(cleanLabel(text).split(separator: " ").map(String.init))
            units.formUnion(words.intersection(["usd", "cad", "eur", "gbp", "jpy", "aud", "inr", "cny", "chf", "hkd"]))
            if !words.isDisjoint(with: ["thousands", "thousand", "000s"]) { units.insert("thousands") }
            if !words.isDisjoint(with: ["millions", "million", "mm"]) { units.insert("millions") }
            if !words.isDisjoint(with: ["billions", "billion", "bn"]) { units.insert("billions") }
        }
        return units
    }

    func hasLabel(_ ref: Ref, matching earlier: Workbook) -> Bool {
        let a = cleanLabel(label(ref))
        let b = cleanLabel(earlier.label(ref))
        return !a.isEmpty && a == b && forecastYear(ref) == earlier.forecastYear(ref)
    }
}

extension ModelIndex {
    func periodTarget(_ text: String) -> (label: String, year: Int)? {
        let year = #"(?:FY\s*)?((?:19|20|21)\d\d)(?:[AEFP])?"#
        if let parts = text.capture("^" + year + #"\s+(.+)$"#), let n = Int(parts[1]) {
            return (parts[2], n)
        }
        if let parts = text.capture(#"^(.+?)\s+(?:(?:in|for|at)\s+)?"# + year + "$"), let n = Int(parts[2]) {
            return (parts[1], n)
        }
        return nil
    }

    /// Same-layout updates only. A rolling period, row insertion, renamed
    /// driver, mismatch in scale, or formula conversion needs a human decision.
    public func importInputs(from other: Workbook, watch: [Ref] = []) throws -> Response {
        var changes = [Change]()
        var skipped = 0
        var exclusions = [OutputRow]()
        guard book.limit == nil else {
            throw LedgerError("Connect a sheet or the full workbook to compare input layouts.")
        }
        guard book.date1904 == other.date1904 else {
            throw LedgerError("The files use different Excel date systems. Check forecast periods before importing.")
        }
        guard book.order.contains(where: { other.sheets[$0] != nil }) else {
            throw LedgerError("No worksheet names match. Choose another version of the same model.")
        }
        let otherGraph = DependencyGraph(other)
        let unitMismatch = Set(book.order.filter { book.headerUnits($0) != other.headerUnits($0) })
        for ref in book.refs {
            let old = book[ref]
            let new = other[ref]
            guard old.formula == nil, let value = old.value.number,
                graph.outputs[ref]?.isEmpty == false, !old.sameInput(as: new)
            else { continue }
            func skip(_ reason: String) {
                skipped += 1
                if exclusions.count < 25 {
                    exclusions.append(.init("Skipped · \(reason)", book.label(ref), ref: ref))
                }
            }
            guard new.formula == nil, let replacement = new.value.number, replacement.isFinite else {
                skip("No matching numeric input")
                continue
            }
            if almostEqual(value, replacement) { continue }
            guard book.hasLabel(ref, matching: other) else {
                skip("Label or period changed")
                continue
            }
            guard !old.special, !new.special, let sheet = book.sheets[ref.sheet],
                !sheet.hidden, !sheet.protected, other.sheets[ref.sheet]?.hidden == false,
                !sheet.restricted.contains(where: { $0.contains(ref) })
            else {
                skip("Hidden or protected range")
                continue
            }
            guard !unitMismatch.contains(ref.sheet), old.percent == new.percent,
                !(value.rounded() == value && replacement.rounded() == replacement && (1900...2200).contains(value)
                    && (1900...2200).contains(replacement))
            else {
                skip("Check units or period")
                continue
            }
            // Require at least one unchanged dependent formula. It provides
            // evidence the cell still plays the same role in the other model.
            let links = Set(otherGraph.outputs[ref] ?? [])
            guard
                (graph.outputs[ref] ?? []).contains(where: {
                    links.contains($0) && book[$0].formula == other[$0].formula
                })
            else {
                skip("Different downstream formulas")
                continue
            }
            let label = book.label(ref)
            changes.append(Change(ref, old, old.withNumber(replacement), label + " · " + other.name))
        }
        guard changes.count <= 200 else {
            throw LedgerError(
                "Found \(changes.count) updated inputs. Limit the comparison to one Excel sheet or use a smaller update."
            )
        }
        let count = changes.count
        let review = changes.isEmpty ? nil : try preview(changes, watch: watch)
        return Response(
            count > 0 ? "Review updated inputs" : "No aligned input changes",
            "\(count) matching input\(count == 1 ? "" : "s") from \(other.name). \(skipped) skipped. Check units and periods before applying."
                + (skipped > exclusions.count ? " Showing the first \(exclusions.count) exclusions." : ""),
            rows: exclusions, preview: review,
            path: ["Match addresses and labels", "Compare periods and references", "Check updated model"])
    }

    /// Matching comparable years and a repeated row label makes it possible
    /// to ask for a single forecast year without naming a spreadsheet column.
    func explicitYear(_ raw: String, editable: Bool, context: Ref?) -> [Ref]? {
        guard let term = periodTarget(raw), term.label.count < raw.count else { return nil }
        let choices = candidates(term.label, editable: editable, context: context)
        guard !choices.isEmpty else { return nil }
        return choices.filter { book.forecastYear($0) == term.year }
    }
}
