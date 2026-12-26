import Foundation
import Testing

@testable import LedgerCore

private func sample() throws -> Workbook { try ExcelFile(data: DCF().excelData()).book }

@Test func ratesAndAmounts() throws {
    let book = try sample()
    let cmd = Commands(ModelIndex(book))
    for (request, expected) in [
        ("Raise WACC by 50 bps", 0.1), ("what if discount rate rises by 20 bp?", 0.097),
        ("Move the hurdle rate up 50 basis points", 0.1), ("shave 30 bps off the discount rate", 0.092),
        ("Set WACC to 8.25%", 0.0825), ("Assumptions!D17 = 0.11", 0.11),
        ("Increase WACC by 10%", 0.1045), ("decrease WACC by 0.5 percentage points", 0.09),
        ("change WACC from 9.5% to 10%", 0.1), ("could you please set whack to 8 per cent?", 0.08),
    ] {
        let answer = try #require(try cmd.direct(request), "\(request)")
        let preview = try #require(answer.preview)
        #expect(!preview.blocked)
        #expect(preview.changes.count == 1)
        #expect(preview.changes[0].ref.description == "Assumptions!D17")
        #expect(abs((preview.changes[0].after.value.number ?? .nan) - expected) < 1e-10, "\(request)")
        #expect(preview.effects.first?.ref.description == "Valuation!D6")
        #expect(preview.dependentCount > 60)
    }
    let change = try #require(try cmd.direct("Set WACC to 9% and terminal growth to 3%")?.preview)
    #expect(change.changes.count == 2)
    #expect(!change.blocked)
    #expect(try cmd.direct("set WACC to 1%")?.preview?.blocked == true)
    #expect(try cmd.direct("set diluted shares to 0")?.preview?.blocked == true)
    #expect(try cmd.direct("set WACC to 9% and do a different thing") == nil)
    #expect(throws: LedgerError.self) { _ = try cmd.direct("set WACC to 9") }
    #expect(throws: LedgerError.self) { _ = try cmd.direct("change WACC from 8% to 9%") }
    #expect(throws: LedgerError.self) { _ = try cmd.direct("set WACC to 9% and WACC to 8%") }
    #expect(throws: LedgerError.self) { _ = try cmd.direct("set Forecast!F11 to 100") }
    #expect(try cmd.direct("set Assumptions!D9 to $1,250")?.preview?.changes.first?.after.value.number == 1250)
}

@Test func existingWorkbookAndContext() throws {
    var s = Sheet("Working Model")
    s["B2"] = Cell(.text("Weighted average cost of capital"))
    s["C2"] = Cell(.number(0.08), percent: true)
    s["B3"] = Cell(.text("Perpetual growth rate"))
    s["C3"] = Cell(.number(0.03), percent: true)
    s["B4"] = Cell(.text("Fair value per share"))
    s["C4"] = Cell(.number(200), formula: "=10/(C2-C3)")
    var book = Workbook("Existing.xlsx", sheets: [s])
    let input = try #require(book.ref("C2"))
    book.selection = book.block("C2")
    let m = ModelIndex(book)
    let cmd = Commands(m, context: input)
    #expect(try cmd.direct("set it to 9%")?.preview?.changes.first?.ref == input)
    #expect(try cmd.direct("raise selected cell by 50 bp")?.preview?.changes.first?.ref == input)
    #expect(try cmd.direct("what depends on WACC")?.rows.first?.ref == book.ref("C4"))
    #expect(try cmd.direct("trace value per share")?.rows.count == 2)
    #expect(try cmd.direct("set terminal growth to 10%")?.preview?.blocked == true)
    #expect(try cmd.direct("set discount rate to 9%")?.preview?.effects.first?.after == "166.67")
    book.sheets["Working Model"]?["D2"] = Cell(.number(0.1))
    #expect(throws: LedgerError.self) { _ = try Commands(ModelIndex(book)).direct("set WACC to 7%") }
    book.limit = book.block("C2")
    #expect(FormulaEngine(book).value(book.ref("C4")!) == nil)
    #expect(throws: LedgerError.self) { _ = try Commands(ModelIndex(book)).direct("set D2 to 8%") }
    book.limit = nil
    book.sheets["Working Model"]?.protected = true
    #expect(throws: LedgerError.self) { _ = try Commands(ModelIndex(book)).direct("set C2 to 7%") }
}

