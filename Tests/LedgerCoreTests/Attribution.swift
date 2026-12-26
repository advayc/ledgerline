import Foundation
import Testing

@testable import LedgerCore

@Test func reconcilePriceAndOtherWatchedOutputs() throws {
    let earlier = try DCF().workbook()
    let edits = try #require(
        try Commands(ModelIndex(earlier)).direct(
            "Set WACC to 10% and set 2028 revenue growth to 6%")?.preview?.changes)
    let revised = FormulaEngine(try earlier.applying(edits)).recalculated()
    let current = ModelIndex(revised)
    let price = try #require(revised.ref("Valuation!D6"))
    let ev = try #require(revised.ref("Valuation!D18"))
    let drivers = edits.map(\.ref).sorted()
    let result = try #require(current.attribution(from: earlier, changed: drivers, watching: []))
    #expect(result.output == price)
    #expect(result.steps.count == 2)
    #expect(result.steps.values.allSatisfy { $0 < 0 })
    let start = try #require(earlier[price].value.number)
    let end = try #require(revised[price].value.number)
    #expect(abs(start + result.steps.values.reduce(0, +) - end) < 1e-9)
    let comparison = current.differences(from: earlier)
    #expect(comparison.rows.count == 2)
    #expect(comparison.rows.allSatisfy { $0.value.hasPrefix("−$") })
    #expect(comparison.text.contains("$30.83"))
    let custom = try #require(current.attribution(from: earlier, changed: drivers, watching: [ev]))
    #expect(custom.output == ev)
    #expect(abs(custom.after - custom.before - (end - start) * 65) < 1e-6)
    #expect(current.differences(from: earlier, watch: [ev]).text.contains("Enterprise value"))
}

@Test func explainOnlyMatchedModels() throws {
    func make(_ a: Double, _ b: Double) -> Workbook {
        var sheet = Sheet("DCF")
        sheet["A1"] = Cell(.text("Launch rate"))
        sheet["B1"] = Cell(.number(a), percent: true)
        sheet["A2"] = Cell(.text("Conversion"))
        sheet["B2"] = Cell(.number(b), percent: true)
        sheet["A3"] = Cell(.text("Overall rate"))
        sheet["B3"] = Cell(.number(a * b), formula: "=B1*B2", percent: true)
        return Workbook("Model", sheets: [sheet])
    }
    let before = make(0.10, 0.20)
    let after = make(0.30, 0.40)
    let output = try #require(after.ref("B3"))
    let index = ModelIndex(after)
    let response = index.differences(from: before, watch: [output])
    #expect(response.text.contains("2% to 12% (+10 pp)"))
    #expect(response.rows.map(\.value) == ["+4 pp", "+6 pp"])
    var changed = before
    changed.sheets["DCF"]?["B3"].formula = "=B2*B1"
    #expect(!index.differences(from: changed, watch: [output]).text.contains("moved from"))
    changed = before
    changed[output].value = .number(99)
    #expect(!index.differences(from: changed, watch: [output]).text.contains("moved from"))
    changed = before
    changed.sheets["DCF"]?["B1"].percent = false
    #expect(!index.differences(from: changed, watch: [output]).text.contains("moved from"))
    changed = before
    changed.sheets["DCF"]?["A1"].value = .text("Sales growth")
    #expect(!index.differences(from: changed, watch: [output]).text.contains("moved from"))
    var clipped = after
    clipped.limit = Block("B1", defaultSheet: "DCF")
    clipped.partial = true
    clipped.sheets["DCF"]?.cells = [Address(1, 2): after[after.ref("B1")!]]
    let scoped = ModelIndex(clipped).differences(from: before, watch: [output])
    #expect(scoped.rows.count == 1)
    #expect(scoped.rows.first?.ref?.description == "DCF!B1")
    #expect(scoped.text.contains("Only the connected range"))
}
