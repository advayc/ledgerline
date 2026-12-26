import Foundation
import ZIPFoundation

enum XML {
    static func escape(_ value: String) -> String {
        value.unicodeScalars.filter { $0.value >= 32 || [9, 10, 13].contains($0.value) }
            .map(String.init).joined().replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&apos;")
    }
    static let header = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
    static let ns = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    static let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    static let package = "http://schemas.openxmlformats.org/package/2006/relationships"
    static func validate(_ data: Data) throws {
        guard !data.contains(0), data.range(of: Data("<!DOCTYPE".utf8)) == nil,
            data.range(of: Data("<!ENTITY".utf8)) == nil
        else {
            throw LedgerError("Unsafe or unsupported XML encoding in workbook.")
        }
    }
    static func document(_ data: Data) throws -> XMLDocument {
        try validate(data)
        return try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever, .nodePreserveAll])
    }
    static func elements(_ doc: XMLDocument, _ name: String) throws -> [XMLElement] {
        try doc.nodes(forXPath: "//*[local-name()='\(name)']").compactMap { $0 as? XMLElement }
    }
    static func cellContent(_ value: Scalar) -> (String, String) {
        switch value {
        case .blank: return ("", "")
        case .text(let s): return ("str", "<v>\(escape(s))</v>")
        case .number(let n): return ("", "<v>\(decimal(n))</v>")
        case .bool(let b): return ("b", "<v>\(b ? "1" : "0")</v>")
        case .error(let s): return ("e", "<v>\(escape(s))</v>")
        }
    }
}
extension XMLElement {
    func attr(_ name: String) -> String? {
        attribute(forName: name)?.stringValue ?? attributes?.first(where: { $0.name == name })?.stringValue
    }
    func setAttr(_ name: String, _ value: String?) {
        removeAttribute(forName: name)
        if let value { addAttribute(XMLNode.attribute(withName: name, stringValue: value) as! XMLNode) }
    }
    func children(_ name: String) -> [XMLElement] {
        (children ?? []).compactMap { $0 as? XMLElement }.filter { $0.localName == name }
    }
}

enum ExcelZIP {
    static let maxPart = 96 * 1024 * 1024
    static let maxTotal = 256 * 1024 * 1024
    static func read(_ archive: Archive, _ entry: Entry) throws -> Data {
        var data = Data()
        guard entry.type == .file, entry.uncompressedSize <= UInt64(maxPart) else {
            throw LedgerError("Unsupported or oversized workbook part.")
        }
        let crc = try archive.extract(entry, bufferSize: 65536) { chunk in
            guard data.count + chunk.count <= maxPart else { throw LedgerError("Part too large.") }
            data.append(chunk)
        }
        guard data.count == entry.uncompressedSize, crc == entry.checksum else {
            throw LedgerError("Damaged workbook part \(entry.path).")
        }
        return data
    }
    static func add(_ path: String, data: Data, to zip: Archive) throws {
        try zip.addEntry(
            with: path, type: .file, uncompressedSize: Int64(data.count), compressionMethod: .deflate,
            bufferSize: 65536
        ) { offset, size in
            data.subdata(in: Int(offset)..<min(data.count, Int(offset) + size))
        }
    }
    static func write(_ parts: [String: String]) throws -> Data {
        let target = try Archive(data: Data(), accessMode: .create, pathEncoding: nil)
        for path in parts.keys.sorted() {
            try add(path, data: Data(parts[path]!.utf8), to: target)
        }
        guard let result = target.data else { throw LedgerError("Could not finish Excel file.") }
        return result
    }
}

