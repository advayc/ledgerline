import AppKit
import LedgerCore
import SwiftUI
import UniformTypeIdentifiers

extension Color {
    static var accentInk: Color {
        Color(
            nsColor: NSColor(name: nil) { mode in
                if mode.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
                    return NSColor(srgbRed: 0.38, green: 0.86, blue: 0.73, alpha: 1)
                }
                return NSColor(srgbRed: 0.02, green: 0.40, blue: 0.33, alpha: 1)
            })
    }
    static let commandInk = Color(red: 0.03, green: 0.39, blue: 0.32)
    static var canvas: Color { Color(nsColor: .textBackgroundColor) }
    static var chrome: Color { Color(nsColor: .windowBackgroundColor) }
    static var rule: Color { Color(nsColor: .separatorColor) }
    static var muted: Color {
        Color(
            nsColor: NSColor(name: nil) { mode in
                mode.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    ? NSColor(srgbRed: 0.77, green: 0.79, blue: 0.80, alpha: 1)
                    : NSColor(srgbRed: 0.32, green: 0.36, blue: 0.38, alpha: 1)
            })
    }
    static var faultInk: Color {
        Color(
            nsColor: NSColor(name: nil) { mode in
                mode.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    ? NSColor(srgbRed: 1, green: 0.54, blue: 0.51, alpha: 1)
                    : NSColor(srgbRed: 0.66, green: 0.13, blue: 0.12, alpha: 1)
            })
    }
    static var review: Color {
        Color(
            nsColor: NSColor(name: nil) { mode in
                mode.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    ? .systemOrange : NSColor(srgbRed: 0.64, green: 0.34, blue: 0.01, alpha: 1)
            })
    }
}

extension View {
    func iconButton(_ help: String) -> some View {
        self.buttonStyle(.borderless).help(help).accessibilityLabel(help)
    }
    func mainAction() -> some View { self.buttonStyle(PrimaryAction()) }
    func codeFont(_ size: CGFloat = 12) -> some View {
        self.font(.system(size: size, weight: .regular, design: .monospaced)).textSelection(.enabled)
    }
}

private struct PrimaryAction: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .foregroundStyle(scheme == .dark ? Color(nsColor: .black) : .white)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(Color.accentInk, in: Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.42)
            .contentShape(Capsule())
    }
}

struct Panel: View {
    @ObservedObject var session: Session
    @State private var hovering = false
    var body: some View {
        VStack(spacing: 0) {
            if !session.compact {
                Header(session: session)
                Divider()
                if let alert = session.alert {
                    Banner(text: alert, warning: true) { session.alert = nil }
                } else if let note = session.message {
                    Banner(text: note, warning: false) { session.message = nil }
                }
                if let snapshot = session.snapshot {
                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            Picker("View", selection: $session.section) {
                                ForEach(SectionChoice.allCases, id: \.self) { choice in
                                    Text(choice.rawValue).tag(choice)
                                }
                            }
                            .pickerStyle(.segmented).labelsHidden()
                            .onChange(of: session.section) { _, _ in session.filter = "" }
                            if session.section == .audit {
                                Menu {
                                    Button("All findings") { session.severity = nil }
                                    ForEach(Severity.allCases, id: \.self) { value in
                                        Button(value.label) { session.severity = value }
                                    }
                                    Divider()
                                    Button("Export audit…") { session.exportReport() }
                                } label: {
                                    Image(
                                        systemName: session.severity == nil
                                            ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                                }
                                .menuStyle(.borderlessButton).frame(width: 34)
                                .help("Filter and export findings").accessibilityLabel("Filter and export findings")
                            }
                        }.padding(.horizontal, 16).padding(.vertical, 12)
                        if !session.watch.isEmpty { Watched(session: session, model: snapshot.model) }
                        switch session.section {
                        case .audit: AuditView(session: session, snapshot: snapshot)
                        case .answer: AnswerView(session: session, snapshot: snapshot)
                        case .inputs: InputView(session: session, snapshot: snapshot)
                        }
                    }.disabled(session.active)
                } else {
                    VStack(spacing: 10) {
                        Spacer()
                        Image(systemName: "tablecells").font(.largeTitle).foregroundStyle(Color.accentInk)
                        Text("Open a financial model").font(.headline)
                        Text("Drop an Excel file here or connect the active workbook.").foregroundStyle(Color.muted)
                            .multilineTextAlignment(.center)
                        Button("Open workbook…") { session.open() }.mainAction()
                        Spacer()
                    }.frame(maxWidth: .infinity).padding()
                }
                Divider()
            } else if session.running == nil {
                HStack(spacing: 7) {
                    Text(session.sourceText).fontWeight(.medium).foregroundStyle(Color.accentInk)
                    Text(session.snapshotBook?.name ?? "No workbook").foregroundStyle(Color.muted)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                }.font(.system(size: 11)).padding(.horizontal, 16).padding(.top, 8)
            }
            Composer(session: session)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .background(Color.canvas)
        .overlay {
            if hovering {
                RoundedRectangle(cornerRadius: 12).stroke(Color.accentInk, lineWidth: 3).padding(6)
                    .background(Color.accentInk.opacity(0.09)).allowsHitTesting(false)
            }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $hovering) { providers in
            guard !session.active, let first = providers.first else { return false }
            _ = first.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in session.open(url) }
            }
            return true
        }
        .sheet(isPresented: $session.showCreator) { Creator(session: session) }
    }
}

