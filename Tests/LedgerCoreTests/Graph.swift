import Foundation
import Testing

@testable import LedgerCore

@Test func repeatedTablesAreExactInBothDirections() throws {
    var sheet = Sheet("Model")
    var sources = Sheet("Quotes")
    for row in 1...100 {
        sources["A\(row)"] = Cell(.number(Double(row)))
        sources["B\(row)"] = Cell(formula: "=A\(row)*12")
    }
    for row in 1...45 {
        sheet["A\(row)"] = Cell(.number(Double(row)))
        sheet["B\(row)"] = Cell(formula: "=VLOOKUP(A\(row),Quotes!$A$1:$B$100,2,FALSE)")
        sheet["C\(row)"] = Cell(formula: "=SUM(Quotes!A1:A55,Quotes!A50:B100,Quotes!A1)")
        sheet["D\(row)"] = Cell(formula: "=SUM(Quotes!A1:A55,Quotes!B1:B55)")
        sheet["E\(row)"] = Cell(formula: "=SUM(Quotes!$A$1:$B$100,Quotes!$A$1:$B$100)")
    }
    let book = Workbook("Tables", sheets: [sheet, sources])
    let index = ModelIndex(book)
    let g = index.graph
    var reversed = [Ref: Set<Ref>]()
    for ref in book.refs {
        guard let f = book[ref].formula else { continue }
        var inputs = [Ref]()
        var seen = Set<Ref>()
        for range in FormulaRefs.blocks(f, on: ref.sheet, in: book) {
            for cell in try range.refs() where seen.insert(cell).inserted {
                inputs.append(cell)
                reversed[cell, default: []].insert(ref)
            }
        }
        #expect(g.inputs[ref] == inputs)
        #expect(g.formulaInputs[ref] == inputs.filter { book[$0].formula != nil })
    }
    #expect(reversed.count == g.outputs.count)
    for (ref, links) in reversed {
        #expect(Set(g.outputs[ref] ?? []) == links)
        #expect(g.outputs[ref]?.count == links.count)
    }
    let output = try #require(book.ref("B21"))
    #expect(FormulaEngine(book, prepared: index.prepared).value(output) == .number(252))
    #expect(g.cycles.isEmpty)
    #expect(g.truncated.isEmpty)
}

@Test func overlappingCyclesIncludeAllParticipants() throws {
    var sheet = Sheet("Flow")
    sheet["A1"] = Cell(formula: "=B1+C1")
    sheet["B1"] = Cell(formula: "=A1")
    sheet["C1"] = Cell(formula: "=B1")
    sheet["D1"] = Cell(formula: "=D1+1")
    sheet["E1"] = Cell(formula: "=C1+D1")
    sheet["F1"] = Cell(formula: "=E1+1")
    let book = Workbook("Flow", sheets: [sheet])
    #expect(DependencyGraph(book).cycles == Set(["A1", "B1", "C1", "D1"].map { book.ref($0)! }))
}