private final class SheetReader: NSObject, XMLParserDelegate {
    var sheet: Sheet
    let strings: [String]
    let percents: Set<Int>
    let maxCount: Int
    private var cellAddress: Address?
    private var type = "", style = 0
    private var field = "", formula = "", value = ""
    private var inInline = false, inPhonetic = false
    private var hasFormula = false, special = false
    private var shared: String?
    private var masters = [String: (Address, String)]()
    private var followers = [Address: String]()
    private var problem: String?
    private var row = 0, previousCol = 0
    private var seen = Set<Address>()
    var selection: Block?
    init(_ name: String, _ strings: [String], _ percents: Set<Int>, maxCount: Int) {
        sheet = Sheet(name)
        self.strings = strings
        self.percents = percents
        self.maxCount = maxCount
    }
    func read(_ data: Data) throws -> Sheet {
        try XML.validate(data)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        guard parser.parse(), problem == nil else {
            throw LedgerError(problem ?? "Invalid worksheet XML in \(sheet.name).")
        }
        for (addr, id) in followers {
            if let (source, formula) = masters[id] {
                sheet.cells[addr]?.formula = FormulaRefs.shifted(formula, from: source, to: addr)
            } else {
                throw LedgerError("Missing shared formula in \(sheet.name) at \(addr).")
            }
        }
        return sheet
    }
    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
        qualifiedName: String?, attributes attrs: [String: String]
    ) {
        switch name {
        case "sheetProtection": sheet.protected = !["0", "false"].contains(attrs["sheet"] ?? "1")
        case "mergeCell":
            if let range = Block(attrs["ref"] ?? "", defaultSheet: sheet.name) { sheet.restricted.append(range) }
        case "selection":
            if let range = Block(attrs["sqref"] ?? attrs["activeCell"] ?? "", defaultSheet: sheet.name) {
                selection = range
            }
        case "row":
            if let explicit = attrs["r"] {
                guard let index = Int(explicit), (1...1_048_576).contains(index) else {
                    problem = "Invalid row in \(sheet.name)."
                    parser.abortParsing()
                    return
                }
                row = index
            } else {
                row += 1
            }
            previousCol = 0
        case "c":
            guard (1...1_048_576).contains(row), previousCol < 16384 else {
                problem = "Invalid cell bounds in \(sheet.name)."
                parser.abortParsing()
                return
            }
            let location = attrs["r"].map { Address($0) } ?? Address(row, previousCol + 1)
            guard let location, location.row == row, seen.count < maxCount, seen.insert(location).inserted else {
                problem = "Invalid or duplicate cell in \(sheet.name), or the 500,000 cell limit was reached."
                parser.abortParsing()
                return
            }
            cellAddress = location
            previousCol = location.col
            type = attrs["t"] ?? "n"
            style = Int(attrs["s"] ?? "") ?? 0
            hasFormula = false
            special = attrs["cm"] != nil || attrs["vm"] != nil
            shared = nil
            formula = ""
            value = ""
            field = ""
        case "f" where cellAddress != nil:
            field = "f"
            hasFormula = true
            if let kind = attrs["t"], kind != "normal" {
                special = true
                if kind == "shared" { shared = attrs["si"] }
                if let range = Block(attrs["ref"] ?? "", defaultSheet: sheet.name) { sheet.restricted.append(range) }
            }
        case "v" where cellAddress != nil: field = "v"
        case "is": inInline = true
        case "rPh": inPhonetic = true
        case "t" where inInline && !inPhonetic: field = "t"
        default: break
        }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if field == "f" { formula += string } else if !field.isEmpty { value += string }
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch name {
        case "f", "v", "t": field = ""
        case "is": inInline = false
        case "rPh": inPhonetic = false
        case "c":
            guard let a = cellAddress else { return }
            defer { cellAddress = nil }
            let result: Scalar
            switch type {
            case "s":
                guard let i = Int(value), strings.indices.contains(i) else {
                    problem = "Missing shared string \(value) in \(sheet.name)."
                    parser.abortParsing()
                    return
                }
                result = .text(strings[i])
            case "inlineStr", "str", "d": result = .text(value)
            case "e": result = .error(value)
            case "b": result = .bool(value == "1" || value == "true")
            default:
                if let n = Double(value), n.isFinite {
                    result = .number(n)
                } else {
                    result = value.isEmpty ? .blank : .text(value)
                }
            }
            if let id = shared {
                if formula.isEmpty { followers[a] = id } else { masters[id] = (a, "=" + formula) }
            }
            let cell = Cell(
                result, formula: hasFormula ? "=" + formula : nil, style: style,
                percent: percents.contains(style), special: special)
            if !cell.empty || style > 0 {
                if sheet.cells.count >= maxCount {
                    problem =
                        "This workbook exceeds the 500,000 cell inspection limit. Connect a smaller range in Excel."
                    parser.abortParsing()
                    return
                }
                sheet.cells[a] = cell
            }
        default: break
        }
    }
}

