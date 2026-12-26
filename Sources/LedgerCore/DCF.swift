import Foundation

extension Workbook {
    var isNativeDCF: Bool {
        order == ["Valuation", "Assumptions", "Forecast", "Sensitivity"]
            && sheets["Assumptions"]?["C17"].value.string == "WACC"
            && sheets["Valuation"]?["C6"].value.string == "Implied value per share"
    }
    func isDCFAssumptionRate(_ ref: Ref) -> Bool {
        guard ref.sheet == "Assumptions", isNativeDCF else { return false }
        let a = ref.address
        return (a.col == 4 && [17, 18, 21, 22, 23, 24, 26, 27].contains(a.row))
            || (a.col >= 5 && ((32...34).contains(a.row) || (37...39).contains(a.row)))
    }
}

/// Monetary inputs in millions of USD. Periods run from the end of the base year.
/// The default company and every default assumption are illustrative.
public struct DCF: Sendable, Codable {
    public var company = "Northlake Components"
    public var year = 2025
    public var years = 5
    public var revenue = 1000.0
    public var growth = 0.07
    public var ebitMargin = 0.19
    public var cash = 80.0
    public var debt = 260.0
    public var shares = 65.0
    public var investments = 0.0
    public var minority = 0.0
    public var wacc = 0.095
    public var terminal = 0.025
    public var tax = 0.25
    public var da = 0.035
    public var capex = 0.05
    public var nwc = 0.12
    public var multiple = 10.0
    public var useExit = false
    public var source = "Illustrative inputs. Replace the blue cells with your own assumptions."
    public init() {}

    public func validate() throws {
        guard (3...10).contains(years), (1900...9989).contains(year), (1...75).contains(company.count),
            !company.contains("\n"), !company.contains("\r")
        else {
            throw LedgerError("Use a company name up to 75 characters, a valid base year, and 3 to 10 forecast years.")
        }
        guard (0.00001...1).contains(wacc), (-1.0...1.0).contains(terminal), terminal < wacc || useExit else {
            throw LedgerError("WACC must be positive and exceed terminal growth for a perpetuity valuation.")
        }
        guard [revenue, shares, multiple].allSatisfy({ $0.isFinite && $0 > 0 }),
            [cash, debt, investments, minority].allSatisfy({ $0.isFinite && $0 >= 0 }),
            (0...1).contains(tax), (0...1).contains(capex), (0...1).contains(da),
            (-1...1).contains(nwc), (-0.95...5).contains(growth), (-2...1).contains(ebitMargin)
        else {
            throw LedgerError(
                "Review input units. Sales, shares and multiples must be positive. Enter rates as percentages.")
        }
    }

