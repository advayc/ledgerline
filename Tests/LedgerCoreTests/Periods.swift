import Foundation
import Testing

@testable import LedgerCore

@Test func excelForecastDates() throws {
    var sheet = Sheet("Period")
    let cases: [(String, Double)] = [
        ("=DATE(2008,1,1)", 39448), ("=DATE(108,1,1)", 39448), ("=DATE(2007,13,1)", 39448),
        ("=DATE(2020,1,1)", 43831), ("=DATE(2025,1,1)", 45658),
        ("=DAYS(DATE(2024,12,31),DATE(2023,12,31))", 366),
        ("=EDATE(DATE(2024,1,31),1)", 45351),
        ("=DAY(EDATE(DATE(2024,3,31),-1.3))", 29),
        ("=DAY(EOMONTH(DATE(2023,1,12),1.5))", 28),
        ("=YEAR(EOMONTH(DATE(2022,12,31),36))", 2025),
        ("=MONTH(DATE(2025,0,15))", 12),
        ("=DAY(DATE(2025,3,0))", 28),
        ("=DATE(1900,2,29)", 60), ("=DAY(60)", 29), ("=DAY(61)", 1),
        ("=YEAR(2958465)", 9999),
    ]
    for (i, p) in cases.enumerated() { sheet.cells[.init(i + 1, 1)] = Cell(formula: p.0) }
    let current = Workbook("Budget", sheets: [sheet])
    let engine = FormulaEngine(current)
    for (i, p) in cases.enumerated() {
        #expect(engine.value(Ref("Period", Address(i + 1, 1))) == .number(p.1), "\(p.0)")
    }
    var old = current
    old.date1904 = true
    old.sheets["Period"]?["C1"] = Cell(formula: "=YEAR(0)")
    old.sheets["Period"]?["C2"] = Cell(formula: "=EDATE(0,1)")
    let legacy = FormulaEngine(old)
    #expect(legacy.value(old.ref("A1")!) == .number(39448 - 1462))
    #expect(legacy.value(old.ref("C1")!) == .number(1904))
    #expect(legacy.value(old.ref("C2")!) == .number(31))
    #expect(throws: LedgerError.self) { _ = try ModelIndex(current).importInputs(from: old) }
}

@Test func fiscalYearRequestFromExcelSerialHeader() throws {
    var sheet = Sheet("Plan")
    sheet["A2"] = Cell(.text("Sales growth"))
    for i in 0...4 {
        let d = try #require(ExcelDate.serial(year: 2026 + i, month: 6, day: 30, base1904: false))
        sheet.cells[Address(1, 2 + i)] = Cell(.number(Double(d)))
        sheet.cells[Address(2, 2 + i)] = Cell(.number(0.04), percent: true)
    }
    let model = ModelIndex(Workbook("Plan", sheets: [sheet]))
    let changes = try #require(try Commands(model).direct("Set FY2028 sales growth to 9%")?.preview?.changes)
    #expect(changes.count == 1)
    #expect(changes.first?.ref.description == "Plan!D2")
    #expect(changes.first?.after.value.number == 0.09)
}