@Test func compareAndSolve() throws {
    let book = try sample()
    let m = ModelIndex(book)
    let cmd = Commands(m)
    let result = try #require(try cmd.direct("solve price per share to $35 by changing WACC")?.preview)
    let price = try #require(FormulaEngine(result.projected).value(book.ref("Valuation!D6")!)?.number)
    #expect(abs(price - 35) < 1e-6)
    #expect(result.changes.count == 1)
    let sensitivity = try #require(try cmd.direct("sensitivity WACC from 8% to 12% for price per share"))
    #expect(sensitivity.rows.count == 5)
    let rows = try #require(try cmd.direct("compare scenarios")?.rows)
    #expect(rows.count == 3)
    #expect(rows[0].value == "$30.83")
    let report = ModelIndex(result.projected).differences(from: book)
    #expect(report.rows.count == 1)
    #expect(report.rows[0].ref == book.ref("Assumptions!D17"))
    let downside = try #require(try cmd.direct("switch to bear case")?.preview?.projected)
    let curves = try #require(try Commands(ModelIndex(downside)).direct("set revenue growth to 6%")?.preview?.changes)
    #expect(curves.count == 5)
    #expect(curves.allSatisfy { $0.ref.address.row == 33 })
}

@Test func matchingInLiveTemplateWithoutDefinedNames() throws {
    var book = try sample()
    book.names.removeAll()
    let cmd = Commands(ModelIndex(book))
    #expect(try cmd.direct("set WACC to 9%")?.preview?.changes.first?.ref.description == "Assumptions!D17")
    #expect(try cmd.direct("set revenue growth to 8%")?.preview?.changes.count == 5)
    #expect(try cmd.direct("set operating margin to 20%")?.preview?.changes.count == 5)
    #expect(try cmd.direct("set exit multiple to 12x")?.preview?.changes.first?.ref.description == "Assumptions!D19")
    #expect(try cmd.direct("set cash to 99")?.preview?.changes.first?.ref.description == "Assumptions!D10")
}

@Test func editsViaGuidedPlanHaveFixedUnits() throws {
    #expect(
        LocalAgent.quantities("Lower Assumptions!D17 by 50 basis points and set C5 to 9.2%") == [
            "50 basis points", "9.2%",
        ])
    #expect(
        try LocalAgent.explicitOperation(
            "Move the hurdle rate up 50 basis points", raw: "50 basis points", guess: "set") == "raise")
    #expect(try LocalAgent.explicitOperation("Lower it to 9%", raw: "9%", guess: "cut") == "set")
    #expect(try LocalAgent.explicitOperation("Pull back WACC by 25 bp", raw: "25 bp", guess: "raise") == "cut")
    #expect(throws: LedgerError.self) {
        _ = try LocalAgent.explicitOperation("Move it by 50 bps", raw: "50 bps", guess: "raise")
    }
}

@Test func prefillDCF() throws {
    let x = try #require(
        try DCF.request(
            "Build a seven-year DCF for Swift Tools with revenue of $1.2 billion, revenue growth of 8%, WACC 10%, terminal growth 3%, EBIT margin 22%, tax 21%, cash 100m and debt 300m"
        ))
    #expect(x.company == "Swift Tools")
    #expect(x.years == 7)
    #expect(x.revenue == 1200)
    #expect(x.growth == 0.08)
    #expect(x.wacc == 0.1)
    #expect(x.terminal == 0.03)
    #expect(x.ebitMargin == 0.22)
    #expect(x.tax == 0.21)
    #expect(x.cash == 100)
    #expect(x.debt == 300)
    let y = try #require(
        try DCF.request(
            "Create a DCF for First Co with a 12x exit multiple, $1,500m revenue, 8.5% WACC and 6% sales growth"))
    #expect(y.useExit)
    #expect(y.multiple == 12)
    #expect(y.revenue == 1500)
    #expect(y.wacc == 0.085)
    #expect(y.growth == 0.06)
    #expect(try DCF.request("Check forecast") == nil)
}
