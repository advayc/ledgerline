import AppKit
import Foundation
import Testing

@testable import LedgerCore

@MainActor private func event(_ source: String) throws -> NSAppleEventDescriptor {
    var problem: NSDictionary?
    let script = try #require(NSAppleScript(source: source))
    let result = script.executeAndReturnError(&problem)
    if let problem { throw LedgerError("Bad test fixture \(problem)") }
    return result
}

/// Exercise real Apple Event types without any Automation permission, user
/// workbook or running instance of Microsoft Excel. No tell commands are sent.
@Test @MainActor func liveSheetDecoding() throws {
    let reply = try event(
        """
        set rawData to {{"WACC", 0.095, 0.19}, {"Active", true, missing value}, {"Check", "#REF!", "=text"}}
        set expressions to {{"WACC", 0.095, "=D4*2"}, {"Active", true, missing value}, {"Check", "=#REF!", "=text"}}
        return {"Mac:Fixture.xlsx", "Fixture.xlsx", "Inputs", "C4:E6", {{"Inputs", "C4:E6", rawData, expressions, false, false}}, true, false}
        """)
    let book = try ExcelBridge.decode(reply, scope: .selection, expecting: "Mac:Fixture.xlsx")
    #expect(book.count == 8)
    #expect(book.formulaCount == 2)
    #expect(book.sheets["Inputs"]?["C4"].value == .text("WACC"))
    #expect(book.sheets["Inputs"]?["D4"].value == .number(0.095))
    #expect(book.sheets["Inputs"]?["E4"].formula == "=D4*2")
    #expect(book.sheets["Inputs"]?["D5"].value == .bool(true))
    #expect(book.sheets["Inputs"]?["E5"].empty == true)
    #expect(book.sheets["Inputs"]?["D6"].value == .error("#REF!"))
    #expect(book.sheets["Inputs"]?["E6"].formula == nil)
    #expect(book.sheets["Inputs"]?["E6"].value == .text("=text"))
    #expect(book.limit == book.block("C4:E6"))
    #expect(book.iteration)
    #expect(!book.manualCalculation)
    #expect(throws: LedgerError.self) { _ = try ExcelBridge.decode(reply, scope: .sheet, expecting: "Other.xlsx") }
    let single = try event(
        #"return {"n", "n", "Inputs", "B4", {{"Inputs", "B4", 123, 123, true, false}}, false, true}"#)
    let parsed = try ExcelBridge.decode(single, scope: .selection)
    #expect(parsed.sheets["Inputs"]?["B4"].value == .number(123))
    #expect(parsed.sheets["Inputs"]?.protected == true)
    #expect(parsed.manualCalculation)
}

@Test @MainActor func incorrectEventScope() throws {
    let wrong = try event(#"return {"id", "n", "Data", "C1", {{"Data", "D1", 15, 15, false, false}}, false, false}"#)
    #expect(throws: LedgerError.self) { _ = try ExcelBridge.decode(wrong, scope: .selection) }
    let broken = try event(
        #"return {"id", "n", "Data", "D1:E2", {{"Data", "D1:E2", 15, 15, false, false}}, false, false}"#)
    #expect(throws: LedgerError.self) { _ = try ExcelBridge.decode(broken, scope: .workbook) }
    let duplicate = try event(
        #"return {"id", "n", "Data", "D1", {{"Data", "D1", 15, 15, false, false}, {"data", "D1", 2, 2, false, false}}, false, false}"#
    )
    #expect(throws: LedgerError.self) { _ = try ExcelBridge.decode(duplicate, scope: .workbook) }
}

@Test @MainActor func bridgeCompilesWhenExcelIsPresent() throws {
    if NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.Excel") != nil {
        _ = try ExcelBridge()
    }
}

@Test func groundingShowsSourceFormulas() throws {
    let sample = try DCF().workbook()
    let m = ModelIndex(sample)
    let refs = LocalAgent.evidenceRefs(
        "Tell me which cells drive the implied value per share and why", commands: Commands(m), report: m.audit())
    let chain = refs.map(\.description)
    #expect(chain.first == "Valuation!D6")
    #expect(chain.contains("Valuation!D24"))
    #expect(chain.contains("Valuation!D25"))
    #expect(LocalAgent.mentionedMetrics("What needs review?").isEmpty)
    #expect(
        LocalAgent.explicitRefs("FY2028 Valuation!D6, Forecast!F12", book: sample).map(\.description) == [
            "Valuation!D6", "Forecast!F12",
        ])
    let drill = try ModelIndex(DCF().workbook(drill: true))
    let issues = LocalAgent.evidenceRefs(
        "Which formulas should I inspect first?", commands: Commands(drill), report: drill.audit())
    #expect(issues.prefix(3).map(\.description) == ["Forecast!F11", "Forecast!F15", "Forecast!G16"])
}

@Test func preparedAndFreshEnginesAgree() throws {
    for term in [3, 5, 10] {
        var template = DCF()
        template.years = term
        let original = try template.workbook()
        let index = ModelIndex(original)
        for (input, value) in [("D5", 3.0), ("D17", 0.115), ("D21", 0.17), ("D20", 2.0)] {
            var copy = original
            copy.sheets["Assumptions"]?[input].value = .number(value)
            let cached = FormulaEngine(copy, prepared: index.prepared)
            let cold = FormulaEngine(copy)
            for ref in copy.refs where copy[ref].formula != nil {
                #expect(cached.value(ref) == cold.value(ref))
            }
        }
    }
}

@Test func aiMustCiteInspectedWorksheetAndCell() throws {
    let book = try DCF().workbook()
    let value = try #require(book.ref("Valuation!D6"))
    let other = try #require(book.ref("Forecast!D6"))
    #expect(LocalAgent.supportedCitations("See Valuation!$D$6", in: book, evidence: [value]))
    #expect(LocalAgent.supportedCitations("See D6", in: book, evidence: [value]))
    #expect(!LocalAgent.supportedCitations("See D6", in: book, evidence: [value, other]))
    #expect(!LocalAgent.supportedCitations("See Valuation!D6", in: book, evidence: [other]))
    #expect(!LocalAgent.supportedCitations("See Unknown!D6", in: book, evidence: [value]))
    #expect(!LocalAgent.supportedCitations("See Valuation!F27", in: book, evidence: [value]))
    #expect(book.isDCFAssumptionRate(try #require(book.ref("Assumptions!G32"))))
    #expect(!book.isDCFAssumptionRate(try #require(book.ref("Assumptions!D9"))))
}
