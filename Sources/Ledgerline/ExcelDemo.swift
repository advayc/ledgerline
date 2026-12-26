#if DEBUG
import AppKit
import LedgerCore
import SwiftUI

/// Repeatable validation and product captures on a disposable copy of the
/// public Almarai FCFF example. The same panel, agent and edit logic ship.
extension AppController {
    func runPublicModelDemo(source: URL, directory: URL, live: Bool) {
        Task { @MainActor in
            let log = directory.appendingPathComponent("result.txt")
            var lines: [String] = []
            func record(_ line: String) {
                lines.append(line)
                try? (lines.joined(separator: "\n") + "\n").write(to: log, atomically: true, encoding: .utf8)
            }
            do {
                let files = FileManager.default
                try files.createDirectory(at: directory, withIntermediateDirectories: true)
                let fixture = directory.appendingPathComponent(
                    live ? "Almarai FCFF \(UUID().uuidString.prefix(8)).xlsx" : "Almarai FCFF.xlsx")
                let original = try ExcelFile(url: source)
                let address = Ref("Input sheet", Address(23, 2))
                let price = Ref("Stories to Numbers", Address(39, 4))
                let baseRate = 0.175
                let newRate = 0.18
                guard original.book.sheets["Input sheet"]?["B4"].value == .text("Almarai"),
                    original.book[address].value.number == baseRate,
                    original.book[price].formula != nil
                else { throw LedgerError("Choose the public Almarai FCFF workbook, with its original tax rate.") }
                try original.data.write(to: fixture, options: .withoutOverwriting)
                record("Fixture: " + fixture.lastPathComponent)
                let file = try ExcelFile(url: fixture)
                let bridge: ExcelBridge?
                let initial: Snapshot
                if live {
                    guard let excel = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.Excel")
                    else { throw LedgerError("Microsoft Excel is unavailable.") }
                    record("Waiting for macOS Automation permission.")
                    // Check permission before opening the disposable workbook.
                    let config = NSWorkspace.OpenConfiguration()
                    if NSRunningApplication.runningApplications(withBundleIdentifier: "com.microsoft.Excel").isEmpty {
                        _ = try await NSWorkspace.shared.openApplication(at: excel, configuration: config)
                    }
                    try await ExcelBridge.authorizeConnection()
                    record("Automation access confirmed.")
                    _ = try await NSWorkspace.shared.open([fixture], withApplicationAt: excel, configuration: config)
                    let connection = try session.connection()
                    let title = fixture.lastPathComponent
                    let stem = fixture.deletingPathExtension().lastPathComponent
                    func matchesTitle(_ value: String?) -> Bool {
                        guard let value else { return false }
                        return value == title || value == stem
                    }
                    let probe = NSAppleScript(
                        source: """
                            with timeout of 5 seconds
                                tell application "Microsoft Excel" to get (name of active workbook) as text
                            end timeout
                            """)!
                    var found = false
                    var automationError: Int?
                    for _ in 0..<20 {
                        try await Task.sleep(for: .milliseconds(300))
                        var error: NSDictionary?
                        if matchesTitle(probe.executeAndReturnError(&error).stringValue) {
                            found = true
                            break
                        }
                        automationError = (error?[NSAppleScript.errorNumber] as? NSNumber)?.intValue
                    }
                    guard found else {
                        let detail = automationError.map { " Excel error \($0)." } ?? ""
                        throw LedgerError("The disposable Almarai workbook is not active in Excel." + detail)
                    }
                    let book = try connection.read()
                    guard matchesTitle(book.name), book.identity != nil,
                        book.formulaCount > 1_000, book[address].value.number == baseRate,
                        book[price].formula != nil
                    else { throw LedgerError("Unexpected live workbook contents. No edit was made.") }
                    bridge = connection
                    initial = Snapshot(live: book, scope: .workbook)
                    try connection.focus(address, in: book)
                    let selection = try connection.read(.selection, expecting: book.identity)
                    guard selection.selection?.first == address, selection[address].value.number == baseRate
                    else { throw LedgerError("Live selection did not match the input.") }
                    record(
                        "Excel read \(book.order.count) sheets and \(book.formulaCount) formulas. Verified jump to \(address)."
                    )
                } else {
                    initial = Snapshot(file: file)
                    bridge = nil
                    record(
                        "Saved-file test. Read \(initial.book.order.count) sheets and \(initial.book.formulaCount) formulas."
                    )
                }
                guard let baseline = initial.book[price].value.number else {
                    throw LedgerError("The starting valuation is unavailable.")
                }
                window.setFrameAutosaveName("")
                window.appearance = NSAppearance(named: .aqua)
                window.setContentSize(NSSize(width: 474, height: 720))
                window.orderFront(nil)
                session.accept(initial)
                session.watch = [price]
                @MainActor func capture(_ name: String) async throws {
                    try await Task.sleep(for: .milliseconds(300))
                    guard let view = window.contentView else { throw LedgerError("Panel unavailable.") }
                    view.layoutSubtreeIfNeeded()
                    view.displayIfNeeded()
                    guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
                    else { throw LedgerError("Panel capture unavailable.") }
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    guard let data = bitmap.representation(using: .png, properties: [:])
                    else { throw LedgerError("PNG export failed.") }
                    try data.write(to: directory.appendingPathComponent(name + ".png"), options: .atomic)
                }
                try await capture("01-audit")
                let request = "Set effective tax rate to 18%"
                session.section = .answer
                session.query = request
                try await capture("02-request")
                // Use the exact address if the live Excel snapshot has multiple
                // labels matching the same tax metric.
                let response: Response
                do {
                    response = try await LocalAgent.run(request, on: initial.model, watch: [price], mode: .direct)
                } catch {
                    let exact = "Set \(address) to 18%"
                    session.query = exact
                    let result = try await LocalAgent.run(exact, on: initial.model, watch: [price], mode: .direct)
                    session.display(result, prompt: exact)
                    response = result
                    record("Used the exact tax input address.")
                }
                let displayPrompt = session.query
                session.query = ""
                session.display(response, prompt: displayPrompt)
                guard let preview = response.preview, !preview.blocked, preview.changes.count == 1,
                    preview.changes[0].ref == address,
                    preview.changes[0].after.value.number == newRate
                else { throw LedgerError("The preview did not select the expected tax input.") }
                try await capture("03-preview")
                let after: Snapshot
                if let bridge {
                    session.apply()
                    while session.active { try await Task.sleep(for: .milliseconds(50)) }
                    guard session.alert == nil, let result = session.snapshot, result.live
                    else { throw LedgerError(session.alert ?? "Live apply did not finish.") }
                    after = result
                    var staleRefused = false
                    do { _ = try bridge.apply(preview.changes, to: initial.book) } catch {
                        staleRefused = error.localizedDescription.localizedCaseInsensitiveContains("changed")
                    }
                    guard staleRefused else { throw LedgerError("A stale Excel edit was not rejected.") }
                    record("Stale Excel preview refused.")
                } else {
                    let copy = try file.saveCopy(
                        preview.changes, to: directory.appendingPathComponent("Almarai reviewed.xlsx"))
                    after = Snapshot(file: copy)
                    session.accept(after)
                    session.message = "Copy saved. 1 cell verified. Original unchanged."
                }
                guard after.book[address].value.number == newRate,
                    let revised = after.book[price].value.number, revised < baseline
                else { throw LedgerError("Edited rate or recalculated value did not match.") }
                let audit = after.model.differences(from: initial.book, watch: [price])
                guard audit.rows.count == 1, audit.rows[0].ref == address
                else { throw LedgerError("Unexpected additional input or formula changes.") }
                record("Verified \(address) 17.5% → 18%. \(price) \(baseline) → \(revised).")
                session.display(audit, prompt: "Compare with the original model")
                try await capture("04-verified")
                if let bridge {
                    session.restore()
                    while session.active { try await Task.sleep(for: .milliseconds(50)) }
                    guard session.alert == nil, let restored = session.snapshotBook,
                        restored[address].value.number == baseRate,
                        let result = restored[price].value.number, abs(result - baseline) < 0.00001
                    else { throw LedgerError(session.alert ?? "Undo did not restore Excel's original value.") }
                    record("Undo restored the original tax rate and valuation in Excel.")
                    try await capture("05-undone")
                    try bridge.closeTestWorkbook(expecting: restored.identity ?? "")
                }
                guard try Data(contentsOf: source) == original.data, try Data(contentsOf: fixture) == original.data
                else { throw LedgerError("The original workbook or disposable input was saved over.") }
                record("PASS")
                exit(0)
            } catch {
                record("FAILED " + error.localizedDescription)
                exit(1)
            }
        }
    }
}
#endif