public struct ExcelFile: Sendable {
    public let book: Workbook
    public let canExport: Bool
    public let source: URL?
    private let bytes: Data
    public var data: Data { bytes }
    public func revised(_ changes: [Change]) throws -> ExcelFile {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("ledger-\(UUID().uuidString).xlsx")
        let file = try saveCopy(changes, to: temp)
        defer { try? FileManager.default.removeItem(at: temp) }
        return try ExcelFile(data: file.bytes, name: book.name)
    }
    public init(url: URL) throws {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 128 * 1024 * 1024 else { throw LedgerError("Open a workbook smaller than 128 MB.") }
        try self.init(data: Data(contentsOf: url), name: url.lastPathComponent, source: url)
    }
    public init(data: Data, name: String = "Workbook.xlsx", source: URL? = nil) throws {
        self.source = source
        bytes = data
        guard let archive = try? Archive(data: data, accessMode: .read, pathEncoding: nil) else {
            throw LedgerError("Choose an unencrypted Excel .xlsx or .xlsm file.")
        }
        var parts = [String: Entry]()
        var total = 0
        for entry in archive {
            if entry.type == .directory { continue }
            guard entry.type == .file, !entry.path.contains(".."), !entry.path.hasPrefix("/"),
                !entry.path.contains("\\"), parts[entry.path] == nil,
                entry.uncompressedSize <= ExcelZIP.maxPart, parts.count < 10000
            else {
                throw LedgerError("Unsupported Excel package structure.")
            }
            total += Int(entry.uncompressedSize)
            guard total <= ExcelZIP.maxTotal else { throw LedgerError("The expanded workbook is larger than 256 MB.") }
            parts[entry.path] = entry
        }
        func doc(_ path: String) throws -> XMLDocument {
            guard let part = parts[path] else { throw LedgerError("Missing \(path). Choose an Excel .xlsx workbook.") }
            return try XML.document(ExcelZIP.read(archive, part))
        }
        let wb = try doc("xl/workbook.xml")
        let relations = try doc("xl/_rels/workbook.xml.rels")
        let signed = parts.keys.contains { $0.lowercased().hasPrefix("_xmlsignatures/") }
        let macros =
            parts.keys.contains { $0.lowercased().hasSuffix("vbaproject.bin") } || name.lowercased().hasSuffix(".xlsm")
        canExport = !macros && !signed
        var rels = [String: String]()
        for rel in try XML.elements(relations, "Relationship") {
            guard let id = rel.attr("Id"), let path = rel.attr("Target"),
                rel.attr("TargetMode") != "External", rel.attr("Type")?.hasSuffix("/worksheet") == true
            else { continue }
            rels[id] = path.hasPrefix("/") ? String(path.dropFirst()) : "xl/" + path
        }
        var strings = [String]()
        if parts["xl/sharedStrings.xml"] != nil {
            let ss = try doc("xl/sharedStrings.xml")
            for item in try XML.elements(ss, "si") {
                let texts = item.children("t") + item.children("r").flatMap { $0.children("t") }
                strings.append(texts.compactMap(\.stringValue).joined())
            }
        }
        var percents = Set<Int>()
        if parts["xl/styles.xml"] != nil {
            let styles = try doc("xl/styles.xml")
            var ids = Set(["9", "10"])
            for fmt in try XML.elements(styles, "numFmt") {
                if let id = fmt.attr("numFmtId"), fmt.attr("formatCode")?.contains("%") == true { ids.insert(id) }
            }
            if let xfs = try XML.elements(styles, "cellXfs").first {
                for (i, xf) in xfs.children("xf").enumerated() where ids.contains(xf.attr("numFmtId") ?? "") {
                    percents.insert(i)
                }
            }
        }
        var sheets = [Sheet]()
        let activeIndex = (try XML.elements(wb, "workbookView").first?.attr("activeTab")).flatMap(Int.init) ?? 0
        var activeSheet: String?
        var selection: Block?
        var count = 0
        let sheetList = try XML.elements(wb, "sheet")
        for (i, el) in sheetList.enumerated() {
            guard let title = el.attr("name"),
                let id = el.attr("r:id") ?? el.attributes?.first(where: { $0.localName == "id" })?.stringValue,
                let path = rels[id], let part = parts[path]
            else { continue }
            let reader = SheetReader(title, strings, percents, maxCount: 500000 - count)
            var sheet = try reader.read(ExcelZIP.read(archive, part))
            sheet.hidden = ["hidden", "veryHidden"].contains(el.attr("state") ?? "")
            sheet.part = path
            count += sheet.cells.count
            sheets.append(sheet)
            if i == activeIndex {
                activeSheet = title
                selection = reader.selection
            }
        }
        guard !sheets.isEmpty, Set(sheets.map { $0.name.lowercased() }).count == sheets.count else {
            throw LedgerError("No readable Excel worksheets or duplicate worksheet names.")
        }
        var result = Workbook(name, sheets: sheets)
        if let activeSheet { result.active = activeSheet }
        result.selection = selection
        if signed || macros { result.notes.append("Macro-enabled and signed files are read-only in file mode.") }
        if sheets.count < sheetList.count {
            result.notes.append("Some non-grid or missing worksheet parts were skipped.")
        }
        result.date1904 = ["1", "true"].contains(try XML.elements(wb, "workbookPr").first?.attr("date1904") ?? "")
        result.manualCalculation = try XML.elements(wb, "calcPr").first?.attr("calcMode") == "manual"
        result.iteration = ["1", "true"].contains(try XML.elements(wb, "calcPr").first?.attr("iterate") ?? "")
        for el in try XML.elements(wb, "definedName") {
            guard let key = el.attr("name")?.uppercased(), !key.hasPrefix("_XLNM."),
                let source = el.stringValue, source.contains("!"), let b = result.block(source)
            else { continue }
            if let local = el.attr("localSheetId").flatMap(Int.init), sheetList.indices.contains(local),
                let title = sheetList[local].attr("name")
            {
                result.names[title.uppercased() + "!" + key] = b
            } else {
                result.names[key] = b
            }
        }
        book = result
    }
}

