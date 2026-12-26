import AppKit
import Foundation
import LedgerCore
import SwiftUI
import UniformTypeIdentifiers

enum SectionChoice: String, CaseIterable {
    case audit = "Audit"
    case answer = "Agent"
    case inputs = "Inputs"
}

struct Snapshot {
    let file: ExcelFile?
    let model: ModelIndex
    let report: AuditReport
    let scope: LiveScope
    var book: Workbook { model.book }
    var live: Bool { file == nil }
    var inMemory: Bool { !live && file?.source == nil }
    init(file: ExcelFile) {
        self.file = file
        model = ModelIndex(file.book)
        report = model.audit()
        scope = .workbook
    }
    func refreshed(_ incoming: Workbook) -> Snapshot {
        // A fresh Excel read is compulsory before a live proposal. When every
        // grid, scope and calculation setting agrees, reuse the analysis.
        let same =
            incoming.identity == book.identity && incoming.name == book.name && incoming.order == book.order
            && incoming.selection == book.selection && incoming.active == book.active && incoming.limit == book.limit
            && incoming.names == book.names && incoming.manualCalculation == book.manualCalculation
            && incoming.iteration == book.iteration && incoming.date1904 == book.date1904
            && incoming.order.allSatisfy { name in
                guard let a = incoming.sheets[name], let b = book.sheets[name] else { return false }
                return a.cells == b.cells && a.protected == b.protected && a.hidden == b.hidden
            }
        return same ? self : Snapshot(live: incoming, scope: scope)
    }

    init(live: Workbook, scope: LiveScope) {
        file = nil
        model = ModelIndex(live)
        report = model.audit()
        self.scope = scope
    }
}
struct Entry: Identifiable {
    let id = UUID()
    let prompt: String
    let answer: Response
}
struct Revision {
    let before: Snapshot
    let after: Snapshot
    let changes: [Change]
}

@MainActor final class Session: ObservableObject {
    @Published var snapshot: Snapshot?
    @Published var demo = true
    @Published var section: SectionChoice = .audit
    @Published var answer: Response?
    @Published var reportOverride: AuditReport?
    @Published var log: [Entry] = []
    @Published var query = ""
    @Published var running: String?
    @Published var alert: String?
    @Published var message: String?
    @Published var pinned = true
    @Published var compact = false
    @Published var mode = Intelligence.auto
    @Published var draft = DCF()
    @Published var showCreator = false
    @Published var focusInput = UUID()
    @Published var inspected: Ref?
    @Published var expanded: String?
    @Published var watch = [Ref]()
    @Published var filter = ""
    @Published var severity: Severity?
    @Published var past: [Revision] = []
    @Published var future: [Revision] = []
    @Published var scope: LiveScope = .workbook
    @Published var dirty = false
    @Published var canCancel = false
    @Published var speechActive = false
    @Published var speechPending = false
    @Published var lastPrompt = ""
    @Published var viewVersion = UUID()
    @Published var disclosure: String?
    let speech = Dictation()
    weak var window: NSWindow?
    private var bridge: ExcelBridge?
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private var sendVoice = true
    var snapshotBook: Workbook? { snapshot?.book }
    var report: AuditReport? { reportOverride ?? snapshot?.report }
    var active: Bool { running != nil }
    var currentPreview: LedgerCore.Preview? { section == .answer ? answer?.preview : nil }
    var isLive: Bool { snapshot?.live == true }
    var canExport: Bool { snapshot?.file?.canExport ?? isLive }
    var sourceText: String {
        if isLive { return "Excel · \(snapshot?.scope.rawValue ?? "")" }
        if demo { return "Example" }
        return snapshot?.inMemory == true ? "Draft" : "File"
    }
    var actionTitle: String {
        if isLive { return "Apply in Excel" }
        if snapshot?.inMemory == true { return demo ? "Apply to example" : "Apply to draft" }
        return "Save a copy…"
    }

