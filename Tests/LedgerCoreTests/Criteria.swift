import Foundation
import Testing

@testable import LedgerCore

@Test func financialRollupsByRegionAndYear() throws {
    var sheet = Sheet("Sales")
    for (i, row) in [
        ("East", 2025, 640.0), ("West", 2025, 120), ("East", 2026, 750), ("West", 2026, 320), ("East", 2027, 900),
    ].enumerated() {
        sheet["A\(i+1)"] = Cell(.text(row.0))
        sheet["B\(i+1)"] = Cell(.number(Double(row.1)))
        sheet["C\(i+1)"] = Cell(.number(row.2))
    }
    sheet["D1"] = Cell(.number(2026))
    let cases: [(String, Scalar?)] = [
        (#"=SUMIF(A1:A5,"EAST",C1:C5)"#, .number(2290)),
        (#"=SUMIFS(C1:C5,A1:A5,"East",B1:B5,">="&D1)"#, .number(1650)),
        (#"=SUMIF(C1:C5,">=500")"#, .number(2290)),
        (#"=COUNTIF(B1:B5,2026)"#, .number(2)),
        (#"=COUNTIFS(A1:A5,"<>East",B1:B5,"<=2025")"#, .number(1)),
        (#"=AVERAGEIF(A1:A5,"West",C1:C5)"#, .number(220)),
        (#"=AVERAGEIFS(C1:C5,B1:B5,">2025",A1:A5,"East")"#, .number(825)),
        (#"=AVERAGEIFS(C1:C5,B1:B5,">2027")"#, .error("#DIV/0!")),
        (#"=SUMIFS(C1:C5,A1:A4,"East")"#, nil),
        (#"=SUMIF(A1:A5,"E*",C1:C5)"#, nil),
        (#"=IFERROR(SUMIF(A1:A5,"E*",C1:C5),0)"#, nil),
    ]
    for (i, row) in cases.enumerated() { sheet["E\(i+1)"] = Cell(formula: row.0) }
    let book = Workbook("Budget", sheets: [sheet])
    let model = ModelIndex(book)
    let engine = FormulaEngine(book, prepared: model.prepared)
    for (i, x) in cases.enumerated() {
        #expect(engine.value(Ref("Sales", Address(i + 1, 5))) == x.1, "\(x.0)")
    }
    let edit = try model.edits(target: "D1", amount: Quantity(2027), mode: .set)
    let result = try model.preview(edit, watch: [book.ref("E2")!])
    #expect(result.effects.first?.ref.description == "Sales!E2")
    #expect(result.effects.first?.after == "900")
}

@Test func cachedReportsRemainScopedToOneSnapshot() async throws {
    let broken = ModelIndex(try DCF().workbook(drill: true))
    let clean = ModelIndex(try DCF().workbook())
    let focus = try #require(broken.book.block("Forecast!F15"))
    await withTaskGroup(of: Int.self) { group in
        for n in 0..<12 {
            group.addTask { n.isMultiple(of: 2) ? broken.audit().repairs.count : clean.audit().repairs.count }
        }
        var count = 0
        for await i in group { count += i }
        #expect(count == 18)
    }
    #expect(broken.audit(scope: focus).repairs.count == 1)
    #expect(broken.audit().repairs.count == 3)
    let repaired = ModelIndex(FormulaEngine(try broken.book.applying(broken.audit().repairs)).recalculated())
    #expect(repaired.audit().findings.isEmpty)
    #expect(broken.audit().errors == 1)
}
