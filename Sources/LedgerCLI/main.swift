import Foundation
import LedgerCore

let help = """
    Ledgerline  ·  Excel modelling tools
        ledger audit MODEL.xlsx [--csv REPORT.csv]
        ledger ask MODEL.xlsx "set WACC to 9%" [--ai | --direct] [--save-as COPY.xlsx]
        ledger compare BEFORE.xlsx AFTER.xlsx [--watch Sheet!A1]
        ledger update MODEL.xlsx NEWER.xlsx [--save-as COPY.xlsx]
        ledger dcf OUTPUT.xlsx [--drill] [--name COMPANY] [--wacc 9%] [--growth 7%] [--years 5]
        ledger bench MODEL.xlsx [--runs 15]
        ledger status

    No command overwrites the input file. The default agent uses local AI for unrecognized requests.
    Only --save-as commits an edit. Exit status 1 indicates a failed command, not audit findings.
    """

func printResponse(_ answer: Response) {
    print(answer.title)
    print(answer.text)
    if let report = answer.audit {
        for f in report.findings.prefix(100) {
            print("\(f.severity.label)  \(f.ref)  \(f.title)  \(f.detail)")
        }
        for note in report.notes { print(note) }
    }
    if let preview = answer.preview {
        for change in preview.changes {
            print("\(change.ref)   \(change.before.content) → \(change.after.content)   \(change.reason)")
        }
        for effect in preview.effects { print("\(effect.ref)  \(effect.label)   \(effect.before) → \(effect.after)") }
        for warning in preview.warnings { print("! \(warning)") }
        if preview.blocked { print("Cannot apply this proposal.") }
    }
    for row in answer.rows {
        print(
            [row.ref?.description, row.title, row.value, row.detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(
                separator: "   "))
    }
    if !answer.path.isEmpty { print(answer.path.joined(separator: " → ")) }
    if answer.elapsed > 0 { print(String(format: "%.1f ms", answer.elapsed * 1000)) }
}

func benchmark(_ url: URL, count: Int) async throws {
    guard (1...100).contains(count) else { throw LedgerError("Choose 1 to 100 runs.") }
    var durations: [String: [Double]] = [:]
    for trial in 0...count {
        let clock = ContinuousClock()
        var last = clock.now
        let start = last
        func record(_ key: String, from: ContinuousClock.Instant? = nil) {
            let now = clock.now
            let parts = ((from ?? last).duration(to: now)).components
            if trial > 0 {
                durations[key, default: []].append(Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15)
            }
            last = now
        }
        let file = try ExcelFile(url: url)
        record("read")
        let model = ModelIndex(file.book)
        record("index")
        let audit = model.audit()
        record("audit")
        record("open+index+audit", from: start)
        if trial == 0 {
            print(
                "\(file.book.name) · \(file.book.count) stored cells · \(file.book.formulaCount) formulas · \(audit.summary)"
            )
        }
        let repeated = try await LocalAgent.run("audit", on: model, mode: .direct)
        guard repeated.audit?.findings.count == audit.findings.count else {
            throw LedgerError("Repeated audit changed on an identical snapshot.")
        }
        record("audit unchanged snapshot")
        if model.isNativeModel && audit.errors == 0 {
            let update =
                model.book.sheets["Assumptions"]?["D17"].value.number == 0.09 ? "set WACC to 10%" : "set WACC to 9%"
            for prompt in ["trace Valuation!D6", update, "compare cases", "sensitivity WACC from 8% to 12%"] {
                let answer = try await LocalAgent.run(prompt, on: model, mode: .direct)
                guard answer.preview?.blocked != true, answer.preview != nil || !answer.rows.isEmpty else {
                    throw LedgerError("Benchmark verification failed for \(prompt).")
                }
                record(prompt)
            }
            let export = try DCF().excelData()
            guard export.count > 1000 else { throw LedgerError("Empty DCF.") }
            record("generate xlsx")
        }
        if !audit.repairs.isEmpty && model.isNativeModel {
            let preview = try model.preview(audit.repairs)
            guard !preview.blocked else { throw LedgerError("Blocked repair.") }
            record("preview repairs")
            let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".xlsx")
            let fixed = try file.saveCopy(preview.changes, to: target)
            record("write+readback")
            defer { try? FileManager.default.removeItem(at: target) }
            guard ModelIndex(fixed.book).audit().findings.isEmpty else {
                throw LedgerError("Repaired workbook did not pass.")
            }
            record("open+audit+repair+verify", from: start)
        }
    }
    print("milliseconds, \(count) runs after 1 warmup")
    for key in durations.keys.sorted() {
        let sorted = durations[key]!.sorted()
        let median = (sorted[(count - 1) / 2] + sorted[count / 2]) / 2
        print(key, String(format: "median %.2f  p95 %.2f", median, sorted[Int(ceil(Double(count) * 0.95)) - 1]))
    }
}