    public func workbook(drill: Bool = false) throws -> Workbook {
        try validate()
        let last = Address.letters(4 + years)
        var inputs = Sheet("Assumptions")
        var forecast = Sheet("Forecast")
        var value = Sheet("Valuation")
        var grid = Sheet("Sensitivity")
        func head(_ sheet: inout Sheet, _ title: String, _ subtitle: String) {
            sheet.text("C2", title, .title)
            sheet.text("C3", subtitle, .note)
        }
        head(&inputs, "\(company)     Assumptions", source)
        inputs.text("C5", "Scenario", .totalLabel)
        inputs.number("D5", 1, .inputInteger)
        inputs.formula("E5", #"IF(D5=1,"Base",IF(D5=2,"Downside",IF(D5=3,"Upside","Invalid case")))"#, .caseLabel)
        inputs.text("F5", "1 Base     2 Downside     3 Upside", .note)
        inputs.text("C7", "Starting balances in USD millions, except shares", .band)
        let rows: [(Int, String, Double, Style, String)] = [
            (
                8, "Base year", Double(year), .inputInteger,
                "Period end for the valuation. Forecasts begin one year later."
            ),
            (9, "Revenue", revenue, .inputMoney, "Last annual sales before the forecast."),
            (10, "Cash", cash, .inputMoney, "Non-operating cash available to equity holders."),
            (11, "Total debt", debt, .inputMoney, "Interest-bearing debt. Enter a positive amount."),
            (12, "Diluted shares", shares, .inputNumber, "Millions of shares on a fully diluted basis."),
            (
                13, "Other investments", investments, .inputMoney,
                "Non-operating assets excluded from operating cash flow."
            ),
            (
                14, "Minority and preferred claims", minority, .inputMoney,
                "Claims senior to common equity, excluding debt."
            ),
            (17, "WACC", wacc, .inputPercent, "Annual discount rate applied to unlevered free cash flow."),
            (18, "Terminal growth", terminal, .inputPercent, "Long-run nominal growth. Keep this below WACC."),
            (19, "Exit EV / EBITDA", multiple, .inputMultiple, "Alternative terminal value using final-year EBITDA."),
            (20, "Terminal method", useExit ? 2 : 1, .inputInteger, "1 Perpetuity growth     2 Exit multiple"),
            (21, "Tax rate", tax, .inputPercent, "No immediate tax credit for an operating loss."),
            (22, "D&A / revenue", da, .inputPercent, "Annual depreciation and amortization as a share of sales."),
            (23, "Capex / revenue", capex, .inputPercent, "Capital investment as a share of sales."),
            (24, "NWC / revenue", nwc, .inputPercent, "Operating working capital, excluding financing and cash."),
            (26, "WACC step", 0.005, .inputPercent, "Row spacing in the sensitivity tables."),
            (27, "Terminal growth step", 0.005, .inputPercent, "Column spacing in the growth table."),
            (28, "Exit multiple step", 1, .inputMultiple, "Column spacing in the multiple table."),
        ]
        inputs.text("C16", "Valuation and reinvestment", .band)
        for (r, label, n, style, note) in rows {
            inputs.text("C\(r)", label, style == .inputPercent ? .rateLabel : .label)
            inputs.number("D\(r)", n, style)
            inputs.text("E\(r)", note, .note)
        }
        inputs.text("C25", "Opening working capital", .label)
        inputs.formula("D25", "D9*D24", .money)
        inputs.text("E25", "Uses the same sales ratio as the forecast. Override with an actual if available.", .note)
        inputs.text("C30", "Operating drivers", .band)
        inputs.text("C31", "Revenue growth", .totalLabel)
        inputs.text("C36", "EBIT margin", .totalLabel)
        for (i, label) in ["Base", "Downside", "Upside"].enumerated() {
            inputs.text("C\(32+i)", label, .rateLabel)
            inputs.text("C\(37+i)", label, .rateLabel)
        }
        inputs.text(
            "C41", "The active rows above feed the forecast. Each year and case can be edited separately.", .note)

        head(
            &forecast, "\(company)     Operating forecast",
            "USD millions. Cash outflows are negative. Cash flows occur at each year-end.")
        forecast.text("C5", "Active scenario", .label)
        forecast.formula("D5", "Assumptions!E5", .caseLabel)
        forecast.text("C7", "Year ending", .band)
        forecast.formula("D7", "Assumptions!D8", .year)
        forecast.formula("D8", "Assumptions!D9", .linkTotal)
        forecast.formula("D17", "Assumptions!D25", .linkNumber)
        for (r, t) in [
            (8, "Revenue"), (9, "Revenue growth"), (10, "EBIT margin"), (11, "Operating income"),
            (12, "Cash tax on EBIT"),
            (13, "Net operating profit after tax"), (15, "Depreciation and amortization"), (16, "Capital expenditure"),
            (17, "Operating working capital"), (18, "Cash effect of change in NWC"), (19, "Unlevered free cash flow"),
            (21, "Period"), (22, "Discount factor"), (23, "PV of free cash flow"), (25, "EBITDA"),
            (27, "Cash flow check"), (28, "Working capital check"),
        ] {
            forecast.text(
                "C\(r)", t,
                [8, 13, 19, 23, 25].contains(r) ? .totalLabel : [9, 10, 22].contains(r) ? .rateLabel : .label)
        }
        forecast.text(
            "C30", "Checks should equal zero. The first compares cash flow to cash earnings less investment.", .note)
        for i in 0..<years {
            let col = Address.letters(i + 5)
            let prev = Address.letters(i + 4)
            inputs.formula("\(col)30", "$D$8+\(i+1)", .year)
            for (base, n) in [(32, growth), (37, ebitMargin)] {
                let f = "IF($D$5=1,\(col)\(base),IF($D$5=2,\(col)\(base+1),IF($D$5=3,\(col)\(base+2),\"Invalid\")))"
                inputs.formula("\(col)\(base-1)", f, .totalPercent)
                for j in 0..<3 {
                    let shift = [0.0, -1.0, 1.0][j] * (base == 32 ? 0.03 : 0.02)
                    inputs.number("\(col)\(base+j)", min(base == 32 ? 5 : 1, n + shift), .inputPercent)
                }
            }
            func line(_ row: Int, _ f: String, _ style: Style = .number) {
                forecast.formula("\(col)\(row)", f, style)
            }
            line(7, "\(prev)7+1", .year)
            line(8, "\(prev)8*(1+\(col)9)", .total)
            line(9, "Assumptions!\(col)31", .linkPercent)
            line(10, "Assumptions!\(col)36", .linkPercent)
            line(11, "\(col)8*\(col)10")
            line(12, "-MAX(0,\(col)11)*Assumptions!$D$21", .linkNumber)
            line(13, "SUM(\(col)11:\(col)12)", .total)
            line(15, "\(col)8*Assumptions!$D$22", .linkNumber)
            line(16, "-\(col)8*Assumptions!$D$23", .linkNumber)
            line(17, "\(col)8*Assumptions!$D$24", .linkNumber)
            line(18, "\(prev)17-\(col)17")
            line(19, "SUM(\(col)13,\(col)15:\(col)16,\(col)18)", .total)
            line(21, "\(col)7-$D$7", .integer)
            line(22, "1/(1+Assumptions!$D$17)^\(col)21", .linkPercent)
            line(23, "\(col)19*\(col)22", .total)
            line(25, "\(col)11+\(col)15", .total)
            line(27, "\(col)19-(\(col)25+\(col)12+\(col)16-\(col)17+\(prev)17)", .check)
            line(28, "\(prev)17-\(col)18-\(col)17", .check)
        }

        head(
            &value, "\(company)     Discounted cash flow",
            "Year-end valuation in USD millions, except per-share amounts. Review the blue inputs on Assumptions.")
        value.text("C5", "Active scenario", .label)
        value.formula("D5", "Assumptions!E5", .caseLabel)
        value.text("F5", "As of year-end", .label)
        value.formula("G5", "Assumptions!D8", .integer)
        value.text("C6", "Implied value per share", .heroLabel)
        value.formula("D6", "D26", .hero)
        value.text("F6", "WACC", .label)
        value.formula("G6", "Assumptions!D17", .percent)
        value.text("C8", "Discounted cash flows", .band)
        value.text("C19", "Equity bridge", .band)
        let terminalCF =
            "(Forecast!\(last)13+Forecast!\(last)15+Forecast!\(last)16)*(1+Assumptions!D18)-Forecast!\(last)17*Assumptions!D18"
        let bridge: [(Int, String, String, Style)] = [
            (10, "PV of forecast cash flows", "SUM(Forecast!E23:\(last)23)", .money),
            (11, "Final-year free cash flow", "Forecast!\(last)19", .number),
            (12, "Final-year EBITDA", "Forecast!\(last)25", .number),
            (13, "First terminal cash flow", terminalCF, .number),
            (14, "Perpetuity value", "IF(G6>Assumptions!D18,D13/(G6-Assumptions!D18),\"Check WACC\")", .number),
            (15, "Exit multiple value", "D12*Assumptions!D19", .number),
            (
                16, "Selected terminal value", "IF(Assumptions!D20=1,D14,IF(Assumptions!D20=2,D15,\"Check method\"))",
                .number
            ),
            (17, "PV of terminal value", "IF(ISNUMBER(D16),D16*Forecast!\(last)22,\"Review\")", .number),
            (18, "Enterprise value", "IF(ISNUMBER(D17),D10+D17,\"Review\")", .total),
            (20, "Add cash", "Assumptions!D10", .money),
            (21, "Less debt", "-Assumptions!D11", .number),
            (22, "Add other investments", "Assumptions!D13", .number),
            (23, "Less other claims", "-Assumptions!D14", .number),
            (24, "Equity value", "IF(ISNUMBER(D18),D18+SUM(D20:D23),\"Review\")", .total),
            (25, "Diluted shares", "Assumptions!D12", .number),
            (26, "Value per share", "IF(AND(D25>0,ISNUMBER(D24)),D24/D25,\"Review\")", .price),
            (28, "Terminal value / EV", "IF(AND(ISNUMBER(D18),D18<>0),D17/D18,\"n.m.\")", .percent),
            (
                29, "Terminal method",
                "IF(Assumptions!D20=1,\"Growth\",IF(Assumptions!D20=2,\"Exit multiple\",\"Invalid\"))", .label
            ),
        ]
        for (r, t, f, s) in bridge {
            value.text("C\(r)", t, s == .total || s == .price ? .totalLabel : s == .percent ? .rateLabel : .label)
            value.formula("D\(r)", f, s)
        }
        value.text(
            "C31",
            "The perpetuity case grows operating cash profit and capex, then deducts working capital required for long-run growth.",
            .note)
        value.text(
            "C32", "Exit value uses final-year EBITDA. Both terminal values are discounted to the base year-end.", .note
        )
        value.text("C33", source, .note)
        value.text("F24", "Valuation checks", .band)
        value.text("F25", "Discounting", .label)
        value.formula("H25", "D10-NPV(G6,Forecast!E19:\(last)19)", .check)
        value.text("F26", "Equity bridge", .label)
        value.formula("H26", "IF(ISNUMBER(D6),D6*D25-SUM(D20:D23)-D18,\"Review\")", .check)
        value.text("F27", "Growth spread", .label)
        value.formula("H27", "G6-Assumptions!D18", .percent)
        value.text("F28", "Sensitivity", .label)
        value.formula(
            "H28", "IF(ISNUMBER(D6),IF(Assumptions!D20=1,Sensitivity!G11,Sensitivity!G21)-D6,\"Review\")", .check)
        value.text("F29", "Checks should be zero. Growth spread must be positive for perpetuity.", .note)

        head(
            &grid, "\(company)     Sensitivity",
            "Implied USD per share. Each row changes WACC. The center uses the current inputs for that method.")
        grid.text("C5", "Active scenario", .label)
        grid.formula("D5", "Assumptions!E5", .caseLabel)
        grid.text("C7", "Perpetuity growth", .band)
        grid.text("C17", "Exit EV / EBITDA", .band)
        for start in [8, 18] {
            grid.text("D\(start)", "WACC", .rateLabel)
            let growthGrid = start == 8
            for j in 0..<5 {
                let col = Address.letters(5 + j)
                let r = start + 1 + j
                let t = growthGrid ? "18" : "19"
                let step = growthGrid ? "27" : "28"
                grid.formula(
                    "\(col)\(start)", "Assumptions!$D$\(t)+(\(j-2))*Assumptions!$D$\(step)",
                    growthGrid ? .linkPercent : .linkMultiple)
                grid.formula("D\(r)", "Assumptions!$D$17+(\(j-2))*Assumptions!$D$26", .linkPercent)
            }
            for r in (start + 1)...(start + 5) {
                grid.formula("C\(r)", "NPV($D\(r),Forecast!$E$19:$\(last)$19)", .linkNumber)
                for j in 0..<5 {
                    let c = Address.letters(5 + j)
                    let w = "$D\(r)"
                    let g = "\(c)$\(start)"
                    let cf =
                        "((Forecast!$\(last)$13+Forecast!$\(last)$15+Forecast!$\(last)$16)*(1+\(g))-Forecast!$\(last)$17*\(g))"
                    let endValue = growthGrid ? "\(cf)/(\(w)-\(g))" : "Valuation!$D$12*\(g)"
                    let valid = growthGrid ? "\(w)>\(g)" : "\(g)>0"
                    let pv = "(\(endValue))/(1+\(w))^Forecast!$\(last)$21"
                    let price = "($C\(r)+\(pv)+SUM(Valuation!$D$20:$D$23))/Valuation!$D$25"
                    grid.formula(
                        "\(c)\(r)", "IF(AND(\(valid),\(w)>0,Valuation!$D$25>0),\(price),\"n.m.\")",
                        j == 2 && r == start + 3 ? .focusPrice : .priceLight)
                }
            }
            grid.text("C\(start)", "PV of forecast cash flows", .label)
        }
        grid.text("C26", "n.m. indicates an invalid discount rate, growth spread, exit multiple or share count.", .note)
        var book = Workbook("\(company) DCF.xlsx", sheets: [value, inputs, forecast, grid])
        for (key, loc) in [
            "WACC": "Assumptions!D17", "Terminal_Growth": "Assumptions!D18", "Tax_Rate": "Assumptions!D21",
            "Price_Per_Share": "Valuation!D6", "Enterprise_Value": "Valuation!D18", "Equity_Value": "Valuation!D24",
            "Revenue_Growth": "Assumptions!E32:\(last)32", "EBIT_Margin": "Assumptions!E37:\(last)37",
            "Diluted_Shares": "Assumptions!D12", "Exit_Multiple": "Assumptions!D19", "Scenario": "Assumptions!D5",
        ] {
            book.names[key.uppercased()] = book.block(loc)
        }
        if drill {
            let second = Ref("Forecast", Address(11, 6))
            let mid = Ref("Forecast", Address(16, 4 + (years + 1) / 2))
            let missing = Ref("Forecast", Address(15, 6))
            book[second] = book[second].withFormula("=#REF!*F10")
            book[mid] = book[mid].withNumber(-17.5)
            book[missing] = Cell(style: Style.linkNumber.rawValue)
            book.name = "Northlake audit exercise.xlsx"
        }
        return FormulaEngine(book).recalculated(clearUnknown: true)
    }

    public func excelData(drill: Bool = false) throws -> Data {
        let model = try workbook(drill: drill)
        if !drill {
            for ref in model.refs where model[ref].formula != nil {
                let cell = model[ref]
                guard !cell.value.isError, cell.value != .blank else {
                    throw LedgerError("Calculation failed at \(ref).")
                }
            }
        }
        return try DCFWriter.generate(model, years: years)
    }
}

extension Sheet {
    mutating func text(_ a: String, _ text: String, _ style: Style) {
        self[a] = Cell(.text(text), style: style.rawValue)
    }
    mutating func number(_ a: String, _ n: Double, _ style: Style) {
        self[a] = Cell(.number(n), style: style.rawValue, percent: style.percent)
    }
    mutating func formula(_ a: String, _ f: String, _ style: Style) {
        self[a] = Cell(.blank, formula: "=" + f, style: style.rawValue, percent: style.percent)
    }
}
