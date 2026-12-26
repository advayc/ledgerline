import LedgerCore
import SwiftUI

struct AuditView: View {
    @ObservedObject var session: Session
    let snapshot: Snapshot
    private var report: AuditReport { session.report ?? snapshot.report }
    private var visible: [Finding] {
        report.findings.filter { issue in
            (session.severity == nil || issue.severity == session.severity)
                && (session.filter.isEmpty
                    || (issue.ref.description + " " + issue.title + " " + issue.detail)
                        .localizedCaseInsensitiveContains(session.filter))
        }
    }
    private var repairs: [Change] {
        var seen = Set<Ref>()
        return visible.compactMap(\.repair).filter { seen.insert($0.ref).inserted }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).font(.system(size: 19, weight: .semibold))
                Spacer()
                Text("\(report.formulaCount.formatted()) formulas").font(.system(size: 12)).foregroundStyle(Color.muted)
                    .monospacedDigit()
            }.padding(.horizontal, 18).padding(.top, 3).padding(.bottom, 9)
            if report.findings.count > 5 || !session.filter.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color.muted)
                    TextField("Filter by sheet, address or issue", text: $session.filter).textFieldStyle(.plain)
                    if !session.filter.isEmpty {
                        Button {
                            session.filter = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }.iconButton("Clear filter")
                    }
                }.padding(.horizontal, 18).padding(.bottom, 10)
            }
            if session.severity != nil || session.reportOverride != nil {
                HStack {
                    Text(session.severity.map { $0.label + " only" } ?? "Focused audit").foregroundStyle(Color.muted)
                    Spacer()
                    Button("Show all") { session.showAudit() }.buttonStyle(.link)
                }.font(.caption).padding(.horizontal, 18).padding(.bottom, 8)
            }
            if report.findings.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 15) {
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: "checkmark.circle").font(.system(size: 20)).foregroundStyle(
                                Color.accentInk)
                            Text(
                                report.formulaCount == 0
                                    ? "No formulas in this view." : "No issues flagged by the current checks."
                            ).font(.system(size: 14, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                        }
                        if !snapshot.model.watch.isEmpty {
                            Divider()
                            HStack(alignment: .firstTextBaseline) {
                                Text("Model outputs").font(.headline)
                                if snapshot.model.isNativeModel {
                                    Spacer()
                                    Text("USD millions, except per share").font(.caption).foregroundStyle(Color.muted)
                                }
                            }
                            ForEach(snapshot.model.watch, id: \.self) { ref in
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(
                                            snapshot.book.label(ref).isEmpty
                                                ? ref.description : snapshot.book.label(ref)
                                        ).fontWeight(.medium)
                                        CellLink(session: session, ref: ref)
                                    }
                                    Spacer()
                                    let amount = snapshot.book[ref]
                                    let price = snapshot.model.isNativeModel && ref.description == "Valuation!D6"
                                    Text(
                                        amount.value.number.map {
                                            (price ? "$" : "") + pretty($0, percent: amount.percent)
                                        } ?? amount.displayed
                                    )
                                    .font(.system(size: 14, weight: .medium)).monospacedDigit()
                                }
                            }
                        }
                        if snapshot.model.isNativeModel {
                            HStack {
                                Button("Compare cases") { session.submit("Compare cases") }
                                Button("Test WACC") { session.submit("Sensitivity WACC from 7% to 12%") }
                            }
                        }
                        coverage
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
                }
            } else {
                Divider()
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if visible.isEmpty {
                            Text("No matches. Clear the filter to see all findings.").foregroundStyle(Color.muted)
                                .padding(20)
                        }
                        ForEach(visible) { item in
                            FindingRow(session: session, book: snapshot.book, item: item)
                            Divider().padding(.leading, 16)
                        }
                        coverage.padding(.horizontal, 18).padding(.vertical, 12)
                    }
                }.id(session.viewVersion)
            }
            if !repairs.isEmpty && session.canExport {
                Divider()
                HStack(spacing: 8) {
                    Text(
                        session.demo
                            ? "Try the repairs on this example."
                            : session.isLive ? "Check each change before applying." : "Edits save to a new copy."
                    )
                    .font(.system(size: 12)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 2)
                    Button(repairs.count == 1 ? "Review repair" : "Review \(min(repairs.count,200)) repairs") {
                        session.preview(Array(repairs.prefix(200)))
                    }
                    .mainAction()
                }.padding(.horizontal, 16).padding(.vertical, 10)
            }
        }
    }
    var title: String {
        let count = visible.count
        if report.findings.isEmpty { return "Audit complete" }
        return count == 1 ? "1 finding" : "\(count.formatted()) findings"
    }
    @ViewBuilder var coverage: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(report.notes.enumerated()), id: \.offset) { _, note in
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "info.circle")
                    Text(note).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !report.downstreamErrors.isEmpty {
                DisclosureGroup("Affected cells") {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(report.downstreamErrors.prefix(80), id: \.self) { ref in
                            HStack {
                                CellLink(session: session, ref: ref)
                                Spacer()
                                Text(snapshot.book[ref].displayed)
                            }
                        }
                        if report.downstreamErrors.count > 80 { Text("Export CSV for the complete list.") }
                    }.padding(.top, 8)
                }
            }
            if !report.notes.isEmpty || report.findings.isEmpty {
                Text(
                    "\(report.recalculated.formatted()) of \(report.formulaCount.formatted()) formulas evaluated locally."
                ).font(.caption)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).font(.system(size: 12)).foregroundStyle(Color.muted)
    }
}