struct Header: View {
    @ObservedObject var session: Session
    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Menu {
                    Button("Connect active workbook") { session.connect(.workbook) }
                    Button("Connect active sheet") { session.connect(.sheet) }
                    Button("Connect selected range") { session.connect(.selection) }
                    Divider()
                    Button("Open Excel file…") { session.open() }.keyboardShortcut("o")
                    Button("Create DCF…") { session.openCreator() }.keyboardShortcut("n")
                    if !session.isLive, session.snapshot != nil {
                        Button(session.snapshot?.inMemory == true ? "Save workbook…" : "Reveal in Finder") {
                            session.saveDraft(open: false)
                        }
                        Button(session.snapshot?.inMemory == true ? "Save and open in Excel…" : "Open in Excel") {
                            session.saveDraft(open: true)
                        }
                    }
                    Divider()
                    Button("Try audit example") { session.loadExample() }
                    Button("Try clean DCF") { session.loadExample(drill: false) }
                } label: {
                    Label(
                        session.snapshotBook?.name ?? "Choose workbook",
                        systemImage: session.isLive ? "link" : "tablecells"
                    )
                    .font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                }
                .buttonStyle(.plain).menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true)
                .help("Select workbook, open an example or create a DCF")
                Spacer(minLength: 0)
                if session.demo || session.snapshot?.inMemory == true {
                    Text(session.sourceText).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.accentInk)
                        .fixedSize()
                }
                if !session.isLive {
                    Button("Connect Excel") { session.connect(.workbook) }
                        .buttonStyle(.bordered).controlSize(.regular).help("Read the workbook open in Excel")
                } else {
                    Button {
                        session.refresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }.iconButton("Read current Excel values (⌘R)")
                }
                Button {
                    session.restore()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .iconButton(session.isLive ? "Undo last edit in Excel" : "Return to previous revision").disabled(
                    session.past.isEmpty)
                Menu {
                    Button("Open file…") { session.open() }
                    Button("New DCF…") { session.openCreator() }
                    Button("Compare with earlier file…") { session.compare() }.disabled(session.snapshot == nil)
                    Button("Import updated inputs…") { session.importInputs() }.disabled(!session.canExport)
                    Button("Export audit CSV…") { session.exportReport() }.disabled(session.snapshot == nil)
                    if session.snapshot?.inMemory == false { Button("Refresh") { session.refresh() } }
                    Divider()
                    Button("Redo") { session.restore(redo: true) }.disabled(session.future.isEmpty)
                    Button(session.pinned ? "Unpin panel" : "Keep on top") {
                        session.pinned.toggle()
                        session.window?.level = session.pinned ? .floating : .normal
                    }
                    Button("Compact mode") { session.setCompact(true) }
                    Button("Help and shortcuts") {
                        session.disclosure = "help"
                        session.section = .answer
                        session.answer = nil
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 15))
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 21)
                .accessibilityLabel("Workbook actions").help("Workbook actions")
            }
            if session.isLive {
                HStack(spacing: 8) {
                    Label(session.sourceText, systemImage: "link").foregroundStyle(Color.accentInk)
                    Spacer(minLength: 0)
                    Text(session.snapshotBook?.selection?.description ?? session.snapshotBook?.active ?? "")
                        .fontDesign(.monospaced).lineLimit(1).truncationMode(.middle)
                }.font(.system(size: 11, weight: .medium))
            } else if session.demo || session.snapshot?.inMemory == true {
                HStack(spacing: 14) {
                    if session.demo {
                        Button {
                            session.open()
                        } label: {
                            Label("Open file", systemImage: "folder")
                        }
                        Button {
                            session.openCreator()
                        } label: {
                            Label("New DCF", systemImage: "plus")
                        }
                    }
                    Spacer(minLength: 0)
                    Button {
                        session.saveDraft(open: true)
                    } label: {
                        Label("Save & open in Excel", systemImage: "square.and.arrow.up")
                    }
                }.buttonStyle(.link).font(.system(size: 12, weight: .medium))
            } else if !session.isLive {
                HStack {
                    Button("Open in Excel") { session.saveDraft(open: true) }.buttonStyle(.link)
                    Spacer()
                    if session.canExport {
                        Button("Import inputs…") { session.importInputs() }.buttonStyle(.link).help(
                            "Review updates from another workbook")
                    } else {
                        Text("Read-only file").font(.caption).foregroundStyle(Color.muted)
                    }
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12).background(Color.chrome)
        .disabled(session.active || session.speechActive)
    }
}

