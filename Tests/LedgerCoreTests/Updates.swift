import Foundation
import Testing

@testable import LedgerCore

@Test func scaledInputsMatchWorkbookHeaders() throws {
    let index = try ModelIndex(DCF().workbook())
    let cmd = Commands(index)
    for (request, value) in [
        ("Set revenue to $1.25 billion", 1250.0), ("Set cash to 500k", 0.5),
        ("Set cash and cash equivalents to 120m", 120.0), ("Set shares to 75 million", 75.0),
        ("Raise revenue by 100m", 1100.0), ("Set revenue from 1bn to $950 million", 950.0),
        ("Set debt to 325 mm", 325.0),
    ] {
        let change = try #require(try cmd.direct(request)?.preview?.changes.first, "\(request)")
        #expect(change.after.value.number == value, "\(request)")
    }
    #expect(throws: LedgerError.self) { _ = try cmd.direct("set WACC to 2 million") }
    #expect(throws: LedgerError.self) { _ = try cmd.direct("raise cash by 25 bps") }
    #expect(throws: LedgerError.self) { _ = try cmd.direct("take -30 bp off WACC") }
    var sheet = Sheet("Figures")
    sheet["B1"] = Cell(.text("USD thousands"))
    sheet["B5"] = Cell(.text("Revenue"))
    sheet["C5"] = Cell(.number(12500))
    sheet["D5"] = Cell(.number(12.5), formula: "=C5/1000")
    let set = try ModelIndex(Workbook("Test", sheets: [sheet])).edits(
        target: "revenue", amount: Quantity("2m")!, mode: .set)
    #expect(set.first?.after.value.number == 2000)
    sheet["B1"] = Cell(.text("USD"))
    #expect(throws: LedgerError.self) {
        _ = try Commands(ModelIndex(Workbook("Test", sheets: [sheet]))).direct("set revenue to 2m")
    }
}

@Test func restorePriorVersionWithoutGuessing() throws {
    let earlier = try DCF().workbook()
    let drill = try DCF().workbook(drill: true)
    let index = ModelIndex(drill)
    let report = index.differences(from: earlier)
    #expect(report.rows.count == 3)
    let proposals = report.rows.compactMap(\.change)
    #expect(proposals.count == 2)
    #expect(Set(proposals.map(\.ref.description)) == ["Forecast!F15", "Forecast!G16"])
    #expect(proposals.allSatisfy { earlier[$0.ref].formula == $0.after.formula })
    let preview = try index.preview(proposals)
    #expect(!preview.blocked)
    var wrong = earlier
    wrong.sheets["Forecast"]?["C16"].value = .text("Unrelated drivers")
    let next = index.differences(from: wrong)
    #expect(!next.rows.compactMap(\.change).contains(where: { $0.ref.description == "Forecast!G16" }))
    wrong.sheets["Forecast"]?["F15"].formula = "=WEBSERVICE(C15)"
    #expect(index.differences(from: wrong).rows.compactMap(\.change).isEmpty)
}

@Test func multipleCurrencyAndPeriodGuards() throws {
    let current = try DCF().workbook()
    var next = current
    next.sheets["Assumptions"]?["D10"].value = .number(60)
    next.sheets["Assumptions"]?["D8"].value = .number(2026)
    let m = ModelIndex(current)
    #expect(try m.importInputs(from: next).preview == nil)
    next.sheets["Assumptions"]?["D8"].value = .number(2025)
    #expect(try m.importInputs(from: next).preview?.changes.count == 1)
    next.sheets["Assumptions"]?["C7"].value = .text("Balances in CAD millions")
    #expect(try m.importInputs(from: next).preview == nil)
    let keys = LocalAgent.mentionedMetrics("What is operating cash flow in FY2029?")
    #expect(keys == [.operatingCashFlow])
    let refs = LocalAgent.evidenceRefs(
        "Explain unlevered free cash flow in FY2029", commands: Commands(m), report: m.audit())
    #expect(refs.first?.description == "Forecast!H19")
}