struct FindingRow: View {
    @ObservedObject var session: Session
    let book: Workbook
    let item: Finding
    @Environment(\.accessibilityReduceMotion) var reduced
    var open: Bool { session.expanded == item.id }
    var tone: Color { item.severity == .error ? .faultInk : item.severity == .review ? .review : .muted }
    var symbol: String {
        item.severity == .error
            ? "exclamationmark.octagon.fill"
            : item.severity == .review ? "exclamationmark.triangle.fill" : "info.circle"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 9) {
                Image(systemName: symbol).foregroundStyle(tone).font(.system(size: 14)).frame(width: 18)
                    .accessibilityLabel(item.severity.label)
                Button {
                    withAnimation(reduced ? nil : .easeOut(duration: 0.16)) { session.expanded = open ? nil : item.id }
                    session.inspected = item.ref
                } label: {
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                                .multilineTextAlignment(.leading)
                            let label = book.label(item.ref)
                            if !label.isEmpty {
                                Text(label).font(.system(size: 11)).foregroundStyle(Color.muted).lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        Spacer(minLength: 2)
                        Text(item.ref.description).font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(Color.accentInk)
                            .lineLimit(1).truncationMode(.middle).frame(maxWidth: 145, alignment: .trailing)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(
                            Color.muted
                        )
                        .rotationEffect(.degrees(open ? 90 : 0))
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint(open ? "Collapse details" : "Show details")
            }
            if open {
                Text(item.detail).font(.system(size: 12)).foregroundStyle(Color.muted).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
                Neighbours(session: session, book: book, ref: item.ref, color: tone)
                if let change = item.repair {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 7) {
                            Text("Proposed").font(.caption).foregroundStyle(Color.muted)
                            Text(change.after.content).codeFont().foregroundStyle(Color.accentInk).lineLimit(3)
                        }
                    }
                } else if let f = book[item.ref].formula {
                    Text(f).codeFont().lineLimit(5)
                }
                HStack(spacing: 12) {
                    if session.isLive {
                        Button("Go to cell") { session.jump(item.ref) }.buttonStyle(.link)
                    }
                    Button("Trace inputs") { session.inspect(item.ref) }.buttonStyle(.link)
                    Button {
                        session.toggleWatch(item.ref)
                    } label: {
                        Image(systemName: session.watch.contains(item.ref) ? "eye.fill" : "eye")
                    }.iconButton("Watch this cell")
                    Spacer()
                    if let repair = item.repair, session.canExport {
                        Button("Review fix") { session.preview([repair]) }.controlSize(.small)
                    }
                }.font(.system(size: 12))
            }
        }.padding(.horizontal, 17).padding(.vertical, 13).background(open ? Color.accentInk.opacity(0.043) : .clear)
    }
}

