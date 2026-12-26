import AppKit
import Carbon
import Foundation

public enum LiveScope: String, CaseIterable, Codable, Sendable {
    case workbook = "Workbook"
    case sheet = "Sheet"
    case selection = "Selection"
}

/// AppleScript is fixed at build time. Prompt text, workbook names, cell
/// contents and values are passed only as typed Apple event arguments.
@MainActor
public final class ExcelBridge {
    private let script: NSAppleScript
    private typealias AE = NSAppleEventDescriptor
    public init() throws {
        guard let program = NSAppleScript(source: Self.source) else {
            throw LedgerError("Cannot initialize the Excel connection.")
        }
        var problem: NSDictionary?
        guard program.compileAndReturnError(&problem) else { throw Self.failure(problem) }
        script = program
    }
    /// macOS can wait indefinitely for the first Automation consent dialog.
    /// Keep that wait off the app's UI thread and allow a switch to file mode.
    public static func authorizeConnection() async throws {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.microsoft.Excel").isEmpty else {
            throw LedgerError("Open your workbook in Microsoft Excel first, or choose Open file.")
        }
        let status = await Task.detached(priority: .userInitiated) { () -> OSStatus in
            let target = NSAppleEventDescriptor(bundleIdentifier: "com.microsoft.Excel")
            guard let address = target.aeDesc else { return OSStatus(procNotFound) }
            return AEDeterminePermissionToAutomateTarget(address, typeWildCard, typeWildCard, true)
        }.value
        try Task.checkCancellation()
        switch Int(status) {
        case 0: return
        case -1743, -1744, -10004:
            throw LedgerError(
                "Allow Excel under System Settings → Privacy & Security → Automation → Ledgerline, or use Open file.")
        case procNotFound: throw LedgerError("Open Microsoft Excel, then reconnect.")
        default: throw LedgerError("Couldn’t reach Microsoft Excel (\(status)). Open a saved workbook instead.")
        }
    }
    private static func failure(_ details: NSDictionary?) -> LedgerError {
        let code = (details?[NSAppleScript.errorNumber] as? NSNumber)?.intValue
        switch code {
        case -1743, -10004:
            return LedgerError(
                "Excel access was denied. Enable Ledgerline under System Settings → Privacy & Security → Automation, or open a saved workbook."
            )
        case -1712: return LedgerError("Excel timed out. Leave cell editing mode, close any dialog, then refresh.")
        default: return LedgerError(details?[NSAppleScript.errorMessage] as? String ?? "Excel did not respond.")
        }
    }

    private func call(_ handler: String, _ items: [AE] = []) throws -> AE {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.microsoft.Excel").isEmpty
        else { throw LedgerError("Open your model in Microsoft Excel, then connect again.") }
        let call = AE(
            eventClass: AEEventClass(kASAppleScriptSuite), eventID: AEEventID(kASSubroutineEvent),
            targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        call.setParam(AE(string: handler), forKeyword: AEKeyword(keyASSubroutineName))
        let params = AE.list()
        for item in items { params.insert(item, at: 0) }
        call.setParam(params, forKeyword: AEKeyword(keyDirectObject))
        var error: NSDictionary?
        let reply = script.executeAppleEvent(call, error: &error)
        if error != nil { throw Self.failure(error) }
        return reply
    }
    private static let errorNames: Set<String> = [
        "#REF!", "#NAME?", "#N/A", "#VALUE!", "#DIV/0!", "#NUM!", "#NULL!", "#SPILL!", "#CALC!", "#CONNECT!",
        "#BLOCKED!", "#FIELD!", "#BUSY!", "#GETTING_DATA",
    ]
    private static func scalar(_ event: AE?) -> Scalar {
        guard let event else { return .blank }
        switch event.descriptorType {
        case typeNull, 0x6D73_6E67: return .blank
        case typeType where event.typeCodeValue == 0x6D73_6E67: return .blank
        case typeBoolean, typeTrue, typeFalse: return .bool(event.booleanValue)
        case typeSInt16, typeSInt32, typeSInt64, typeIEEE32BitFloatingPoint, typeIEEE64BitFloatingPoint, typeUInt32:
            let value = event.doubleValue
            return value.isFinite ? .number(value) : .error("#NUM!")
        default:
            let text = event.stringValue ?? ""
            if text.isEmpty { return .blank }
            return errorNames.contains(text.uppercased()) ? .error(text) : .text(text)
        }
    }
    private static func row(_ data: AE, row: Int, height: Int, width: Int) throws -> [Scalar] {
        if data.descriptorType != typeAEList {
            guard height == 1 && width == 1 else {
                throw LedgerError("Excel returned a partial range. Try a smaller selection.")
            }
            return [scalar(data)]
        }
        if data.atIndex(1)?.descriptorType != typeAEList {
            guard data.numberOfItems == height * width else { throw LedgerError("Excel returned an incomplete row.") }
            return (0..<width).map { scalar(data.atIndex(row * width + $0 + 1)) }
        }
        guard data.numberOfItems == height, let group = data.atIndex(row + 1), group.numberOfItems == width else {
            throw LedgerError("Excel returned an incomplete selection. Select one rectangular range.")
        }
        return (1...width).map { scalar(group.atIndex($0)) }
    }
    public func read(_ scope: LiveScope = .workbook, expecting: String? = nil) throws -> Workbook {
        let reply = try call("snapshot", [AE(string: scope.rawValue), AE(string: expecting ?? "")])
        return try Self.decode(reply, scope: scope, expecting: expecting)
    }
    static func decode(_ reply: NSAppleEventDescriptor, scope: LiveScope, expecting: String? = nil) throws -> Workbook {
        guard let identity = reply.atIndex(1)?.stringValue, !identity.isEmpty,
            let title = reply.atIndex(2)?.stringValue,
            let active = reply.atIndex(3)?.stringValue, let slices = reply.atIndex(5), slices.numberOfItems > 0
        else {
            let shape = (1...8).map { field in
                reply.atIndex(field).map { String($0.descriptorType, radix: 16) } ?? "-"
            }.joined(separator: ", ")
            throw LedgerError("Excel returned an incomplete workbook snapshot (\(shape); \(reply.numberOfItems) fields).")
        }
        guard expecting == nil || expecting == identity else {
            throw LedgerError("The Excel workbook changed. Reconnect before editing.")
        }
        var remaining = 150_000
        var sheets = [Sheet]()
        var names = Set<String>()
        for i in 1...slices.numberOfItems {
            guard let data = slices.atIndex(i), let name = data.atIndex(1)?.stringValue,
                let bounds = Block(data.atIndex(2)?.stringValue ?? "", defaultSheet: name),
                let values = data.atIndex(3), let formulas = data.atIndex(4)
            else {
                throw LedgerError("Unsupported Excel range. Select one rectangle and retry.")
            }
            guard !name.isEmpty, names.insert(name.lowercased()).inserted, bounds.first.sheet == name else {
                throw LedgerError("Excel returned overlapping worksheet data. Refresh the connection.")
            }
            var sheet = Sheet(name)
            sheet.protected = data.atIndex(5)?.booleanValue == true
            sheet.hidden = data.atIndex(6)?.booleanValue == true
            let h = bounds.last.address.row - bounds.first.address.row + 1
            let w = bounds.last.address.col - bounds.first.address.col + 1
            guard h * w <= remaining else { throw LedgerError("Choose a smaller Excel range.") }
            remaining -= h * w
            for r in 0..<h {
                let rowValues = try Self.row(values, row: r, height: h, width: w)
                let rowFormulas = try Self.row(formulas, row: r, height: h, width: w)
                for c in 0..<w {
                    let v = rowValues[c]
                    let f = rowFormulas[c]
                    let formula: String?
                    if case .text(let s) = f, s.hasPrefix("="), f != v { formula = s } else { formula = nil }
                    if formula != nil || v != .blank {
                        sheet.cells[bounds.first.address.offset(r, c)] = Cell(v, formula: formula)
                    }
                }
            }
            sheets.append(sheet)
        }
        var result = Workbook(title, sheets: sheets)
        result.identity = identity
        result.active = active
        result.selection = Block(reply.atIndex(4)?.stringValue ?? "", defaultSheet: active)
        if scope == .selection {
            guard let region = result.selection, region.first.sheet == active,
                region.count <= 150_000, result.order == [active],
                Block(slices.atIndex(1)?.atIndex(2)?.stringValue ?? "", defaultSheet: active) == region
            else {
                throw LedgerError("Excel changed the selection. Choose a single rectangle and reconnect.")
            }
            result.limit = region
        }
        result.iteration = reply.atIndex(6)?.booleanValue == true
        result.manualCalculation = reply.atIndex(7)?.booleanValue == true
        result.date1904 = reply.atIndex(8)?.booleanValue == true
        if scope != .workbook {
            result.partial = true
            result.notes.append(
                "Only the Excel \(scope.rawValue.lowercased()) was read. Dependencies outside it are unavailable.")
        }
        for name in result.order {
            for a in result.sheets[name]!.cells.keys {
                let ref = Ref(name, a)
                if result[ref].value.number != nil,
                    result.isDCFAssumptionRate(ref) || Metric.match(result.label(ref))?.rate == true
                {
                    result[ref].percent = true
                }
            }
        }
        return result
    }

    public func focus(_ ref: Ref, in book: Workbook) throws {
        guard let id = book.identity, ref.address.valid, book.sheets[ref.sheet] != nil else {
            throw LedgerError("Reconnect Excel to jump to a cell.")
        }
        _ = try call("revealcell", [AE(string: id), AE(string: ref.sheet), AE(string: ref.address.description)])
    }
    private func descriptor(_ cell: Cell) throws -> (String, AE) {
        if let f = cell.formula { return ("formula", AE(string: f)) }
        if let n = cell.value.number, n.isFinite { return ("number", AE(double: n)) }
        if cell.empty { return ("blank", AE(string: "")) }
        throw LedgerError("Only numeric inputs, blank cells and supported formulas can be changed.")
    }
    public func apply(_ changes: [Change], to book: Workbook, scope: LiveScope = .workbook, undo: Bool = false) throws
        -> Workbook
    {
        guard let id = book.identity, !changes.isEmpty, changes.count <= 200 else {
            throw LedgerError("Connect Excel and preview between 1 and 200 changes.")
        }
        _ = try book.applying(changes)
        let args = AE.list()
        for change in changes {
            if let f = change.after.formula, !undo && !FormulaRefs.allowed(f) {
                throw LedgerError("Unsafe formula at \(change.ref).")
            }
            let (beforeKind, before) = try descriptor(change.before)
            let (afterKind, after) = try descriptor(change.after)
            let item = AE.list()
            for field in [
                AE(string: change.ref.sheet), AE(string: change.ref.address.description),
                AE(string: beforeKind), before, AE(string: afterKind), after,
            ] { item.insert(field, at: 0) }
            args.insert(item, at: 0)
        }
        let current = try read(scope, expecting: id)
        guard scope != .selection || current.selection == book.selection else {
            throw LedgerError("The Excel selection changed. Refresh before applying.")
        }
        guard current.order == book.order, current.count == book.count, current.date1904 == book.date1904,
            current.manualCalculation == book.manualCalculation, current.iteration == book.iteration,
            book.refs.allSatisfy({ current[$0].sameInput(as: book[$0]) })
        else {
            throw LedgerError("The workbook changed since the preview. Refresh it and review your request again.")
        }
        _ = try call("commitcells", [AE(string: id), args])
        do {
            let after = try read(scope, expecting: id)
            for change in changes {
                let cell = after[change.ref]
                if !cell.sameInput(as: change.after) && !almostEqual(cell.value.number, change.after.value.number) {
                    throw LedgerError("Read-back mismatch at \(change.ref).")
                }
            }
            return after
        } catch {
            throw LedgerError(
                "Excel accepted the edit, but read-back failed. Check the workbook before retrying. \(error.localizedDescription)"
            )
        }
    }

    #if DEBUG
    public func closeTestWorkbook(expecting identity: String) throws {
        guard !identity.isEmpty else { throw LedgerError("Missing test workbook identity.") }
        _ = try call("closefixture", [AE(string: identity)])
    }
    #endif

    static let source = """
        on gettarget(expected)
            tell application "Microsoft Excel"
                if (count of workbooks) = 0 then error "Open a workbook in Microsoft Excel first."
                set wb to active workbook
                set token to full name of wb as text
                if expected is not "" and token is not expected then error "The active workbook changed. Reconnect before editing."
                return {wb, token}
            end tell
        end gettarget

        on snapshot(region, expected)
            with timeout of 20 seconds
                tell application "Microsoft Excel"
                    set {wb, token} to my gettarget(expected)
                    set sheetTitle to name of active sheet
                    set chosen to ""
                    try
                        set chosen to get address (selection) row absolute false column absolute false reference style A1 external false
                    end try
                    set budget to 150000
                    set pages to {}
                    if region is "Workbook" then
                        set tabs to name of every worksheet of wb
                    else
                        set tabs to {sheetTitle}
                    end if
                    repeat with tabName in tabs
                        set tabTitle to contents of tabName
                        set ws to worksheet tabTitle of wb
                        if region is "Selection" then
                            if chosen is "" or chosen contains "," then error "Select a single rectangle in Excel."
                            set regionRef to range chosen of ws
                        else
                            set regionRef to used range of ws
                        end if
                        set n to (count of rows of regionRef) * (count of columns of regionRef)
                        set budget to budget - n
                        if budget < 0 then error "The used range exceeds 150,000 cells. Choose Sheet or Selection, or inspect the saved file."
                        set boundsText to get address regionRef row absolute false column absolute false reference style A1 external false
                        set rawValues to value2 of regionRef
                        set rawFormulas to formula of regionRef
                        set isLocked to protect contents of ws
                        set isHidden to (visible of ws is not sheet visible)
                        set end of pages to {tabTitle, boundsText, rawValues, rawFormulas, isLocked, isHidden}
                    end repeat
                    my gettarget(token)
                    set workbookTitle to name of wb as text
                    set usesIteration to iteration as boolean
                    set manualMode to (calculation is calculation manual)
                    set uses1904 to date 1904 of wb as boolean
                    return {token, workbookTitle, sheetTitle, chosen, pages, usesIteration, manualMode, uses1904}
                end tell
            end timeout
        end snapshot

        on revealcell(expected, tabTitle, addr)
            tell application "Microsoft Excel"
                set {wb, token} to my gettarget(expected)
                set dest to range addr of worksheet tabTitle of wb
                goto reference dest scroll true
                activate
            end tell
            return true
        end revealcell

        on closefixture(expected)
            with timeout of 5 seconds
                tell application "Microsoft Excel"
                    set {wb, token} to my gettarget(expected)
                    close wb saving no
                end tell
            end timeout
            return true
        end closefixture

        on cellmatches(targetCell, kindName, actualValue)
            tell application "Microsoft Excel"
                if kindName is "formula" then return ((has formula of targetCell) and ((formula of targetCell as text) is actualValue))
                if (has formula of targetCell) then return false
                set actual to value2 of targetCell
                if kindName is "blank" then return (actual is missing value or actual is "")
                if (class of actual) is not real and (class of actual) is not integer then return false
                return (actual is actualValue)
            end tell
        end cellmatches

        on putcell(targetCell, kindName, newInput)
            tell application "Microsoft Excel"
                if kindName is "formula" then
                    set formula of targetCell to newInput
                else if kindName is "blank" then
                    clear contents targetCell
                else
                    set value2 of targetCell to newInput
                end if
            end tell
        end putcell

        on commitcells(expected, edits)
            set completed to {}
            with timeout of 25 seconds
                tell application "Microsoft Excel"
                    set {wb, token} to my gettarget(expected)
                    repeat with e in edits
                        set {tabTitle, addr, priorType, priorInput, nextType, nextInput} to contents of e
                        set ws to worksheet tabTitle of wb
                        set dest to range addr of ws
                        if (protect contents of ws) or (has array of dest) or (merge cells of dest) then error "Cannot edit protected, merged or array cells."
                        if not my cellmatches(dest, priorType, priorInput) then error ("The value at " & tabTitle & "!" & addr & " changed. Refresh first.")
                    end repeat
                    try
                        repeat with e in edits
                            set {tabTitle, addr, priorType, priorInput, nextType, nextInput} to contents of e
                            my gettarget(expected)
                            set dest to range addr of worksheet tabTitle of wb
                            if not my cellmatches(dest, priorType, priorInput) then error "Excel changed during the edit."
                            my putcell(dest, nextType, nextInput)
                            set beginning of completed to contents of e
                            if not my cellmatches(dest, nextType, nextInput) then error ("Could not verify " & addr & ".")
                        end repeat
                    on error failureMessage
                        set rollbackOK to true
                        repeat with e in completed
                            try
                                set {tabTitle, addr, priorType, priorInput, nextType, nextInput} to contents of e
                                set dest to range addr of worksheet tabTitle of wb
                                if not my cellmatches(dest, nextType, nextInput) then error "Changed"
                                my putcell(dest, priorType, priorInput)
                                if not my cellmatches(dest, priorType, priorInput) then error "Restore failed"
                            on error
                                set rollbackOK to false
                            end try
                        end repeat
                        if not rollbackOK then error ("Some edits could not be restored. Inspect Excel. " & failureMessage)
                        error failureMessage
                    end try
                end tell
            end timeout
            return true
        end commitcells
        """
}
