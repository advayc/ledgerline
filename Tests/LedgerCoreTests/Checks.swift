import Foundation
import Testing

@testable import LedgerCore

@Test func validateAddressBounds() throws {
    #expect(Address("XFD1048576") == Address(1_048_576, 16384))
    #expect(Address("XFE1") == nil)
    #expect(Address("A1048577") == nil)
    #expect(Address("$f$12") == Address(12, 6))
    #expect(Address("B0") == nil)
    #expect(Ref("'O''Brien Case'!$D$7", defaultSheet: "X")?.description == "'O''Brien Case'!D7")
}

@Test func fillUsesExcelAnchors() throws {
    let source = #"=IF(A1="B2",'FY 22'!$C3*D$5+$E$9,SUM($B3:D4))"#
    let shifted = FormulaRefs.shifted(source, from: Address(7, 5), to: Address(9, 8))
    #expect(shifted == #"=IF(D3="B2",'FY 22'!$C5*G$5+$E$9,SUM($B5:G6))"#)
    #expect(FormulaRefs.pattern(source, at: Address(7, 5)) == FormulaRefs.pattern(shifted, at: Address(9, 8)))
    #expect(FormulaRefs.shifted("=A1", from: .init(2, 2), to: .init(1, 1)) == "=#REF!")
    #expect(FormulaRefs.allowed("=IF(D8=0,0,SUM(D1:D7)/D8)"))
    #expect(!FormulaRefs.allowed("=WEBSERVICE(A1)"))
    #expect(!FormulaRefs.allowed("=HYPERLINK(A1,B2)"))
    #expect(!FormulaRefs.allowed("='[Elsewhere.xlsx]Model'!C8"))
    #expect(!FormulaRefs.allowed("=x|y!A1"))
}

@Test func formulaArithmetic() throws {
    var sheet = Sheet("Data")
    sheet["D4"] = Cell(.number(100))
    sheet["E4"] = Cell(.number(110))
    let expressions: [(String, Double)] = [
        ("=D4+E4*2", 320), ("=(D4+E4)*2", 420), ("=SUM(D4:E4)", 210),
        ("=AVERAGE(D4:E4)", 105), ("=ABS(-12.5)", 12.5), ("=ROUND(-1.355,2)", -1.36),
        ("=IF(D4>0,D4,1/0)", 100), ("=IFERROR(1/0,5)", 5), ("=2^3^2", 64),
        ("=NPV(10%,D4:E4)", 100 / 1.1 + 110 / 1.21), ("=SUMPRODUCT(D4:E4,D4:E4)", 22100),
        ("=PMT(0,12,1200)", -100), ("=PV(0,12,-100)", 1200), ("=7.5%*D4", 7.5),
    ]
    for (i, pair) in expressions.enumerated() { sheet.cells[.init(1, i + 1)] = Cell(formula: pair.0) }
    let engine = FormulaEngine(Workbook("Formulae", sheets: [sheet]))
    for (i, pair) in expressions.enumerated() {
        let actual = try #require(engine.value(Ref("Data", Address(1, i + 1)))?.number)
        #expect(abs(actual - pair.1) < 0.000001, "\(pair.0) = \(actual)")
    }
}

@Test func cyclesUnknownAndDeepChains() throws {
    var sheet = Sheet("Data")
    sheet["A1"] = Cell(.number(1))
    for r in 2...1500 { sheet["A\(r)"] = Cell(formula: "=A\(r-1)+1") }
    sheet["B1"] = Cell(formula: "=B2+1")
    sheet["B2"] = Cell(formula: "=B1+1")
    sheet["C1"] = Cell(.number(99), formula: "=XLOOKUP(A1,A1:A3,B1:B3)")
    sheet["D1"] = Cell(.number(99), formula: "=IFERROR(C1,999)")
    sheet["E1"] = Cell(formula: "=1/0")
    sheet["F1"] = Cell(formula: "=IF(1=1,A1,1/0)")
    let book = Workbook("Long", sheets: [sheet])
    let engine = FormulaEngine(book)
    #expect(engine.value(book.ref("A1500")!) == .number(1500))
    #expect(engine.value(book.ref("B1")!) == nil)
    #expect(engine.value(book.ref("D1")!) == nil)
    #expect(engine.value(book.ref("E1")!) == .error("#DIV/0!"))
    #expect(engine.value(book.ref("F1")!) == .number(1))
    let model = ModelIndex(book)
    #expect(model.graph.cycles == Set([book.ref("B1")!, book.ref("B2")!]))
    #expect(model.graph.walk(from: [book.ref("A1500")!], downstream: false).count == 1499)
}