struct Neighbours: View {
    @ObservedObject var session: Session
    let book: Workbook
    let ref: Ref
    let color: Color
    var body: some View {
        HStack(spacing: 0) {
            ForEach(-1...1, id: \.self) { offset in
                let r = ref.offset(0, offset)
                let cell = book[r]
                let text = cell.formula ?? (cell.empty ? "Blank" : cell.displayed)
                if offset != -1 { Divider() }
                Button {
                    if r.address.valid { session.jump(r) }
                } label: {
                    VStack(spacing: 5) {
                        Text(r.address.valid ? r.address.description : "–")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(offset == 0 ? color : .muted)
                        Text(text).font(
                            .system(size: 11, weight: offset == 0 ? .semibold : .regular, design: .monospaced)
                        )
                        .lineLimit(1).truncationMode(.middle).foregroundColor(offset == 0 ? color : .primary)
                    }.frame(maxWidth: .infinity).padding(.vertical, 9).padding(.horizontal, 5)
                        .background(offset == 0 ? color.opacity(0.075) : Color.canvas)
                }.buttonStyle(.plain).help("\(r.description)   \(text)")
            }
        }.fixedSize(horizontal: false, vertical: true).clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.rule, lineWidth: 0.6))
    }
}

struct InputView: View {
    @ObservedObject var session: Session
    let snapshot: Snapshot
    @State private var result: Response?
    @State private var working = false
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.muted)
                TextField("Find an assumption or address", text: $session.filter).textFieldStyle(.plain)
                if !session.filter.isEmpty {
                    Button {
                        session.filter = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }.iconButton("Clear input search")
                }
            }.padding(.horizontal, 17).padding(.bottom, 12)
            Divider()
            let rows = result?.rows ?? []
            ScrollView {
                LazyVStack(spacing: 0) {
                    if working && rows.isEmpty {
                        ProgressView().controlSize(.small).padding(18)
                    } else if rows.isEmpty {
                        Text("No matching inputs. Use Find to search workbook text and formulas.")
                            .foregroundStyle(Color.muted).padding(18)
                    }
                    ForEach(rows) { row in
                        if let ref = row.ref {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(row.title).fontWeight(.medium).lineLimit(2)
                                    CellLink(session: session, ref: ref)
                                }
                                Spacer()
                                Text(row.value).monospacedDigit().lineLimit(1)
                                Button {
                                    session.edit(ref)
                                } label: {
                                    Image(systemName: "pencil")
                                }.iconButton("Change \(ref)").disabled(!session.canExport)
                                Button {
                                    session.inspect(ref, downstream: true)
                                } label: {
                                    Image(systemName: "arrow.triangle.branch")
                                }.iconButton("Trace outputs")
                            }.padding(.horizontal, 17).padding(.vertical, 10)
                            Divider().padding(.leading, 17)
                        }
                    }
                    Text(result?.text ?? "Looking for inputs…")
                        .font(.caption).foregroundStyle(Color.muted).padding(14)
                }
            }
        }
        .task(id: session.viewVersion.uuidString + session.filter) {
            let query = session.filter
            let model = snapshot.model
            working = true
            if !query.isEmpty { try? await Task.sleep(for: .milliseconds(110)) }
            guard !Task.isCancelled else { return }
            let search = Task.detached(priority: .userInitiated) { Commands(model).inputs(matching: query) }
            let response = await withTaskCancellationHandler {
                await search.value
            } onCancel: {
                search.cancel()
            }
            guard !Task.isCancelled else { return }
            result = response
            working = false
        }
    }
}

