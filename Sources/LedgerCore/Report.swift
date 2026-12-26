import Foundation

extension AuditReport {
    /// All CSV fields are untrusted, including formulas, labels and sheet names.
    public func csv(in book: Workbook) -> Data {
        func field(_ raw: String) -> String {
            var s = raw.replacingOccurrences(of: "\0", with: "")
            let check = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if let first = check.first, "=+-@＝＋－＠".contains(first) { s = "'" + s }
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        var lines = ["Severity,Sheet,Cell,Finding,Reason,Contents,Result,Proposed formula"]
        for issue in findings {
            let c = book[issue.ref]
            let row = [
                issue.severity.label, issue.ref.sheet, issue.ref.address.description, issue.title,
                issue.detail, c.content, c.displayed, issue.repair?.after.formula ?? "",
            ]
            lines.append(row.map(field).joined(separator: ","))
        }
        for ref in downstreamErrors {
            lines.append(
                [
                    "Downstream", ref.sheet, ref.address.description, "Dependent error", "", book[ref].content,
                    book[ref].displayed, "",
                ].map(field).joined(separator: ","))
        }
        for note in notes {
            lines.append(["Scope", "", "", "Coverage", note, "", "", ""].map(field).joined(separator: ","))
        }
        return Data(("\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n").utf8)
    }
}