extension ExcelFile {
    /// Only create new files. The original remains the source of truth until a
    /// replacement package has been read back and its proposed changes verified.
    public func saveCopy(_ changes: [Change], to url: URL) throws -> ExcelFile {
        guard url.pathExtension.lowercased() == "xlsx" else { throw LedgerError("Choose a new .xlsx filename.") }
        guard canExport, !changes.isEmpty else {
            throw LedgerError("No exportable changes. Signed or macro files are read-only.")
        }
        if let source {
            guard source.standardizedFileURL != url.standardizedFileURL,
                (try? Data(contentsOf: source)) == bytes
            else {
                throw LedgerError(
                    "The source changed or is the output path. Reopen the workbook and save to a new file.")
            }
        }
        for change in changes {
            if let formula = change.after.formula {
                guard FormulaRefs.allowed(formula) else { throw LedgerError("Unsupported repair at \(change.ref).") }
            } else if change.after.value.number?.isFinite != true {
                throw LedgerError("Only numeric assumptions and supported formulas can be written.")
            }
        }
        let proposed = try book.applying(changes)
        let engine = FormulaEngine(proposed)
        let original = try Archive(data: bytes, accessMode: .read, pathEncoding: nil)
        let out = try Archive(data: Data(), accessMode: .create, pathEncoding: nil)
        let changed = Set(changes.map(\.ref))
        let bySheet = Dictionary(grouping: changes, by: { $0.ref.sheet })
        // Preserve unrelated formula caches. Rewriting those with a partial
        // Excel evaluator can change a perfectly valid saved value.
        let graph = DependencyGraph(proposed)
        let affected = Set(graph.walk(from: Array(changed), downstream: true, limit: proposed.formulaCount)).union(
            changed)
        let affectedSheets = Set(affected.map(\.sheet))
        guard Set(book.sheets.values.map(\.part)).count == book.order.count else {
            throw LedgerError("Duplicate worksheet part.")
        }
        let sheetPaths = Dictionary(uniqueKeysWithValues: book.order.map { (book.sheets[$0]!.part, $0) })
        for part in original where part.type == .file && part.path != "xl/calcChain.xml" {
            var content = try ExcelZIP.read(original, part)
            if let sheet = sheetPaths[part.path] {
                let edits = bySheet[sheet] ?? []
                if affectedSheets.contains(sheet) {
                    content = try Self.rewriteSheet(
                        content, name: sheet, book: proposed, changes: edits,
                        changed: changed, affected: affected, engine: engine)
                }
            } else if part.path == "xl/workbook.xml" {
                let doc = try XML.document(content)
                if let calc = try XML.elements(doc, "calcPr").first {
                    calc.setAttr("fullCalcOnLoad", "1")
                    calc.setAttr("forceFullCalc", "1")
                    calc.setAttr("calcId", "0")
                } else if let root = doc.rootElement() {
                    let calc = XMLElement(name: "calcPr")
                    calc.setAttr("fullCalcOnLoad", "1")
                    calc.setAttr("calcId", "0")
                    let later = [
                        "oleSize", "customWorkbookViews", "pivotCaches", "smartTagPr", "smartTagTypes",
                        "webPublishing", "fileRecoveryPr", "webPublishObjects", "extLst",
                    ]
                    let index = root.children?.firstIndex { later.contains($0.localName ?? "") } ?? root.childCount
                    root.insertChild(calc, at: index)
                }
                content = doc.xmlData(options: [.nodePreserveAll])
            } else if part.path == "xl/_rels/workbook.xml.rels" || part.path == "[Content_Types].xml" {
                let doc = try XML.document(content)
                for el in doc.rootElement()?.children?.compactMap({ $0 as? XMLElement }) ?? [] {
                    if el.attr("PartName") == "/xl/calcChain.xml" || el.attr("Type")?.hasSuffix("/calcChain") == true {
                        el.detach()
                    }
                }
                content = doc.xmlData(options: [.nodePreserveAll])
            }
            try ExcelZIP.add(part.path, data: content, to: out)
        }
        guard let data = out.data else { throw LedgerError("Unable to create a revised workbook.") }
        let checked = try ExcelFile(data: data, name: url.lastPathComponent, source: url)
        guard checked.book.order == book.order else { throw LedgerError("Sheet verification failed.") }
        for ref in Set(book.refs).union(changed).union(checked.book.refs) {
            let actual = checked.book[ref]
            let expected = proposed[ref]
            guard
                actual.sameInput(as: expected)
                    || (actual.formula == nil && expected.formula == nil
                        && almostEqual(actual.value.number, expected.value.number))
            else {
                throw LedgerError("Read-back mismatch at \(ref). No file was saved.")
            }
        }
        if let source, (try? Data(contentsOf: source)) != bytes {
            throw LedgerError("The source changed while creating the copy. Refresh it and review your changes again.")
        }
        try data.write(to: url, options: .withoutOverwriting)
        return checked
    }