struct AnswerView: View {
    @ObservedObject var session: Session
    let snapshot: Snapshot
    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if let answer = session.answer {
                        Text(answer.title).font(.system(size: 19, weight: .semibold)).textSelection(.enabled)
                        let prompt = session.lastPrompt
                        if !prompt.isEmpty && !prompt.hasPrefix("Review ")
                            && !["repair all", "fix all"].contains(cleanLabel(prompt))
                            && !answer.title.localizedCaseInsensitiveContains(prompt)
                            && prompt != answer.preview?.changes.first?.reason
                        {
                            Text(prompt).font(.system(size: 12)).foregroundStyle(Color.muted).textSelection(.enabled)
                        }
                        Text(answer.text).font(.system(size: 13)).lineSpacing(2).textSelection(.enabled).fixedSize(
                            horizontal: false, vertical: true)
                        if answer.languageModel {
                            Label(
                                "On-device AI. Verify the interpretation against the cells below.", systemImage: "cpu"
                            )
                            .font(.caption).foregroundStyle(Color.muted)
                        }
                        if let preview = answer.preview { ChangeList(session: session, preview: preview) }
                        if let context = answer.context, answer.preview == nil {
                            HStack(spacing: 10) {
                                Button("Inputs") { session.inspect(context) }.buttonStyle(.link)
                                Button("Dependents") { session.inspect(context, downstream: true) }.buttonStyle(.link)
                                Button(session.watch.contains(context) ? "Unwatch" : "Watch") {
                                    session.toggleWatch(context)
                                }.buttonStyle(.link)
                                if session.isLive { Button("Go to cell") { session.jump(context) }.buttonStyle(.link) }
                            }
                        }
                        ForEach(answer.rows) { row in
                            Divider()
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(row.title).fontWeight(.medium).lineLimit(3).textSelection(.enabled)
                                    Spacer(minLength: 6)
                                    Text(row.value).monospacedDigit().textSelection(.enabled)
                                }
                                if let ref = row.ref { CellLink(session: session, ref: ref) }
                                if !row.detail.isEmpty {
                                    Text(row.detail).font(.system(size: 12)).textSelection(.enabled).foregroundStyle(
                                        Color.muted
                                    ).fixedSize(horizontal: false, vertical: true)
                                }
                                if let restore = row.change, session.canExport {
                                    Button("Review previous formula") { session.preview([restore]) }
                                        .controlSize(.small).help(
                                            "Preview restoring the earlier workbook’s formula at this address")
                                }
                            }
                        }
                        if !answer.path.isEmpty {
                            Divider()
                            HStack(alignment: .top) {
                                Text(answer.path.joined(separator: "  →  "))
                                Spacer()
                                if answer.elapsed > 0 {
                                    Text(
                                        answer.elapsed < 1
                                            ? "\(Int(answer.elapsed*1000)) ms"
                                            : String(format: "%.1f s", answer.elapsed)
                                    ).monospacedDigit()
                                }
                            }.font(.system(size: 11)).foregroundStyle(Color.muted)
                        }
                    } else {
                        Text("Work with this model").font(.system(size: 19, weight: .semibold))
                        Text("Ask by voice or keyboard. Edits open for review first.").foregroundStyle(Color.muted)
                        let prompts =
                            snapshot.model.isNativeModel
                            ? [
                                "Trace Valuation!D6", "Raise WACC by 50 bps", "Compare cases",
                                "Sensitivity WACC from 8% to 12%", "Goal seek value per share to 35 by changing WACC",
                                "Find working capital",
                            ]
                            : [
                                "Audit this workbook", "Show inputs", "Find revenue", "Find WACC",
                                "Summarize the model",
                            ]
                        ForEach(prompts, id: \.self) { command in
                            Button {
                                session.submit(command)
                            } label: {
                                HStack {
                                    Text(command).multilineTextAlignment(.leading)
                                    Spacer()
                                    Image(systemName: "arrow.up.left").font(.caption)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).foregroundStyle(Color.accentInk)
                            Divider()
                        }
                        Text("Shortcuts").font(.headline)
                        Text(
                            "⌥⌘L  Show panel     ⌥⌘M  Dictate\n⌘O  Open file     ⌘R  Refresh Excel     ⌘K  Ask\n⇧⌘I  Import inputs     ⇧⌘D  Compare files"
                        ).font(.system(size: 12)).foregroundStyle(Color.muted).lineSpacing(5)
                        Text(
                            "Voice recognition and AI run on this Mac. A 50 bp increase adds 0.5 percentage points. A 10% increase multiplies an input by 1.1."
                        ).font(.system(size: 12)).foregroundStyle(Color.muted)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.bottom, 16)
            }.id(session.viewVersion)
            if let proposal = session.currentPreview {
                Divider()
                HStack {
                    Button("Discard") {
                        session.answer = nil
                        session.showAudit()
                    }
                    Spacer()
                    Button(session.actionTitle) { session.apply() }.mainAction().disabled(
                        proposal.blocked || !session.canExport)
                }.padding(.horizontal, 16).padding(.vertical, 10)
            }
        }
    }
}