struct Banner: View {
    let text: String
    let warning: Bool
    let dismiss: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: warning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundColor(warning ? .review : .accentInk)
            Text(text).font(.system(size: 12)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: dismiss) { Image(systemName: "xmark") }.iconButton("Dismiss")
        }.padding(.horizontal, 16).padding(.vertical, 9).background((warning ? Color.review : .accentInk).opacity(0.09))
    }
}

struct Watched: View {
    @ObservedObject var session: Session
    let model: ModelIndex
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(session.watch, id: \.self) { ref in
                    HStack(spacing: 5) {
                        Button {
                            session.inspect(ref)
                        } label: {
                            Text("\(ref.address.description)  \(model.book[ref].displayed)").monospacedDigit()
                        }.buttonStyle(.plain).help(ref.description)
                        Button {
                            session.toggleWatch(ref)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }.iconButton("Stop watching \(ref.description)")
                    }
                }
            }.padding(.horizontal, 16)
        }.font(.caption).padding(.bottom, 8)
    }
}

struct CellLink: View {
    @ObservedObject var session: Session
    let ref: Ref
    var body: some View {
        Button {
            session.jump(ref)
        } label: {
            Text(ref.description).font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundColor(.accentInk).lineLimit(1).truncationMode(.middle)
        }.buttonStyle(.plain).help(session.isLive ? "Go to \(ref.description) in Excel" : "Trace \(ref.description)")
            .contextMenu {
                Button("Trace inputs") { session.inspect(ref) }
                Button("Trace dependents") { session.inspect(ref, downstream: true) }
                Button(session.watch.contains(ref) ? "Unwatch cell" : "Watch cell") { session.toggleWatch(ref) }
                Button("Change input…") { session.edit(ref) }
                Button("Copy address") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(ref.description, forType: .string)
                }
            }
    }
}

