#if DEBUG
import Foundation
import AppKit
import SwiftUI
import LedgerCore

extension AppController {
    /// Used only by an explicit development run. Captures come from the
    /// same NSHostingView that ships in the application.
    func runCaptures(_ dir: URL) {
        Task { @MainActor in
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let broken = try Snapshot(
                    file: ExcelFile(data: DCF().excelData(drill: true), name: "Northlake audit.xlsx"))
                let clean = try Snapshot(file: ExcelFile(data: DCF().excelData(), name: "Northlake DCF.xlsx"))
                session.accept(broken, example: true)
                window.setFrameAutosaveName("")
                window.appearance = NSAppearance(named: .aqua)
                window.orderFront(nil)
                @MainActor func snap(_ name: String, width: CGFloat = 452, height: CGFloat = 725) async throws {
                    window.setContentSize(NSSize(width: width, height: height))
                    try await Task.sleep(for: .milliseconds(330))
                    guard let view = window.contentView else { throw LedgerError("Window not ready.") }
                    view.layoutSubtreeIfNeeded()
                    view.displayIfNeeded()
                    guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                        throw LedgerError("Capture unavailable.")
                    }
                    view.cacheDisplay(in: view.bounds, to: image)
                    guard let data = image.representation(using: .png, properties: [:]) else {
                        throw LedgerError("PNG not available.")
                    }
                    try data.write(to: dir.appendingPathComponent(name + ".png"))
                }
                try await snap("audit")
                session.expanded = nil
                try await snap("narrow", width: 390, height: 525)
                let review = try Commands(broken.model).preview(broken.report.repairs)
                session.display(review, prompt: "Repair all")
                try await snap("repairs")
                let demoBefore = broken.book
                let asFile = try Snapshot(
                    file: ExcelFile(
                        data: broken.file!.data, name: "Forecast model.xlsx",
                        source: dir.appendingPathComponent("Forecast model.xlsx")))
                session.accept(asFile)
                try await snap("file", width: 410, height: 660)
                var mirrored = demoBefore
                mirrored.identity = "fixture"
                mirrored.selection = mirrored.block("Forecast!F11")
                session.accept(Snapshot(live: mirrored, scope: .workbook))
                try await snap("connected", width: 410, height: 660)
                session.accept(clean, example: true)
                window.appearance = NSAppearance(named: .darkAqua)
                try await snap("dark")
                session.accept(broken, example: true)
                try await snap("dark-audit")
                session.accept(clean, example: true)
                window.appearance = NSAppearance(named: .aqua)
                session.section = .inputs
                try await snap("inputs")
                session.section = .answer
                session.answer = nil
                try await snap("agent")
                session.compact = true
                window.minSize = NSSize(width: 390, height: 140)
                try await snap("compact", width: 402, height: 125)
                session.compact = false
                window.minSize = NSSize(width: 390, height: 510)
                let result = try await LocalAgent.run("Raise WACC by 50 bps", on: clean.model, mode: .direct)
                session.display(result, prompt: "Raise WACC by 50 bps")
                try await snap("whatif", width: 390, height: 625)
                session.apply()
                while session.active { try await Task.sleep(for: .milliseconds(25)) }
                guard session.alert == nil, session.snapshotBook?.sheets["Assumptions"]?["D17"].value.number == 0.10
                else { throw LedgerError(session.alert ?? "Apply failed.") }
                session.restore()
                while session.active { try await Task.sleep(for: .milliseconds(25)) }
                guard session.snapshotBook?.sheets["Assumptions"]?["D17"].value.number == 0.095 else {
                    throw LedgerError("Undo failed.")
                }
                session.restore(redo: true)
                while session.active { try await Task.sleep(for: .milliseconds(25)) }
                guard session.snapshotBook?.sheets["Assumptions"]?["D17"].value.number == 0.10 else {
                    throw LedgerError("Redo failed.")
                }
                session.alert = "The source changed since your preview. Refresh and review the changes."
                try await snap("error")
                try "Apply, undo, redo verified".write(
                    to: dir.appendingPathComponent("status.txt"), atomically: true, encoding: .utf8)
                exit(0)
            } catch {
                try? error.localizedDescription.write(
                    to: dir.appendingPathComponent("error.txt"), atomically: true, encoding: .utf8)
                exit(1)
            }
        }
    }

    /// Writes are guarded by the exact name of a newly generated fixture.
    /// Never read an unrelated open workbook, close an existing file, or quit Excel.
    func runExcelCheck(_ dir: URL) {
        Task { @MainActor in
            let url = dir.appendingPathComponent("Ledgerline-check-" + UUID().uuidString + ".xlsx")
            let log = dir.appendingPathComponent("excel-check.txt")
            var entries = [String]()
            func record(_ text: String) {
                entries.append(text)
                try? entries.joined(separator: "\n").write(to: log, atomically: true, encoding: .utf8)
            }
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try DCF().excelData().write(to: url, options: .withoutOverwriting)
                record("Fixture: " + url.lastPathComponent)
                guard let excel = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.Excel")
                else {
                    throw LedgerError("Excel is not installed.")
                }
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = false
                _ = try await NSWorkspace.shared.open([url], withApplicationAt: excel, configuration: cfg)
                record("Waiting for macOS Automation permission.")
                try await ExcelBridge.authorizeConnection()
                record("Automation access confirmed.")
                let bridge = try ExcelBridge()
                let title = url.lastPathComponent
                let probe = NSAppleScript(
                    source: "tell application \"Microsoft Excel\" to get name of active workbook")!
                var ready = false
                for _ in 0..<25 {
                    try await Task.sleep(for: .milliseconds(400))
                    var error: NSDictionary?
                    if probe.executeAndReturnError(&error).stringValue == title {
                        ready = true
                        break
                    }
                    if let error, (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue == -1712 {
                        throw LedgerError("Excel did not respond to the automation request in time.")
                    }
                    if let error, (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue == -1743 {
                        throw LedgerError("Excel Automation permission denied.")
                    }
                }
                guard ready else { throw LedgerError("Excel did not make the isolated fixture active.") }
                record("Excel opened the fixture.")
                let start = Date()
                let book = try bridge.read()
                guard book.name == title, let id = book.identity, book.order.count == 4,
                    let d6 = book.ref("Valuation!D6"),
                    let addr = book.ref("Assumptions!D17"), let price = book[d6].value.number,
                    abs(price - 30.8256522218) < 0.0001
                else { throw LedgerError("Unexpected workbook, sheet count or price in live snapshot.") }
                record(
                    "Read \(book.formulaCount) formulas and \(book.count) cells in \(Date().timeIntervalSince(start))s. Excel price \(price)."
                )
                try bridge.focus(addr, in: book)
                let selection = try bridge.read(.selection, expecting: id)
                guard selection.selection?.first == addr, selection[addr].value.number == 0.095 else {
                    throw LedgerError("Selection failed.")
                }
                record("Jump and selection read passed.")
                let model = ModelIndex(book)
                let changes = try model.edits(target: addr.description, amount: .init(0.09), mode: .set)
                let editStart = Date()
                let after = try bridge.apply(changes, to: book)
                guard let changed = after[d6].value.number, changed > price, after[addr].value.number == 0.09 else {
                    throw LedgerError("Recalculation failed.")
                }
                record(
                    "Excel verified WACC and price \(changed) after edit in \(Date().timeIntervalSince(editStart))s.")
                do {
                    _ = try bridge.apply(changes, to: book)
                    throw LedgerError("A stale proposal was accepted.")
                } catch {
                    guard error.localizedDescription.contains("changed") else { throw error }
                    record("Stale proposal rejected.")
                }
                let undone = try bridge.apply(changes.map(\.reversed), to: after, undo: true)
                guard let restored = undone[d6].value.number, abs(restored - price) < 0.00001 else {
                    throw LedgerError("Undo failed.")
                }
                record("Undo verified. Excel restored \(restored).")
                let close = NSAppleScript(
                    source: "tell application \"Microsoft Excel\" to close workbook \"\(title)\" saving no")
                var error: NSDictionary?
                _ = close?.executeAndReturnError(&error)
                if let error { throw LedgerError("Check Excel fixture close: \(error)") }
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