    func connection() throws -> ExcelBridge {
        if let bridge { return bridge }
        let bridge = try ExcelBridge()
        self.bridge = bridge
        return bridge
    }
    func begin(_ work: String, cancellable: Bool = true, _ block: @escaping @MainActor () async throws -> Void) {
        guard !active else { return }
        alert = nil
        message = nil
        running = work
        canCancel = cancellable
        let id = UUID()
        generation = id
        task = Task {
            defer {
                if self.generation == id {
                    self.running = nil
                    self.canCancel = false
                    self.task = nil
                }
            }
            do {
                try Task.checkCancellation()
                try await block()
            } catch is CancellationError {} catch {
                if !Task.isCancelled {
                    self.alert = error.localizedDescription
                    if self.compact { self.setCompact(false) }
                }
            }
        }
    }
    func cancel() {
        guard canCancel else { return }
        task?.cancel()
        generation = UUID()
        task = nil
        running = nil
        canCancel = false
    }
    func accept(_ new: Snapshot, example: Bool = false, reset: Bool = true, showAudit: Bool = true) {
        snapshot = new
        // Proposals belong to one snapshot. A refresh invalidates any visible
        // Apply action even if the next request is cancelled or fails.
        answer = nil
        reportOverride = nil
        severity = nil
        filter = ""
        expanded = new.report.findings.first?.id
        demo = example
        if reset {
            past.removeAll()
            future.removeAll()
            watch = []
            log = []
            query = ""
            lastPrompt = ""
            answer = nil
            dirty = false
            inspected = nil
        }
        if showAudit { section = .audit }
        viewVersion = UUID()
    }
    func canReplace() -> Bool {
        if !dirty || demo { return true }
        let question = NSAlert()
        question.messageText = "Save your draft first?"
        question.informativeText = "This model has only been edited in Ledgerline."
        question.addButton(withTitle: "Save…")
        question.addButton(withTitle: "Keep working")
        question.addButton(withTitle: "Discard draft")
        switch question.runModal() {
        case .alertFirstButtonReturn: return saveDraft(open: false)
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }
    func loadExample(drill: Bool = true) {
        guard !active, canReplace() else { return }
        begin("Preparing example") { [self] in
            let prepared = try await Task.detached(priority: .userInitiated) {
                let data = try DCF().excelData(drill: drill)
                return try Snapshot(
                    file: ExcelFile(data: data, name: drill ? "Northlake audit.xlsx" : "Northlake DCF.xlsx"))
            }.value
            try Task.checkCancellation()
            accept(prepared, example: true)
        }
    }
    func openCreator(_ model: DCF = DCF()) {
        guard !active else { return }
        draft = model
        showCreator = true
    }
    func create() {
        guard !active else { return }
        do { try draft.validate() } catch {
            alert = error.localizedDescription
            return
        }
        showCreator = false
        guard canReplace() else { return }
        let config = draft
        begin("Building DCF") { [self] in
            let result = try await Task.detached(priority: .userInitiated) {
                try Snapshot(file: ExcelFile(data: config.excelData(), name: config.company + " DCF.xlsx"))
            }.value
            try Task.checkCancellation()
            accept(result)
            dirty = true
            message = "Draft created. Review the assumptions before saving."
            section = .inputs
            query = ""
        }
    }
    func pickFile(title: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.allowedContentTypes = ["xlsx", "xlsm"].compactMap { UTType(filenameExtension: $0) }
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }
    func open(_ supplied: URL? = nil) {
        guard !active, let url = supplied ?? pickFile(title: "Inspect an Excel workbook"), canReplace() else { return }
        begin("Reading \(url.lastPathComponent)") { [self] in
            let prepared = try await Task.detached(priority: .userInitiated) { try Snapshot(file: ExcelFile(url: url)) }
                .value
            try Task.checkCancellation()
            accept(prepared)
        }
    }
    func compare() {
        guard let current = snapshot, !active, let url = pickFile(title: "Choose the earlier version") else { return }
        let watching = watch
        begin("Comparing workbooks") { [self] in
            var base = current
            if current.live {
                canCancel = false
                let book = try connection().read(current.scope, expecting: current.book.identity)
                base = await Task.detached { current.refreshed(book) }.value
                accept(base, reset: false, showAudit: false)
                canCancel = true
            }
            let model = base.model
            let response = try await Task.detached(priority: .userInitiated) {
                try model.differences(from: ExcelFile(url: url).book, watch: watching)
            }.value
            try Task.checkCancellation()
            display(response, prompt: "Compare with \(url.lastPathComponent)")
        }
    }
    func connect(_ area: LiveScope? = nil) {
        guard !active, canReplace() else { return }
        let region = area ?? scope
        begin("Waiting for Excel access") { [self] in
            try await ExcelBridge.authorizeConnection()
            try Task.checkCancellation()
            running = "Reading Excel"
            canCancel = false
            await Task.yield()
            let book = try connection().read(region)
            let result = await Task.detached { Snapshot(live: book, scope: region) }.value
            scope = region
            accept(result)
        }
    }
    func refresh() {
        guard let old = snapshot, !active else { return }
        if old.inMemory {
            showAudit()
            return
        }
        if let url = old.file?.source {
            open(url)
            return
        }
        begin("Refreshing Excel", cancellable: false) { [self] in
            let updated = try connection().read(old.scope, expecting: old.book.identity)
            let prepared = await Task.detached { old.refreshed(updated) }.value
            accept(prepared, example: false, reset: false)
            answer = nil
            inspected = updated.selection?.first
        }
    }

    private func outputURL(_ name: String, suffix: String) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: suffix) ?? .data]
        panel.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(
            of: ":", with: "-")
        panel.canCreateDirectories = true
        panel.message = "Choose a new name. Ledgerline leaves existing files intact."
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        if FileManager.default.fileExists(atPath: url.path) {
            alert = "That file already exists. Choose a new name."
            return nil
        }
        return url
    }
    @discardableResult func saveDraft(open: Bool) -> Bool {
        guard let current = snapshot, let file = current.file else { return false }
        if let url = file.source {
            if open { openExcel(url) } else { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            return true
        }
        guard let url = outputURL(file.book.name, suffix: "xlsx") else { return false }
        do {
            try file.data.write(to: url, options: .withoutOverwriting)
            let checked = try ExcelFile(url: url)
            accept(Snapshot(file: checked), example: false, reset: false)
            dirty = false
            past = []
            future = []
            answer = nil
            message = "Saved \(url.lastPathComponent)"
            if open { openExcel(url) }
            return true
        } catch {
            alert = error.localizedDescription
            return false
        }
    }
    func openExcel(_ url: URL) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.Excel") else {
            alert = "Microsoft Excel is unavailable. The workbook is saved."
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init()) { [weak self] _, error in
            if let error { Task { @MainActor in self?.alert = error.localizedDescription } }
        }
    }
    func exportReport() {
        guard let snapshot, let report,
            let url = outputURL(
                "Audit – " + (snapshot.book.name as NSString).deletingPathExtension + ".csv", suffix: "csv")
        else { return }
        do {
            try report.csv(in: snapshot.book).write(to: url, options: .withoutOverwriting)
            message = "Exported \(url.lastPathComponent)"
        } catch { alert = error.localizedDescription }
    }
    func showAudit() {
        section = .audit
        reportOverride = nil
        filter = ""
        severity = nil
        expanded = snapshot?.report.findings.first?.id
        viewVersion = UUID()
    }
    func importInputs() {
        guard let current = snapshot, !active, canExport,
            let url = pickFile(title: "Choose a newer workbook with the same layout")
        else { return }
        let watching = watch
        begin("Matching assumptions and forecast years") { [self] in
            var base = current
            if current.live {
                canCancel = false
                let book = try connection().read(current.scope, expecting: current.book.identity)
                base = await Task.detached { current.refreshed(book) }.value
                accept(base, reset: false, showAudit: false)
                canCancel = true
            }
            let model = base.model
            let answer = try await Task.detached(priority: .userInitiated) {
                try model.importInputs(from: ExcelFile(url: url).book, watch: watching)
            }.value
            try Task.checkCancellation()
            display(answer, prompt: "Updated inputs from \(url.lastPathComponent)")
        }
    }

    func submit(_ text: String? = nil) {
        let prompt = (text ?? query).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !active, !prompt.isEmpty else { return }
        if let config = try? DCF.request(prompt) {
            openCreator(config)
            return
        }
        let key = cleanLabel(prompt)
        if key == "connect excel" {
            connect()
            return
        }
        if key == "refresh" {
            refresh()
            return
        }
        if ["compare versions", "compare workbooks", "what changed", "compare files"].contains(key) {
            compare()
            return
        }
        if [
            "import inputs", "update from file", "import assumptions", "update inputs from file",
            "import updated inputs", "roll forward inputs",
        ].contains(key) {
            importInputs()
            return
        }
        guard let current = snapshot else {
            alert = "Open a model or connect Excel first."
            return
        }
        if compact { setCompact(false) }
        let context = inspected
        let watching = watch
        let intelligence = mode
        begin(intelligence == .onDevice ? "Asking local AI" : "Checking the model") { [self] in
            var base = current
            if current.live {
                canCancel = false
                let book = try connection().read(current.scope, expecting: current.book.identity)
                base = await Task.detached { current.refreshed(book) }.value
                accept(base, reset: false, showAudit: false)
                canCancel = true
            }
            let index = base.model
            let work = Task.detached(priority: .userInitiated) {
                try await LocalAgent.run(prompt, on: index, context: context, watch: watching, mode: intelligence)
            }
            let result = try await withTaskCancellationHandler {
                try await work.value
            } onCancel: {
                work.cancel()
            }
            try Task.checkCancellation()
            if text == nil { query = "" }
            display(result, prompt: prompt)
        }
    }
    func display(_ response: Response, prompt: String) {
        lastPrompt = prompt
        if let focus = response.context { inspected = focus }
        answer = response
        if let audit = response.audit {
            reportOverride = audit
            filter = ""
            severity = nil
            expanded = audit.findings.first?.id
            section = .audit
        } else {
            section = .answer
        }
        log.insert(Entry(prompt: prompt, answer: response), at: 0)
        if log.count > 12 { log.removeLast() }
        viewVersion = UUID()
    }
    func preview(_ changes: [Change]) {
        guard let current = snapshot, !active else { return }
        let watch = watch
        begin("Calculating impact") { [self] in
            let result = try await Task.detached { try Commands(current.model, watch: watch).preview(changes) }.value
            try Task.checkCancellation()
            display(result, prompt: changes.count == 1 ? changes[0].reason : "Review \(changes.count) changes")
        }
    }
    func apply() {
        guard let old = snapshot, let proposal = currentPreview, !proposal.blocked, !active, canExport else { return }
        var output: URL?
        if !old.live && !old.inMemory {
            output = outputURL((old.book.name as NSString).deletingPathExtension + " revised.xlsx", suffix: "xlsx")
            if output == nil { return }
        }
        let changes = proposal.changes
        let destination = output
        begin(old.live ? "Writing and verifying Excel" : "Verifying revised model", cancellable: false) { [self] in
            let updated: Snapshot
            if let file = old.file {
                updated = try await Task.detached {
                    let copy: ExcelFile
                    if let destination {
                        copy = try file.saveCopy(changes, to: destination)
                    } else {
                        copy = try file.revised(changes)
                    }
                    return Snapshot(file: copy)
                }.value
            } else {
                let result = try connection().apply(changes, to: old.book, scope: old.scope)
                updated = await Task.detached { Snapshot(live: result, scope: old.scope) }.value
            }
            past.append(Revision(before: old, after: updated, changes: changes))
            if past.count > 8 { past.removeFirst() }
            future = []
            let sample = demo
            accept(updated, example: sample, reset: false)
            answer = nil
            dirty = updated.inMemory
            let count = changes.count
            let changed = "\(count) \(count == 1 ? "cell" : "cells") verified"
            if updated.live {
                message = "\(changed) in Excel. Check the results before continuing."
            } else if destination != nil {
                message = "Copy saved. \(changed). Original unchanged."
            } else {
                message = "\(changed). \(updated.report.summary)"
            }
        }
    }
    func restore(redo: Bool = false) {
        guard !active, let current = snapshot, let item = redo ? future.last : past.last else { return }
        begin(redo ? "Reapplying changes" : "Restoring cells", cancellable: false) { [self] in
            let new: Snapshot
            if current.live {
                let changes = redo ? item.changes : item.changes.reversed().map(\.reversed)
                let book = try connection().apply(changes, to: current.book, scope: current.scope, undo: !redo)
                new = await Task.detached { current.refreshed(book) }.value
            } else {
                new = redo ? item.after : item.before
            }
            if redo {
                future.removeLast()
                past.append(item)
            } else {
                past.removeLast()
                future.append(item)
            }
            let sample = demo
            accept(new, example: sample, reset: false)
            answer = nil
            dirty = new.inMemory
            message =
                current.live || current.inMemory
                ? (redo ? "Edits reapplied." : "Previous values restored.")
                : "Returned to \(new.book.name). Saved copies are unchanged."
        }
    }
    func inspect(_ ref: Ref, downstream: Bool = false) {
        guard let snapshot else { return }
        inspected = ref
        display(snapshot.model.show(ref, downstream: downstream), prompt: "Trace \(ref)")
    }
    func jump(_ ref: Ref) {
        guard let snapshot else { return }
        inspected = ref
        if snapshot.live {
            do { try connection().focus(ref, in: snapshot.book) } catch { alert = error.localizedDescription }
        } else {
            inspect(ref)
        }
    }
    func toggleWatch(_ ref: Ref) {
        if watch.contains(ref) {
            watch.removeAll(where: { $0 == ref })
        } else {
            watch.insert(ref, at: 0)
            if watch.count > 4 { watch.removeLast() }
        }
    }
    func edit(_ ref: Ref) {
        query = "Set \(ref) to "
        inspected = ref
        focusInput = UUID()
    }
    func showHistory(_ entry: Entry) {
        // Never reactivate stale proposals. Re-run their request against the
        // current snapshot before presenting a new Apply action.
        if entry.answer.preview != nil {
            query = entry.prompt
            section = .answer
            answer = nil
            focusInput = UUID()
        } else {
            answer = entry.answer
            lastPrompt = entry.prompt
            section = .answer
            viewVersion = UUID()
        }
    }
    func setCompact(_ enabled: Bool) {
        guard let window, enabled != compact else { return }
        compact = enabled
        let frame = window.frame
        let newHeight: CGFloat = enabled ? 152 : min(764, window.screen?.visibleFrame.height ?? 720)
        window.minSize = NSSize(width: 390, height: enabled ? 150 : 500)
        window.maxSize = NSSize(width: 740, height: enabled ? 165 : CGFloat.greatestFiniteMagnitude)
        window.setFrame(
            NSRect(
                x: frame.minX, y: max(window.screen?.visibleFrame.minY ?? 0, frame.maxY - newHeight),
                width: frame.width, height: newHeight), display: true, animate: true)
        focusInput = UUID()
    }
    func toggleSpeech() {
        if speechActive || speechPending {
            speech.stop(submit: true)
            return
        }
        guard !active else { return }
        alert = nil
        speechPending = true
        let original = query
        speech.start(
            onReady: { [weak self] in
                self?.speechPending = false
                self?.speechActive = true
            },
            onText: { [weak self] text in self?.query = text },
            onEnd: { [weak self] submit, error in
                guard let self else { return }
                self.speechActive = false
                self.speechPending = false
                if let error { self.alert = error }
                if submit && self.sendVoice && error == nil && !self.query.isEmpty && self.query != original {
                    self.submit()
                }
                if !submit && error == nil { self.query = original }
            })
    }
}