func run() async throws {
    var args = Array(CommandLine.arguments.dropFirst())
    func flag(_ name: String) -> Bool {
        guard let i = args.firstIndex(of: name) else { return false }
        args.remove(at: i)
        return true
    }
    func option(_ name: String) throws -> String? {
        guard let i = args.firstIndex(of: name) else { return nil }
        guard args.indices.contains(i + 1) else { throw LedgerError("Missing value after \(name).") }
        let val = args[i + 1]
        args.removeSubrange(i...i + 1)
        return val
    }
    func take() throws -> String {
        guard !args.isEmpty else { throw LedgerError(help) }
        return args.removeFirst()
    }
    func url() throws -> URL { URL(fileURLWithPath: try take()) }
    func end() throws { if !args.isEmpty { throw LedgerError("Unexpected arguments. \(help)") } }
    let action = args.isEmpty ? "help" : try take()
    switch action {
    case "status":
        print(LocalAgent.status)
    case "dcf":
        let target = try url()
        var dcf = DCF()
        let drill = flag("--drill")
        if let name = try option("--name") { dcf.company = name }
        if let value = try option("--years") { dcf.years = Int(value) ?? -1 }
        for (name, key) in [
            ("--wacc", \DCF.wacc), ("--growth", \DCF.growth), ("--terminal", \DCF.terminal),
            ("--margin", \DCF.ebitMargin), ("--tax", \DCF.tax), ("--revenue", \DCF.revenue), ("--debt", \DCF.debt),
            ("--cash", \DCF.cash), ("--shares", \DCF.shares),
        ] {
            if let value = try option(name) {
                guard let q = Quantity(value) else { throw LedgerError("Invalid quantity \(value).") }
                if ["--cash", "--revenue", "--shares", "--debt"].contains(name) {
                    let factors = ["millions": 1.0, "thousands": 0.001, "billions": 1000.0, "": 1.0]
                    guard let factor = factors[q.unit] else {
                        throw LedgerError("Enter \(name) as a balance in USD millions or a share count in millions.")
                    }
                    dcf[keyPath: key] = q.value * factor
                } else {
                    guard ["", "%", "bp", "pt"].contains(q.unit) else { throw LedgerError("Enter \(name) as a rate.") }
                    dcf[keyPath: key] = q.value
                }
            }
        }
        try end()
        guard target.pathExtension.lowercased() == "xlsx" else { throw LedgerError("Use an .xlsx filename.") }
        let data = try dcf.excelData(drill: drill)
        let file = try ExcelFile(data: data, name: target.lastPathComponent)
        try data.write(to: target, options: .withoutOverwriting)
        print(target.path, ModelIndex(file.book).audit().summary)
    case "update":
        let current = try ExcelFile(url: url())
        let newer = try ExcelFile(url: url())
        let out = try option("--save-as")
        try end()
        let response = try ModelIndex(current.book).importInputs(from: newer.book)
        printResponse(response)
        if let out {
            guard let preview = response.preview, !preview.blocked else {
                throw LedgerError("No verified update to write.")
            }
            let copy = try current.saveCopy(preview.changes, to: URL(fileURLWithPath: out))
            print("Verified \(copy.book.name).", ModelIndex(copy.book).audit().summary)
        }
    case "compare":
        let before = try ExcelFile(url: url())
        let after = try ExcelFile(url: url())
        let model = ModelIndex(after.book)
        var watching = [Ref]()
        if let requested = try option("--watch") {
            watching = try model.resolve(requested)
        }
        try end()
        printResponse(model.differences(from: before.book, watch: watching))
    case "bench":
        let file = try url()
        let count = Int(try option("--runs") ?? "15") ?? 0
        try end()
        try await benchmark(file, count: count)
    case "ask", "audit":
        let file = try ExcelFile(url: url())
        let index = ModelIndex(file.book)
        let out = try option("--save-as")
        let csv = try option("--csv")
        let mode: Intelligence = flag("--direct") ? .direct : flag("--ai") ? .onDevice : .auto
        let prompt = action == "audit" ? "audit" : try take()
        try end()
        let answer = try await LocalAgent.run(prompt, on: index, mode: mode)
        printResponse(answer)
        if let csv {
            guard let report = answer.audit else { throw LedgerError("Use --csv with an audit.") }
            try report.csv(in: file.book).write(to: URL(fileURLWithPath: csv), options: .withoutOverwriting)
        }
        if let out {
            guard let preview = answer.preview, !preview.blocked else {
                throw LedgerError("No valid preview to write.")
            }
            let copy = try file.saveCopy(preview.changes, to: URL(fileURLWithPath: out))
            print("Verified \(copy.book.name).", ModelIndex(copy.book).audit().summary)
        }
    case "help", "-h", "--help": print(help)
    default: throw LedgerError(help)
    }
}

do { try await run() } catch {
    FileHandle.standardError.write(Data("Ledgerline: \(error.localizedDescription)\n".utf8))
    exit(1)
}