struct Composer: View {
    @ObservedObject var session: Session
    @FocusState private var focused: Bool
    var body: some View {
        VStack(spacing: 9) {
            if let running = session.running {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small)
                    Text(running).lineLimit(1).foregroundStyle(Color.muted).font(.caption)
                    Spacer()
                    if session.canCancel { Button("Stop") { session.cancel() }.buttonStyle(.link) }
                }
            }
            HStack(alignment: .center, spacing: 7) {
                TextField("", text: $session.query, axis: .vertical)
                    .accessibilityLabel("Ask about a cell or change an input")
                    .overlay(alignment: .leading) {
                        if session.query.isEmpty {
                            Text(session.speechActive ? "Listening…" : "Ask about a cell or change an input…")
                                .foregroundStyle(Color.muted).lineLimit(1).allowsHitTesting(false).accessibilityHidden(
                                    true)
                        }
                    }
                    .font(.system(size: 14)).lineLimit(1...(session.compact ? 1 : 3)).textFieldStyle(.plain).focused(
                        $focused
                    )
                    .onSubmit { if !session.speechActive { session.submit() } }
                    .onChange(of: session.focusInput) { _, _ in focused = true }
                    .disabled(session.active || session.speechPending || session.speechActive)
                    .onKeyPress(.return, phases: .down) { key in
                        if key.modifiers.contains(.shift) { return .ignored }
                        session.submit()
                        return .handled
                    }
                Button {
                    session.toggleSpeech()
                } label: {
                    Image(
                        systemName: session.speechActive
                            ? "stop.circle.fill" : session.speechPending ? "ellipsis" : "mic"
                    )
                    .font(.system(size: 17, weight: .medium)).frame(width: 24, height: 25)
                    .foregroundColor(session.speechActive ? .faultInk : .muted)
                }.iconButton(session.speechActive ? "Finish talking" : "Dictate on this Mac (⌥⌘M)").disabled(
                    session.active)
                Button {
                    session.submit()
                } label: {
                    Image(systemName: "arrow.up").font(.system(size: 14, weight: .bold)).frame(width: 28, height: 28)
                        .foregroundColor(.white).background(Color.commandInk, in: Circle())
                }.buttonStyle(.plain).disabled(
                    session.active || session.speechActive
                        || session.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
                .opacity(session.query.isEmpty || session.active ? 0.42 : 1).help("Send request (Return)")
                .accessibilityLabel("Send request")
            }
            .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 9)
            .background(Color.canvas, in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12).stroke(
                    focused || session.speechActive ? Color.accentInk : Color.rule, lineWidth: focused ? 1.5 : 1))
            HStack(spacing: 6) {
                if session.speechActive || session.speechPending {
                    Image(systemName: "waveform").foregroundStyle(Color.accentInk)
                    Text(session.speechActive ? "Listening on device" : "Starting dictation…")
                    Button("Cancel") { session.speech.stop(submit: false) }.buttonStyle(.link)
                } else {
                    Menu {
                        Picker("Intelligence", selection: $session.mode) {
                            ForEach(Intelligence.allCases, id: \.self) { kind in
                                Text(kind.rawValue).tag(kind)
                            }
                        }
                        Divider()
                        Text(LocalAgent.status)
                    } label: {
                        Label(
                            session.mode == .auto
                                ? (LocalAgent.available ? "Auto · On device" : "Auto · Commands")
                                : session.mode.rawValue,
                            systemImage: session.mode == .direct ? "keyboard" : "cpu")
                    }.fixedSize().menuStyle(.borderlessButton).help(LocalAgent.status)
                    Spacer(minLength: 4)
                    if !session.log.isEmpty {
                        Menu {
                            ForEach(session.log) { entry in
                                Button(String(entry.prompt.prefix(70))) { session.showHistory(entry) }
                            }
                            Divider()
                            Button("Clear history") { session.log = [] }
                        } label: {
                            Image(systemName: "clock.arrow.circlepath")
                        }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 18)
                        .help("Session history").accessibilityLabel("Session history")
                    }
                    Button {
                        session.setCompact(!session.compact)
                    } label: {
                        Image(
                            systemName: session.compact
                                ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                    }.iconButton(session.compact ? "Expand panel" : "Compact mode")
                }
            }.font(.system(size: 11)).foregroundStyle(Color.muted)
        }.padding(.horizontal, 15).padding(.top, 12).padding(.bottom, 11).background(Color.chrome)
    }
}