struct ChangeList: View {
    @ObservedObject var session: Session
    let preview: LedgerCore.Preview
    func show(_ cell: Cell) -> String {
        if let f = cell.formula { return f }
        if let n = cell.value.number { return pretty(n, percent: cell.percent, places: 6) }
        return cell.empty ? "Blank" : cell.displayed
    }
    var body: some View {
        ForEach(preview.warnings, id: \.self) { warning in
            Label(warning, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12)).foregroundColor(preview.blocked ? .faultInk : .review)
        }
        if !session.canExport {
            Text("Read-only file. Use a standard, unsigned .xlsx copy.").foregroundStyle(Color.muted)
        }
        ForEach(preview.changes) { edit in
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    CellLink(session: session, ref: edit.ref)
                    Spacer()
                    if preview.changes.count > 1 {
                        Button {
                            session.preview(preview.changes.filter { $0.ref != edit.ref })
                        } label: {
                            Label("Exclude", systemImage: "minus.circle")
                        }.font(.caption).buttonStyle(.borderless)
                    }
                }
                Text(edit.reason).font(.system(size: 12, weight: .medium))
                Text("−  " + show(edit.before)).codeFont().foregroundColor(Color.muted).fixedSize(
                    horizontal: false, vertical: true)
                Text("+  " + show(edit.after)).codeFont().foregroundColor(.accentInk).fixedSize(
                    horizontal: false, vertical: true)
            }
        }
        if !preview.effects.isEmpty {
            Divider()
            let known = session.snapshot?.model.isNativeModel == true
            HStack(alignment: .firstTextBaseline) {
                Text("Estimated impact").font(.headline)
                if known {
                    Spacer(minLength: 6)
                    Text("USD millions, except per share").font(.caption).foregroundStyle(Color.muted)
                }
            }
            ForEach(preview.effects) { impact in
                let price =
                    known
                    && ((impact.ref.sheet == "Valuation" && ["D6", "D26"].contains(impact.ref.address.description))
                        || (impact.ref.sheet == "Sensitivity" && (5...9).contains(impact.ref.address.col)
                            && ((9...13).contains(impact.ref.address.row) || (19...23).contains(impact.ref.address.row))))
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        if !impact.label.isEmpty { Text(impact.label).lineLimit(1) }
                        CellLink(session: session, ref: impact.ref)
                    }
                    Spacer()
                    Text((price && impact.before.first?.isNumber == true ? "$" : "") + impact.before).foregroundStyle(
                        Color.muted
                    ).lineLimit(1)
                    Image(systemName: "arrow.right").font(.caption2).foregroundStyle(Color.muted)
                    Text((price && impact.after.first?.isNumber == true ? "$" : "") + impact.after).fontWeight(.medium)
                        .lineLimit(1)
                }.monospacedDigit().font(.system(size: 12))
            }
        }
        if session.isLive {
            Text("Applies changes in Excel. AutoSave may be on. Use Undo here to restore the previous cells.").font(
                .caption
            ).foregroundStyle(Color.muted)
        } else if session.snapshot?.inMemory == false {
            Text("The original stays intact. Save a new workbook and recalculate it in Excel.").font(.caption)
                .foregroundStyle(Color.muted)
        }
    }
}
