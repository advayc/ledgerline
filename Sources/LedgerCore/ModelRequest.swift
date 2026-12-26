import Foundation

extension DCF {
    /// Prefill a review form. Never attach assumed historic values to a ticker
    /// or imply the request fetched a filing.
    public static func request(_ raw: String) throws -> DCF? {
        var s = Commands.normalize(raw)
        guard
            s.capture(
                #"^(?:(?:build|create|make|start|generate|give me|could i get|new)\s+)?(?:me\s+)?(?:(?:a|an|new)\s+)*(?:(?:\d+|three|four|five|six|seven|eight|nine|ten)[ -]year\s+)?(?:dcf|discounted cash flow)\b"#
            ) != nil
        else { return nil }
        var dcf = DCF()
        if let term = s.capture(#"(\d+|three|four|five|six|seven|eight|nine|ten)[ -]year"#) {
            let words = ["three", "four", "five", "six", "seven", "eight", "nine", "ten"]
            dcf.years = Int(term[1]) ?? ((words.firstIndex(of: term[1].lowercased()) ?? 2) + 3)
            s = s.replacingOccurrences(of: term[0], with: "")
        }
        if let title = s.capture(#"\bfor\s+(.+?)(?:\s+(?:with|using|at|assuming|based on|over)\b|,|$)"#),
            !title[1].isEmpty, Int(title[1]) == nil
        {
            dcf.company = String(title[1].prefix(75))
            s = s.replacingOccurrences(of: title[1], with: "")
        }
        s = s.replacingRegex(#"\bterminal growth rate\b"#, with: "terminal growth")
        let pairs: [(String, WritableKeyPath<DCF, Double>)] = [
            ("wacc|discount rate|hurdle rate", \.wacc), ("terminal growth|perpetual growth", \.terminal),
            ("revenue growth|sales growth|(?<!terminal )(?<!perpetual )growth", \.growth),
            ("operating margin|ebit margin|(?<!ebitda )margin", \.ebitMargin), ("tax rate|tax", \.tax),
            ("capex", \.capex), ("d&a|depreciation", \.da), ("nwc|working capital", \.nwc),
            ("cash", \.cash), ("debt", \.debt), ("diluted shares|shares", \.shares),
            ("revenue(?! growth)|sales(?! growth)", \.revenue), ("exit multiple|ev/ebitda", \.multiple),
        ]
        let usingMultiple = s.capture(#"\b(?:exit multiple|multiple method|ev/ebitda)\b"#) != nil
        for (alias, path) in pairs {
            let numeric =
                #"(?<![\d,.])([+-]?\$?(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?\s*(?:%|percent|mm\b|million\b|m\b|bn\b|billion\b|b\b|x\b)?)(?!\d|,\d)"#
            let label = "\\b(?:" + alias + ")\\b"
            let forward = s.capture(label + #"\s*(?:(?:of|at|to|is|=)\s*)?"# + numeric)
            let reverse = s.capture(numeric + #"\s*"# + label)
            guard let match = forward ?? reverse else { continue }
            let text = match[1].lowercased()
            let multiplier = text.capture(#"(?:bn|billion|b)$"#) == nil ? 1.0 : 1000.0
            let cleaned = text.replacingRegex(#"(?:mm|million|m|bn|billion|b)$"#, with: "")
            if let amount = Quantity(cleaned) { dcf[keyPath: path] = amount.value * multiplier }
            s = s.replacingOccurrences(of: match[0], with: " ")
        }
        if usingMultiple { dcf.useExit = true }
        dcf.source = "User inputs and illustrative defaults. No historical data was fetched. Review every assumption."
        return dcf
    }
}