    private static func rewriteSheet(
        _ data: Data, name: String, book: Workbook, changes: [Change],
        changed: Set<Ref>, affected: Set<Ref>, engine: FormulaEngine
    ) throws -> Data {
        let doc = try XML.document(data)
        guard let grid = try XML.elements(doc, "sheetData").first else {
            throw LedgerError("Missing cell grid in \(name).")
        }
        var rows = [Int: XMLElement]()
        var touched = Set<Ref>()
        func update(_ node: XMLElement, ref: Ref) throws {
            let cell = book[ref]
            let edit = changed.contains(ref)
            guard edit || (affected.contains(ref) && cell.formula != nil) else { return }
            if edit {
                touched.insert(ref)
                for el in node.children("f") + node.children("is") { el.detach() }
                if let f = cell.formula {
                    node.insertChild(XMLElement(name: "f", stringValue: String(f.dropFirst())), at: 0)
                }
            }
            for v in node.children("v") { v.detach() }
            let scalar = cell.formula == nil ? cell.value : engine.value(ref) ?? .blank
            let (type, _) = XML.cellContent(scalar)
            node.setAttr("t", type.isEmpty ? nil : type)
            if scalar != .blank {
                let text = type == "b" ? (scalar == .bool(true) ? "1" : "0") : scalar.string
                let index = node.children?.firstIndex { $0.localName == "extLst" } ?? node.childCount
                node.insertChild(XMLElement(name: "v", stringValue: text), at: index)
            }
        }
        for row in grid.children("row") {
            if let n = row.attr("r").flatMap(Int.init) { rows[n] = row }
            for cell in row.children("c") {
                guard let a = cell.attr("r").flatMap(Address.init) else {
                    throw LedgerError("Missing explicit addresses in \(name). Use live Excel for this file.")
                }
                try update(cell, ref: Ref(name, a))
            }
        }
        for change in changes where !touched.contains(change.ref) {
            let a = change.ref.address
            guard let row = rows[a.row] else { throw LedgerError("Choose a populated row in Excel.") }
            let el = XMLElement(name: "c")
            el.setAttr("r", a.description)
            if change.after.style > 0 { el.setAttr("s", String(change.after.style)) }
            let idx =
                row.children?.firstIndex { node in
                    guard let elem = node as? XMLElement else { return false }
                    if elem.localName == "extLst" { return true }
                    return (elem.attr("r").flatMap(Address.init)?.col ?? 0) > a.col
                } ?? row.childCount
            row.insertChild(el, at: idx)
            try update(el, ref: change.ref)
        }
        return doc.xmlData(options: .nodePreserveAll)
    }
}

func almostEqual(_ a: Double?, _ b: Double?) -> Bool {
    guard let a, let b else { return false }
    return abs(a - b) <= max(1e-10, 1e-12 * max(abs(a), abs(b)))
}
