import Foundation

enum Style: Int, CaseIterable {
    case standard, title, note, band, label, rateLabel, totalLabel, heroLabel, hero
    case number, money, total, percent, integer, year, price, totalPercent, caseLabel
    case inputMoney, inputNumber, inputInteger, inputPercent, inputMultiple, linkNumber, linkPercent, linkTotal,
        linkMultiple
    case priceLight, focusPrice, check
    var percent: Bool { [.percent, .totalPercent, .inputPercent, .linkPercent].contains(self) }
    var format: Int {
        switch self {
        case .number, .inputNumber, .linkNumber: return 164
        case .money, .total, .inputMoney, .linkTotal: return 165
        case .percent, .inputPercent, .linkPercent, .totalPercent: return 166
        case .hero, .price, .priceLight, .focusPrice: return 167
        case .inputMultiple, .linkMultiple: return 168
        case .check: return 169
        case .integer, .year, .inputInteger: return 1
        default: return 0
        }
    }
    var spec: (font: Int, fill: Int, border: Int, alignment: String) {
        switch self {
        case .title: return (1, 2, 0, "left")
        case .note: return (2, 0, 0, "left")
        case .band: return (3, 3, 0, "left")
        case .rateLabel: return (4, 0, 0, "left")
        case .totalLabel: return (5, 4, 1, "left")
        case .heroLabel: return (6, 5, 0, "left")
        case .hero: return (7, 5, 0, "right")
        case .total, .price: return (5, 4, 1, "right")
        case .percent: return (4, 0, 0, "right")
        case .totalPercent: return (12, 4, 1, "right")
        case .year: return (3, 3, 0, "right")
        case .caseLabel: return (10, 0, 0, "left")
        case .inputMoney, .inputNumber, .inputInteger: return (8, 6, 0, "right")
        case .inputPercent, .inputMultiple: return (9, 6, 0, "right")
        case .linkNumber: return (10, 0, 0, "right")
        case .linkPercent, .linkMultiple: return (11, 0, 0, "right")
        case .linkTotal: return (13, 4, 1, "right")
        case .priceLight: return (0, 7, 0, "right")
        case .focusPrice: return (5, 5, 2, "right")
        case .check: return (0, 0, 0, "right")
        case .number, .money, .integer: return (0, 0, 0, "right")
        default: return (0, 0, 0, "left")
        }
    }
}