@Test func validateModelsAndSensitivities() throws {
    for duration in [3, 5, 10] {
        for exit in [true, false] {
            var d = DCF()
            d.years = duration
            d.useExit = exit
            d.company = "Thompson & O'Connor <Holdings>"
            let data = try d.excelData()
            let book = try ExcelFile(data: data).book
            let report = ModelIndex(book).audit()
            #expect(report.errors == 0)
            #expect(report.repairs.isEmpty)
            #expect(report.recalculated == report.formulaCount)
            #expect(book.order == ["Valuation", "Assumptions", "Forecast", "Sensitivity"])
            #expect(book.ref("WACC") == book.ref("Assumptions!D17"))
            #expect(book[book.ref("Assumptions!D17")!].percent)
            #expect(book[book.ref("Valuation!C2")!].value.string.contains(d.company))
            func number(_ cell: String) -> Double { book[book.ref(cell)!].value.number ?? .nan }
            let answer = reference(d, w: d.wacc, g: d.terminal, multiple: d.multiple, useExit: exit)
            #expect(abs(number("Valuation!D6") - answer) < 1e-7)
            for ref in ["H25", "H26", "H28"] { #expect(abs(number(ref)) < 1e-7) }
            for i in 0..<5 {
                for j in 0..<5 {
                    let col = Address.letters(5 + j)
                    let w = d.wacc + Double(i - 2) * 0.005
                    let g = d.terminal + Double(j - 2) * 0.005
                    let m = d.multiple + Double(j - 2)
                    let p = reference(d, w: w, g: g, multiple: m, useExit: false)
                    let e = reference(d, w: w, g: g, multiple: m, useExit: true)
                    #expect(abs(number("Sensitivity!\(col)\(9+i)") - p) < 1e-7)
                    #expect(abs(number("Sensitivity!\(col)\(19+i)") - e) < 1e-7)
                }
            }
        }
    }
}

// Separately coded scalar DCF. Uses no workbook formulas or spreadsheet parser.
private func reference(_ d: DCF, w: Double, g: Double, multiple: Double, useExit: Bool) -> Double {
    var sales = d.revenue
    var pv = 0.0
    let cashMargin = d.ebitMargin - max(0, d.ebitMargin) * d.tax + d.da - d.capex
    for period in 1...d.years {
        let prior = sales
        sales *= 1 + d.growth
        let fcf = sales * cashMargin - (sales - prior) * d.nwc
        pv += fcf / pow(1 + w, Double(period))
    }
    let terminal =
        useExit ? sales * (d.ebitMargin + d.da) * multiple : sales * (cashMargin * (1 + g) - d.nwc * g) / (w - g)
    return (pv + terminal / pow(1 + w, Double(d.years)) + d.cash - d.debt + d.investments - d.minority) / d.shares
}

@Test func repairsWriteVerifiedNewFile() throws {
    let data = try DCF().excelData(drill: true)
    let file = try ExcelFile(data: data)
    let report = ModelIndex(file.book).audit()
    #expect(report.findings.count == 3)
    #expect(report.repairs.map(\.ref.description) == ["Forecast!F11", "Forecast!F15", "Forecast!G16"])
    #expect(report.downstreamErrors.count > 40)
    let preview = try ModelIndex(file.book).preview(report.repairs)
    #expect(!preview.blocked)
    let fixed = try file.revised(preview.changes)
    let after = ModelIndex(fixed.book).audit()
    #expect(after.errors == 0)
    #expect(after.findings.isEmpty)
    #expect(fixed.book.formulaCount == 218)
    #expect(file.book[file.book.ref("Forecast!F11")!].value.isError)
    #expect(abs((fixed.book[fixed.book.ref("Valuation!D6")!].value.number ?? 0) - 30.8256522218) < 1e-7)
    #expect(throws: LedgerError.self) { _ = try fixed.book.applying(report.repairs) }
}
