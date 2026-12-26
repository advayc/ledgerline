import Foundation
import Testing
import ZIPFoundation

@testable import LedgerCore

@Test func lookupAndDatedCashFlows() throws {
    var grid = Sheet("Model")
    let keys = ["Apples", "Cherries", "Pears"]
    for i in 0..<3 {
        grid["B\(i+2)"] = Cell(.text(keys[i]))
        grid["C\(i+2)"] = Cell(.number(Double((i + 1) * 100)))
        grid["D\(i+2)"] = Cell(.number(Double((i + 1) * 4)))
    }
    grid["E2"] = Cell(.number(-100))
    grid["E3"] = Cell(.number(121))
    grid["F2"] = Cell(.number(44562))
    grid["F3"] = Cell(.number(45292))
    let samples: [(String, Double)] = [
        (#"=VLOOKUP("cherries",B2:D4,3,FALSE)"#, 8),
        (#"=VLOOKUP("cherries",B2:D4,3)"#, 8),
        ("=VLOOKUP(250,C2:D4,2,TRUE)", 8),
        ("=HLOOKUP(100,B2:D4,3,FALSE)", 300),
        (#"=INDEX(C2:C4,MATCH("Pears",B2:B4,0))"#, 300),
        (#"=_xlfn.XLOOKUP("apples",B2:B4,C2:C4,-1)"#, 100),
        (#"=XLOOKUP("oranges",B2:B4,C2:C4,-1)"#, -1),
        (#"=IFNA(VLOOKUP("Missing",B2:C4,2,FALSE),123)"#, 123),
        ("=XIRR(E2:E3,F2:F3)", 0.1),
        ("=XNPV(10%,E2:E3,F2:F3)", 0),
        ("=FV(10%,2,0,-100)", 121),
        ("=IF(1=1,,45)", 0),
        ("=NORM.S.DIST(0,TRUE)", 0.5),
        ("=NORMSDIST(1.333333)", 0.908788726),
        ("=CHOOSE(2,8,9)", 9),
    ]
    for (i, pair) in samples.enumerated() { grid["G\(i+1)"] = Cell(formula: pair.0) }
    let book = Workbook("Model", sheets: [grid])
    let engine = FormulaEngine(book)
    for (i, pair) in samples.enumerated() {
        let ref = book.ref("G\(i+1)")!
        let value = try #require(engine.value(ref)?.number, "\(ref) \(pair.0)")
        #expect(abs(value - pair.1) < 1e-7, "\(pair.0) yielded \(value)")
    }
    #expect(FormulaRefs.allowed(#"=VLOOKUP("cherries",B2:D4,3,FALSE)"#))
}

@Test func namedPeriodsAndSpeech() throws {
    let cmd = try Commands(ModelIndex(DCF().workbook()))
    for (prompt, address, value) in [
        ("Set 2028 revenue growth to 8%", "G32", 0.08),
        ("Set operating margin for FY2027 to 22%", "F37", 0.22),
        ("Bump whack by fifty basis points", "D17", 0.10),
        ("Increase WACC by one and a half percentage points", "D17", 0.11),
        ("Set WACC to ten point two five percent", "D17", 0.1025),
        ("Drop WACC by twenty-five basis points", "D17", 0.0925),
        ("Set WACC to nine per cent", "D17", 0.09),
        ("Set WACC to 10.0 percent", "D17", 0.10),
    ] {
        let changes = try #require(try cmd.direct(prompt)?.preview?.changes, "\(prompt)")
        #expect(changes.count == 1)
        #expect(changes.first?.ref.description == "Assumptions!" + address)
        #expect(abs((changes.first?.after.value.number ?? .nan) - value) < 1e-9)
    }
    #expect(try cmd.direct("Set 2036 revenue growth to 15%") == nil)
    #expect(try cmd.direct("set Assumptions!D9 to -1000")?.preview?.blocked == true)
    #expect(try cmd.direct("set 2028 revenue growth to -110%")?.preview?.blocked == true)
    #expect(try cmd.direct("set 2029 operating margin to 200%")?.preview?.blocked == true)
    #expect(try cmd.direct("set base year to 0")?.preview?.blocked == true)
}

@Test func formulaAndFinancialAudits() throws {
    var s = Sheet("Audit")
    s["A1"] = Cell(.text("Total assets"))
    s["A2"] = Cell(.text("Total liabilities"))
    s["A3"] = Cell(.text("Total equity"))
    s["B1"] = Cell(.number(500))
    s["B2"] = Cell(.number(100))
    s["B3"] = Cell(.number(350))
    s["B5"] = Cell(.text("#REF!"), formula: "=\"#REF!\"")
    s["C4"] = Cell(formula: "=1/0")
    s["D4"] = Cell(formula: "=C4+1")
    s["E4"] = Cell(formula: "=D4*7")
    s["F4"] = Cell(formula: "=F4")
    s["G4"] = Cell(formula: "='[foreign.xlsx]Sheet1'!B3")
    s["B7"] = Cell(.text("WACC"))
    s["C7"] = Cell(.number(0.02))
    s["B8"] = Cell(.text("Terminal growth"))
    s["C8"] = Cell(.number(0.03))
    s["C11"] = Cell(formula: "=C7*25%")
    s["C12"] = Cell(.number(9), formula: "=1+1")
    var b = Workbook("Audit", sheets: [s])
    let audit = ModelIndex(b).audit()
    let kinds = Set(audit.findings.map(\.kind))
    #expect(kinds == ["balance", "excel", "circular", "external", "spread", "rate", "cache"])
    #expect(audit.downstreamErrors.map(\.description) == ["Audit!D4", "Audit!E4"])
    #expect(audit.findings.allSatisfy { $0.ref.address != Address("B5") })
    let selected = ModelIndex(b).audit(scope: b.block("B7:C8"))
    #expect(selected.findings.count == 1)
    #expect(selected.findings.first?.kind == "spread")
    b.iteration = true
    let iterative = ModelIndex(b).audit()
    #expect(!iterative.findings.contains(where: { $0.kind == "circular" }))
    #expect(iterative.notes.contains(where: { $0.contains("iteration") }))
    let lines = String(decoding: audit.csv(in: b), as: UTF8.self)
    #expect(lines.contains("'=1/0"))
    #expect(lines.contains("Downstream"))
}

@Test func noInferredTotalForDistinctMetric() throws {
    var s = Sheet("Operations")
    for (c, key) in [("B", "Revenue"), ("C", "EV/Sales"), ("D", "Enterprise value")] {
        s[c + "1"] = Cell(.text(key))
        s[c + "2"] = Cell(.number(10))
        s[c + "3"] = Cell(.number(12))
        if c != "C" { s[c + "4"] = Cell(formula: "=SUM(\(c)2:\(c)3)") }
    }
    #expect(ModelIndex(Workbook("Company", sheets: [s])).audit().repairs.isEmpty)
    s["B1"] = Cell(.text("2026E"))
    s["C1"] = Cell(.text("2027E"))
    s["D1"] = Cell(.text("2028E"))
    let report = ModelIndex(Workbook("Company", sheets: [s])).audit()
    #expect(report.repairs.first?.after.formula == "=SUM(C2:C3)")
    s["C4"] = Cell(.number(22), formula: "=Links!C4")
    #expect(ModelIndex(Workbook("Company", sheets: [s])).audit().repairs.isEmpty)
}

@Test func reviewUpdatedInputs() throws {
    let current = try DCF().workbook()
    var newer = current
    newer.name = "Quarterly update.xlsx"
    newer.sheets["Assumptions"]?["D17"].value = .number(0.10)
    newer.sheets["Assumptions"]?["G32"].value = .number(0.085)
    newer.sheets["Assumptions"]?["D11"].value = .number(200)
    newer.sheets["Assumptions"]?["C11"].value = .text("Different measure")
    newer.sheets["Assumptions"]?["D22"] = Cell(.number(0.085), formula: "=D21*0.34")
    let m = ModelIndex(current)
    let report = try m.importInputs(from: newer)
    #expect(report.preview?.blocked == false)
    #expect(report.preview?.changes.map(\.ref.description) == ["Assumptions!D17", "Assumptions!G32"])
    #expect(report.rows.count == 2)
    #expect(report.preview?.effects.first?.ref.description == "Valuation!D6")
    #expect(current.sheets["Assumptions"]?["D17"].value.number == 0.095)
    newer.sheets["Assumptions"]?["G30"].value = .number(2029)
    #expect(try m.importInputs(from: newer).preview?.changes.count == 1)
    newer.sheets["Assumptions"]?["C7"].value = .text("Starting balances in EUR thousands")
    #expect(try m.importInputs(from: newer).preview == nil)
}

@Test func noOverwriteAndStaleSource() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let original = folder.appendingPathComponent("a.xlsx")
    let output = folder.appendingPathComponent("b.xlsx")
    let data = try DCF().excelData()
    try data.write(to: original)
    let file = try ExcelFile(url: original)
    let changes = try ModelIndex(file.book).edits(target: "WACC", amount: Quantity(0.1), mode: .set)
    #expect(throws: LedgerError.self) { _ = try file.saveCopy(changes, to: original) }
    try Data("keep".utf8).write(to: output)
    #expect(throws: (any Error).self) { _ = try file.saveCopy(changes, to: output) }
    #expect(try Data(contentsOf: output) == Data("keep".utf8))
    #expect(try Data(contentsOf: original) == data)
    try FileManager.default.removeItem(at: output)
    try Data("Modifications in Excel".utf8).write(to: original)
    #expect(throws: LedgerError.self) { _ = try file.saveCopy(changes, to: output) }
    #expect(!FileManager.default.fileExists(atPath: output.path))
    #expect(!(try ExcelFile(data: data, name: "test.xlsm")).canExport)
}

private func fixture(_ rows: String, extra: String = "", other: [String: String] = [:]) throws -> Data {
    let workbook = """
        <workbook xmlns="\(XML.ns)" xmlns:r="\(XML.rel)"><sheets><sheet name="Tests" sheetId="1" r:id="rId1"/></sheets></workbook>
        """
    var parts = [
        "xl/workbook.xml": workbook,
        "xl/_rels/workbook.xml.rels":
            "<Relationships xmlns=\"\(XML.package)\"><Relationship Id=\"rId1\" Type=\"\(XML.rel)/worksheet\" Target=\"worksheets/sheet1.xml\"/></Relationships>",
        "xl/worksheets/sheet1.xml": "<worksheet xmlns=\"\(XML.ns)\"><sheetData>\(rows)</sheetData>\(extra)</worksheet>",
        "[Content_Types].xml": "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"/>",
        "extra/sentinel.bin": "unchanged",
    ]
    parts.merge(other, uniquingKeysWith: { _, b in b })
    return try ExcelZIP.write(parts)
}

@Test func sharedFormulaCachesAndProtection() throws {
    let rows = """
        <row r="1"><c r="A1"><v>100</v></c><c r="B1"><f t="shared" ref="B1:B2" si="5">A1*2</f><v>200</v></c><c r="C1"><f>UNRECOGNIZED(75)</f><v>75</v></c></row>
        <row r="2"><c r="A2"><v>75</v></c><c r="B2"><f t="shared" si="5"/><v>150</v></c><c r="C2"><f>UNRECOGNIZED(A1)</f><v>100</v></c></row>
        """
    let file = try ExcelFile(data: fixture(rows))
    let book = file.book
    #expect(book.sheets["Tests"]?["B2"].formula == "=A2*2")
    let changes = try ModelIndex(book).edits(target: "A1", amount: Quantity(120), mode: .set)
    let revised = try file.revised(changes)
    #expect(revised.book.sheets["Tests"]?["B1"].value == .number(240))
    #expect(revised.book.sheets["Tests"]?["B2"].value == .number(150))
    #expect(revised.book.sheets["Tests"]?["C1"].value == .number(75))
    #expect(revised.book.sheets["Tests"]?["C2"].value == .blank)
    let zip = try Archive(data: revised.data, accessMode: .read, pathEncoding: nil)
    let sentinel = try #require(zip["extra/sentinel.bin"])
    #expect(try ExcelZIP.read(zip, sentinel) == Data("unchanged".utf8))
    let target = book.ref("B2")!
    #expect(throws: LedgerError.self) {
        _ = try book.applying([Change(target, book[target], Cell(.number(0)), "Override")])
    }
    let locked = try ExcelFile(data: fixture(rows, extra: "<sheetProtection sheet=\"1\"/>"))
    #expect(throws: LedgerError.self) { _ = try locked.book.applying(changes) }
    let merged = try ExcelFile(data: fixture(rows, extra: "<mergeCells><mergeCell ref=\"A1:A2\"/></mergeCells>"))
    #expect(throws: LedgerError.self) { _ = try merged.book.applying(changes) }
    let signed = try ExcelFile(data: fixture(rows, other: ["_xmlsignatures/sig1.xml": "<Signature/>"]))
    #expect(!signed.canExport)
}

@Test func rejectMalformedReferences() throws {
    for a in ["A1$", "A$B1", "A$$1", "$$A1", "A01", "$2", "A0", "A", ":", "A 1", "a1x", "XFE1"] {
        #expect(Address(a) == nil)
    }
    let invalid = [
        "<row r=\"2\"><c r=\"A1\"><v>1</v></c></row>",
        "<row r=\"1\"><c r=\"A1\"/><c r=\"A1\"/></row>",
        "<row r=\"1\"><c r=\"XFE1\"/></row>",
    ]
    for xml in invalid {
        let data = try fixture(xml)
        #expect(throws: LedgerError.self) { _ = try ExcelFile(data: data) }
    }
    #expect(throws: LedgerError.self) { _ = try XML.document(Data("<!DOCTYPE bad><bad/>".utf8)) }
}