enum DCFWriter {
    private static let styles: String = {
        let formats = [
            "#,##0.0;(#,##0.0);\"–\"",
            "\"$\"#,##0.0;(\"$\"#,##0.0);\"–\"",
            "0.00%;(0.00%);\"–\"",
            "\"$\"#,##0.00;(\"$\"#,##0.00);\"–\"",
            "0.0\"x\";(0.0\"x\");\"–\"",
            "0.00;(0.00);0.00",
        ].enumerated().map { #"<numFmt numFmtId="\#(164+$0.offset)" formatCode="\#(XML.escape($0.element))"/>"# }
            .joined()
        func font(_ color: String = "000000", _ size: Int = 11, _ bold: Bool = false, _ italic: Bool = false) -> String
        {
            "<font>" + (bold ? "<b/>" : "") + (italic ? "<i/>" : "")
                + #"<sz val="\#(size)"/><color rgb="FF\#(color)"/><name val="Aptos"/><family val="2"/></font>"#
        }
        let fonts = [
            font(), font("FFFFFF", 17, true), font("485A6E", 10), font("FFFFFF", 11, true),
            font("000000", 11, false, true), font("102E37", 11, true), font("0C4035", 13, true),
            font("0C4035", 17, true), font("164BD0"), font("164BD0", 11, false, true), font("08754D"),
            font("08754D", 11, false, true), font("102E37", 11, true, true), font("08754D", 11, true),
        ]
        let fills = ["112E39", "23515C", "EDF4F6", "CFF0DF", "FFF2CD", "F0F8F6"].map {
            #"<fill><patternFill patternType="solid"><fgColor rgb="FF\#($0)"/><bgColor indexed="64"/></patternFill></fill>"#
        }.joined()
        let xfs = Style.allCases.map { s -> String in
            let t = s.spec
            let indent = t.alignment == "left" && s != .standard ? 1 : 0
            return
                #"<xf numFmtId="\#(s.format)" fontId="\#(t.font)" fillId="\#(t.fill)" borderId="\#(t.border)" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyNumberFormat="1" applyAlignment="1"><alignment horizontal="\#(t.alignment)" vertical="center" indent="\#(indent)"/></xf>"#
        }.joined()
        return XML.header + """
            <styleSheet xmlns="\(XML.ns)">
            <numFmts count="6">\(formats)</numFmts><fonts count="\(fonts.count)">\(fonts.joined())</fonts>
            <fills count="8"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>\(fills)</fills>
            <borders count="3"><border><left/><right/><top/><bottom/><diagonal/></border>
            <border><left/><right/><top style="thin"><color rgb="FFABC2C6"/></top><bottom/><diagonal/></border>
            <border><left style="thin"><color rgb="FF21775E"/></left><right style="thin"><color rgb="FF21775E"/></right><top style="thin"><color rgb="FF21775E"/></top><bottom style="thin"><color rgb="FF21775E"/></bottom><diagonal/></border></borders>
            <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
            <cellXfs count="\(Style.allCases.count)">\(xfs)</cellXfs>
            <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
            <dxfs count="1"><dxf><font><b/><color rgb="FF9E2F2C"/></font><fill><patternFill patternType="solid"><bgColor rgb="FFFFDFDB"/></patternFill></fill></dxf></dxfs>
            </styleSheet>
            """
    }()

    private static func sheet(_ data: Sheet, years: Int) -> String {
        let name = data.name
        let timeline = name == "Forecast" || name == "Assumptions"
        let final = Address.letters(timeline ? max(9, 4 + years) : 10)
        let end = Address.letters(4 + years)
        let header = name == "Forecast" ? 7 : 3
        var merges = ["C2:\(final)2", "C3:\(final)3"]
        var validations = [(String, String, String, String)]()
        var conditionals = [(String, String)]()
        var body = ""
        var chart = ""
        var widths: [Double] = [2.4, 2.4, 36, 17, 15, 15, 15, 15, 15, 15]
        var color = "23515C"
        switch name {
        case "Assumptions":
            color = "416EA3"
            merges += ["F5:\(final)5", "C7:\(final)7", "C16:\(final)16", "C30:D30", "C41:\(final)41"]
            for row in Array(8...14) + Array(17...28) { merges.append("E\(row):\(final)\(row)") }
            validations = [
                ("D5", "list", "\"1,2,3\"", ""), ("D20", "list", "\"1,2\"", ""),
                ("D8", "whole", "1900", "9989"), ("D9 D12 D19 D26:D28", "decimal", "0.000001", "1000000000000"),
                ("D10:D11 D13:D14", "decimal", "0", "1000000000000"), ("D17", "decimal", "0.00001", "1"),
                ("D18", "decimal", "-0.99", "1"), ("D21:D23", "decimal", "0", "1"), ("D24", "decimal", "-1", "1"),
                ("E32:\(end)34", "decimal", "-0.999", "5"), ("E37:\(end)39", "decimal", "-2", "1"),
            ]
            conditionals = [("D17:D18", "AND($D$20=1,$D$17&lt;=$D$18)"), ("D12", "D12&lt;=0")]
        case "Valuation":
            color = "10765C"
            widths = [2.4, 2.4, 36, 19, 3, 20, 14, 15, 15, 15]
            merges += ["C8:D8", "C19:D19", "F24:J24", "F29:J29", "C31:J31", "C32:J32", "C33:J33"]
            for r in 25...28 { merges.append("F\(r):G\(r)") }
            chart = #"<drawing r:id="rId1"/>"#
            conditionals = [
                ("H25:H26 H28", "IF(ISNUMBER(H25),ABS(H25)&gt;0.0001,TRUE)"),
                ("H27", "H27&lt;=0"), ("D6", "NOT(ISNUMBER(D6))"),
            ]
        case "Forecast":
            merges.append("C30:\(final)30")
            conditionals = [("E27:\(end)28", "ABS(E27)&gt;0.0001")]
        default:
            color = "557688"
            merges += ["C7:J7", "C17:J17", "C26:J26"]
        }
        if years > 6 && timeline { widths += Array(repeating: 15.0, count: years - 6) }
        let cols = widths.enumerated().map {
            #"<col min="\#($0.offset+1)" max="\#($0.offset+1)" width="\#($0.element)" customWidth="1"/>"#
        }.joined()
        let rows = Dictionary(grouping: data.cells.keys, by: \.row)
        for r in rows.keys.sorted() {
            let height = r == 2 ? 34 : (name == "Valuation" && r == 6 ? 33 : (r == 3 ? 25 : 21))
            body += #"<row r="\#(r)" ht="\#(height)" customHeight="1">"#
            for a in rows[r]!.sorted() {
                let cell = data.cells[a]!
                let (t, stored) = XML.cellContent(cell.value)
                let kind: String
                let value: String
                if let f = cell.formula {
                    kind = t
                    value = "<f>\(XML.escape(String(f.dropFirst())))</f>" + stored
                } else if case .text(let str) = cell.value {
                    kind = "inlineStr"
                    value = "<is><t xml:space=\"preserve\">\(XML.escape(str))</t></is>"
                } else {
                    kind = t
                    value = stored
                }
                let attr = kind.isEmpty ? "" : " t=\"\(kind)\""
                body += "<c r=\"\(a)\" s=\"\(cell.style)\"\(attr)>\(value)</c>"
            }
            body += "</row>"
        }
        let merged = merges.map { "<mergeCell ref=\"\($0)\"/>" }.joined()
        let rules = conditionals.enumerated().map {
            "<conditionalFormatting sqref=\"\($0.element.0)\"><cfRule type=\"expression\" dxfId=\"0\" priority=\"\($0.offset+1)\"><formula>\($0.element.1)</formula></cfRule></conditionalFormatting>"
        }.joined()
        let validation =
            validations.isEmpty
            ? ""
            : "<dataValidations count=\"\(validations.count)\">"
                + validations.map {
                    let upper = $0.3.isEmpty ? "" : "<formula2>\($0.3)</formula2>"
                    return
                        "<dataValidation type=\"\($0.1)\" showErrorMessage=\"1\" errorTitle=\"Check input\" error=\"Choose a value within the supported range.\" sqref=\"\($0.0)\"><formula1>\($0.2)</formula1>\(upper)</dataValidation>"
                }.joined() + "</dataValidations>"
        let view: String =
            timeline
            ? """
            <pane xSplit="3" ySplit="\(header)" topLeftCell="D\(header+1)" activePane="bottomRight" state="frozen"/>
            <selection pane="bottomRight" activeCell="D\(header+1)" sqref="D\(header+1)"/>
            """ : #"<selection activeCell="C5" sqref="C5"/>"#
        return XML.header + """
            <worksheet xmlns="\(XML.ns)" xmlns:r="\(XML.rel)">
            <sheetPr><tabColor rgb="FF\(color)"/><pageSetUpPr fitToPage="1"/></sheetPr>
            <sheetViews><sheetView workbookViewId="0" showGridLines="0" zoomScale="90">\(view)</sheetView></sheetViews>
            <sheetFormatPr defaultRowHeight="12"/><cols>\(cols)</cols><sheetData>\(body)</sheetData>
            <mergeCells count="\(merges.count)">\(merged)</mergeCells>\(rules)\(validation)
            <printOptions horizontalCentered="1"/>
            <pageMargins left="0.25" right="0.25" top="0.45" bottom="0.45" header="0.15" footer="0.15"/>
            <pageSetup orientation="landscape" fitToWidth="1" fitToHeight="1" paperSize="9"/>\(chart)</worksheet>
            """
    }
    private static func chart(_ book: Workbook, years: Int) -> String {
        func series(_ row: Int) -> String {
            let range = "Forecast!$E$\(row):$\(Address.letters(4+years))$\(row)"
            var points = ""
            for i in 0..<years {
                let cell = book[Ref("Forecast", Address(row, 5 + i))]
                if let n = cell.value.number {
                    points += "<c:pt idx=\"\(i)\"><c:v>\(decimal(n))</c:v></c:pt>"
                }
            }
            return
                "<c:numRef><c:f>\(range)</c:f><c:numCache><c:formatCode>0</c:formatCode><c:ptCount val=\"\(years)\"/>\(points)</c:numCache></c:numRef>"
        }
        return XML.header + """
            <c:chartSpace xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
            <c:lang val="en-US"/><c:chart><c:title><c:tx><c:rich><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr sz="1200" b="1"><a:solidFill><a:srgbClr val="112E39"/></a:solidFill></a:rPr><a:t>Unlevered cash flow (USD millions)</a:t></a:r></a:p></c:rich></c:tx><c:overlay val="0"/></c:title>
            <c:plotArea><c:layout/><c:barChart><c:barDir val="col"/><c:grouping val="clustered"/><c:varyColors val="0"/>
            <c:ser><c:idx val="0"/><c:order val="0"/><c:tx><c:v>Cash flow</c:v></c:tx><c:spPr><a:solidFill><a:srgbClr val="187961"/></a:solidFill><a:ln><a:noFill/></a:ln></c:spPr><c:invertIfNegative val="0"/>
            <c:cat>\(series(7))</c:cat><c:val>\(series(19))</c:val></c:ser>
            <c:gapWidth val="75"/><c:axId val="101"/><c:axId val="102"/></c:barChart>
            <c:catAx><c:axId val="101"/><c:scaling><c:orientation val="minMax"/></c:scaling><c:delete val="0"/><c:axPos val="b"/><c:tickLblPos val="low"/><c:crossAx val="102"/><c:crosses val="autoZero"/><c:auto val="1"/><c:lblAlgn val="ctr"/></c:catAx>
            <c:valAx><c:axId val="102"/><c:scaling><c:orientation val="minMax"/></c:scaling><c:delete val="0"/><c:axPos val="l"/><c:majorGridlines><c:spPr><a:ln><a:solidFill><a:srgbClr val="DFE9E8"/></a:solidFill></a:ln></c:spPr></c:majorGridlines>
            <c:numFmt formatCode="#,##0.0" sourceLinked="0"/><c:tickLblPos val="nextTo"/><c:crossAx val="101"/><c:crosses val="autoZero"/><c:crossBetween val="between"/></c:valAx>
            </c:plotArea><c:plotVisOnly val="1"/><c:dispBlanksAs val="gap"/></c:chart><c:spPr><a:ln><a:noFill/></a:ln></c:spPr></c:chartSpace>
            """
    }

    static func generate(_ book: Workbook, years: Int) throws -> Data {
        var parts = [String: String]()
        let ids = book.order.indices.map { $0 + 1 }
        func rels(_ links: [(String, String)]) -> String {
            let s = links.enumerated().map {
                "<Relationship Id=\"rId\($0.offset+1)\" Type=\"\(XML.rel)/\($0.element.0)\" Target=\"\($0.element.1)\"/>"
            }.joined()
            return XML.header + "<Relationships xmlns=\"\(XML.package)\">\(s)</Relationships>"
        }
        let sheets = ids.map { "<sheet name=\"\(book.order[$0-1])\" sheetId=\"\($0)\" r:id=\"rId\($0)\"/>" }.joined()
        let defined = book.names.keys.sorted().map { key -> String in
            let range = book.names[key]!
            func abs(_ a: Address) -> String { "$\(Address.letters(a.col))$\(a.row)" }
            let end = range.count == 1 ? "" : ":" + abs(range.last.address)
            return "<definedName name=\"\(key)\">'\(range.first.sheet)'!\(abs(range.first.address))\(end)</definedName>"
        }.joined()
        parts["_rels/.rels"] = rels([("officeDocument", "xl/workbook.xml")])
        parts["xl/workbook.xml"] =
            XML.header + """
                <workbook xmlns="\(XML.ns)" xmlns:r="\(XML.rel)"><bookViews><workbookView activeTab="0"/></bookViews>
                <sheets>\(sheets)</sheets><definedNames>\(defined)</definedNames><calcPr calcId="0" calcMode="auto" fullCalcOnLoad="1"/></workbook>
                """
        parts["xl/_rels/workbook.xml.rels"] = rels(
            ids.map { ("worksheet", "worksheets/sheet\($0).xml") } + [("styles", "styles.xml")])
        parts["xl/styles.xml"] = styles
        var types: [(String, String)] = [
            ("workbook.xml", "spreadsheetml.sheet.main"), ("styles.xml", "spreadsheetml.styles"),
            ("drawings/drawing1.xml", "drawing"), ("charts/chart1.xml", "drawingml.chart"),
        ]
        for i in ids {
            let file = "worksheets/sheet\(i).xml"
            parts["xl/" + file] = sheet(book.sheets[book.order[i - 1]]!, years: years)
            types.append((file, "spreadsheetml.worksheet"))
        }
        let overrides = types.map {
            "<Override PartName=\"/xl/\($0.0)\" ContentType=\"application/vnd.openxmlformats-officedocument.\($0.1)+xml\"/>"
        }.joined()
        parts["[Content_Types].xml"] =
            XML.header + """
                <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
                <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
                <Default Extension="xml" ContentType="application/xml"/>\(overrides)</Types>
                """
        parts["xl/worksheets/_rels/sheet1.xml.rels"] = rels([("drawing", "../drawings/drawing1.xml")])
        parts["xl/drawings/_rels/drawing1.xml.rels"] = rels([("chart", "../charts/chart1.xml")])
        parts["xl/drawings/drawing1.xml"] =
            XML.header + """
                <xdr:wsDr xmlns:xdr="http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
                <xdr:twoCellAnchor><xdr:from><xdr:col>5</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>7</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:from>
                <xdr:to><xdr:col>10</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>22</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:to>
                <xdr:graphicFrame macro=""><xdr:nvGraphicFramePr><xdr:cNvPr id="2" name="Annual unlevered cash flow"/><xdr:cNvGraphicFramePr/></xdr:nvGraphicFramePr>
                <xdr:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/></xdr:xfrm><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/chart">
                <c:chart xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" xmlns:r="\(XML.rel)" r:id="rId1"/></a:graphicData></a:graphic>
                </xdr:graphicFrame><xdr:clientData/></xdr:twoCellAnchor></xdr:wsDr>
                """
        parts["xl/charts/chart1.xml"] = chart(book, years: years)
        return try ExcelZIP.write(parts)
    }
}
