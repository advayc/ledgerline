import Foundation

/// Each delta is the change in the same output after one more input is
/// switched to its current value. This is an ordered bridge, not an estimate
/// of each variable's isolated or causal effect.
struct Attribution {
    let output: Ref
    let before: Double
    let after: Double
    let steps: [Ref: Double]

    func format(_ n: Double, in model: ModelIndex, signed: Bool) -> String {
        let percent = model.book[output].percent
        let money = model.isNativeModel && output == Ref("Valuation", Address(6, 4))
        let places = !signed || abs(n) >= 0.01 ? 2 : 5
        let sign = n < 0 ? "−" : signed && n > 0 ? "+" : ""
        if signed && percent {
            return sign + pretty(abs(n) * 100, places: places) + " pp"
        }
        return sign + (money ? "$" : "") + pretty(abs(n), percent: percent, places: places)
    }
}

extension ModelIndex {
    /// Rebuild a comparable output only when the entire formula path is known
    /// and identical. Never allocate the effect of an equation change to a driver.
    func attribution(from old: Workbook, changed: [Ref], watching: [Ref]) -> Attribution? {
        guard !changed.isEmpty, changed.count <= 500, !book.partial, !old.partial,
            book.limit == nil, old.limit == nil, old.date1904 == book.date1904, old.order == book.order
        else { return nil }
        let changedSet = Set(changed)
        let outputs = watching.isEmpty ? watch : watching
        for output in outputs.prefix(5) {
            guard book[output].formula != nil, !changedSet.contains(output),
                !graph.truncated.contains(output), !graph.cycles.contains(output)
            else { continue }
            let path = graph.walk(from: [output], downstream: false, limit: 6501)
            guard !path.isEmpty, path.count <= 6500 else { continue }
            let relevant = Set(path)
            let drivers = changed.filter { relevant.contains($0) }
            guard !drivers.isEmpty, drivers.count <= 24,
                relevant.isDisjoint(with: graph.cycles), relevant.isDisjoint(with: graph.truncated)
            else { continue }
            let sheets = Set(drivers.map(\.sheet)).union([output.sheet])
            guard sheets.allSatisfy({ book.headerUnits($0) == old.headerUnits($0) }),
                drivers.allSatisfy({ ref in
                    let a = old[ref]
                    let b = book[ref]
                    return a.formula == nil && b.formula == nil
                        && a.value.number != nil && b.value.number != nil
                        && a.percent == b.percent && book.hasLabel(ref, matching: old)
                })
            else { continue }
            // Live Excel does not always expose workbook names. If they differ,
            // verify the resolved references formula by formula.
            if book.names != old.names {
                let identical = (path + [output]).allSatisfy { ref in
                    guard let f = book[ref].formula else { return true }
                    return FormulaRefs.blocks(f, on: ref.sheet, in: book)
                        == FormulaRefs.blocks(f, on: ref.sheet, in: old)
                }
                if !identical { continue }
            }

            // Reuse the already parsed CURRENT formulas only after certifying
            // that every changed item upstream of the output is a numeric input.
            var run = book
            for ref in drivers { run[ref] = old[ref] }
            func result(_ scenario: Workbook) -> Double? {
                FormulaEngine(scenario, prepared: prepared).value(output)?.number
            }
            func agrees(_ value: Double, _ cell: Cell) -> Bool {
                if cell.value == .blank { return true }
                guard let cached = cell.value.number else { return false }
                return abs(value - cached) <= max(1e-6, abs(value) * 1e-7)
            }
            guard let start = result(run), agrees(start, old[output]) else { continue }
            var previous = start
            var steps: [Ref: Double] = [:]
            for driver in drivers {
                run[driver] = book[driver]
                guard let next = result(run), (next - previous).isFinite else { break }
                steps[driver] = next - previous
                previous = next
            }
            guard steps.count == drivers.count, agrees(previous, book[output]),
                (previous - start).isFinite,
                steps.values.contains(where: { abs($0) > 1e-10 })
            else { continue }
            return Attribution(output: output, before: start, after: previous, steps: steps)
        }
        return nil
    }
}
