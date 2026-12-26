import AppKit
import Carbon
import LedgerCore
import SwiftUI

private let hotKeyHandler: EventHandlerUPP = { _, event, _ in
    guard let event else { return OSStatus(eventNotHandledErr) }
    var id = EventHotKeyID()
    let result = GetEventParameter(
        event, EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
    guard result == noErr, id.signature == 0x4C44_4752 else { return OSStatus(eventNotHandledErr) }
    let mode = id.id
    Task { @MainActor in
        guard let delegate = NSApp.delegate as? AppController else { return }
        if mode == 1 { delegate.toggle() }
        if mode == 2 { delegate.dictate() }
    }
    return noErr
}

@MainActor final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let session = Session()
    var window: NSWindow!
    private var status: NSStatusItem?
    private var hotKeys: [EventHotKeyRef] = []
    private var eventHandler: EventHandlerRef?
    private var pendingFile: URL?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let rect = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 820)
        let height = min(755, rect.height - 25)
        let start = NSRect(x: max(0, rect.maxX - 475), y: rect.midY - height / 2, width: 452, height: height)
        window = NSWindow(
            contentRect: start, styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false)
        window.title = "Ledgerline"
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 390, height: 510)
        window.maxSize = NSSize(width: 740, height: CGFloat.greatestFiniteMagnitude)
        window.level = .floating
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        window.delegate = self
        window.tabbingMode = .disallowed
        session.window = window
        let host = NSHostingView(rootView: Panel(session: session))
        host.sizingOptions = []
        window.contentView = host
        createMenu()
        #if DEBUG
        if let folder = argument("--render-fixtures") {
            runCaptures(URL(fileURLWithPath: folder, isDirectory: true))
            return
        }
        if let folder = argument("--demo-dir"), let model = argument("--demo-model") {
            runPublicModelDemo(
                source: URL(fileURLWithPath: model),
                directory: URL(fileURLWithPath: folder, isDirectory: true),
                live: CommandLine.arguments.contains("--demo-live"))
            return
        }
        if let folder = argument("--test-excel") {
            runExcelCheck(URL(fileURLWithPath: folder, isDirectory: true))
            return
        }
        #endif
        _ = window.setFrameUsingName("Ledgerline-main")
        if window.frame.height < 450 { window.setFrame(start, display: false) }
        window.setFrameAutosaveName("Ledgerline-main")
        registerShortcuts()
        show()
        if let file = pendingFile { session.open(file) } else { session.loadExample() }
    }
    func argument(_ key: String) -> String? {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: key), args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        guard
            let file = urls.first(where: { $0.isFileURL && ["xlsx", "xlsm"].contains($0.pathExtension.lowercased()) })
        else { return }
        guard window != nil else {
            pendingFile = file
            return
        }
        show()
        if session.active && session.canCancel { session.cancel() }
        session.open(file)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if session.active && !session.canCancel {
            NSSound.beep()
            return .terminateCancel
        }
        return session.canReplace() ? .terminateNow : .terminateCancel
    }
    func applicationWillTerminate(_ notification: Notification) {
        session.speech.stop(submit: false)
        for key in hotKeys { UnregisterEventHotKey(key) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        session.speech.stop(submit: false)
        sender.orderOut(nil)
        return false
    }
    @objc func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        session.focusInput = UUID()
    }
    @objc func toggle() {
        if window.isVisible && window.isKeyWindow {
            session.speech.stop(submit: false)
            window.orderOut(nil)
        } else {
            show()
        }
    }
    @objc func dictate() {
        show()
        session.toggleSpeech()
    }
    @objc func choose() {
        show()
        session.open()
    }
    @objc func refresh() { session.refresh() }
    @objc func create() {
        show()
        session.openCreator()
    }
    @objc func compareFiles() {
        show()
        session.compare()
    }
    @objc func importUpdated() {
        show()
        session.importInputs()
    }
    @objc func connect() {
        show()
        session.connect(.workbook)
    }
    @objc func compact() {
        show()
        session.setCompact(!session.compact)
    }
    @objc func save() { if !session.isLive { session.saveDraft(open: false) } }
    @objc func undoEdit() { session.restore() }
    @objc func redoEdit() { session.restore(redo: true) }
    @objc func focus() { show() }
    @objc func about() { NSApp.orderFrontStandardAboutPanel(nil) }
    @objc func help() {
        show()
        session.answer = nil
        session.section = .answer
    }

    private func action(
        _ title: String, _ selector: Selector, _ key: String = "",
        _ mods: NSEvent.ModifierFlags = [.command]
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.target = self
        item.keyEquivalentModifierMask = mods
        return item
    }
    private func createMenu() {
        let menu = NSMenu()
        func sub(_ name: String, _ items: [NSMenuItem]) {
            let entry = NSMenuItem(title: name, action: nil, keyEquivalent: "")
            menu.addItem(entry)
            let section = NSMenu(title: name)
            for item in items { section.addItem(item) }
            entry.submenu = section
        }
        sub(
            "Ledgerline",
            [
                action("About Ledgerline", #selector(about)), .separator(),
                NSMenuItem(title: "Hide Ledgerline", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"),
                NSMenuItem(
                    title: "Quit Ledgerline", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"),
            ])
        sub(
            "File",
            [
                action("New DCF…", #selector(create), "n"), action("Open workbook…", #selector(choose), "o"),
                action("Connect Excel", #selector(connect), "e", [.command, .shift]),
                action("Compare with earlier file…", #selector(compareFiles), "d", [.command, .shift]),
                action("Import updated inputs…", #selector(importUpdated), "i", [.command, .shift]),
                action("Refresh", #selector(refresh), "r"), action("Save draft or reveal file", #selector(save), "s"),
                .separator(),
                NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"),
            ])
        sub(
            "Edit",
            [
                NSMenuItem(title: "Undo typing", action: Selector(("undo:")), keyEquivalent: "z"),
                NSMenuItem(title: "Redo typing", action: Selector(("redo:")), keyEquivalent: "Z"),
                .separator(), action("Undo model edit", #selector(undoEdit), "z", [.command, .option]),
                action("Redo model edit", #selector(redoEdit), "z", [.command, .option, .shift]), .separator(),
                NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"),
                NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
                NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
                NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"),
            ])
        sub(
            "Window",
            [action("Focus request", #selector(focus), "k"), action("Toggle compact mode", #selector(compact), "j")])
        sub("Help", [action("Commands and shortcuts", #selector(help), "?")])
        NSApp.mainMenu = menu
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "tablecells", accessibilityDescription: "Ledgerline")
        item.button?.toolTip = "Ledgerline"
        let extras = NSMenu()
        for entry in [
            action("Show Ledgerline", #selector(show), "l", [.command, .option]),
            action("Dictate request", #selector(dictate), "m", [.command, .option]), .separator(),
            action("Connect Excel", #selector(connect)), action("Open workbook…", #selector(choose)),
            action("New DCF…", #selector(create)), .separator(),
            NSMenuItem(title: "Quit Ledgerline", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"),
        ] {
            extras.addItem(entry)
        }
        item.menu = extras
        status = item
    }
    private func registerShortcuts() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let code = InstallEventHandler(GetApplicationEventTarget(), hotKeyHandler, 1, &type, nil, &eventHandler)
        guard code == noErr else {
            session.alert = "Global shortcuts unavailable. Use the menu bar icon."
            return
        }
        for (i, key) in [kVK_ANSI_L, kVK_ANSI_M].enumerated() {
            var result: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x4C44_4752, id: UInt32(i + 1))
            let status = RegisterEventHotKey(
                UInt32(key), UInt32(cmdKey | optionKey), id, GetApplicationEventTarget(), 0, &result)
            if status == noErr, let result {
                hotKeys.append(result)
            } else {
                session.alert = "A global shortcut is in use. Select Ledgerline from the menu bar."
            }
        }
    }
}

@main
struct LedgerlineApp {
    @MainActor static func main() {
        let application = NSApplication.shared
        let controller = AppController()
        application.setActivationPolicy(.regular)
        application.delegate = controller
        withExtendedLifetime(controller) { application.run() }
    }
}
