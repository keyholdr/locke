import AppKit
import Observation
import SwiftUI
import LockeCore

@main
@MainActor
enum LockeApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = ApplicationDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var session: Session?
    private var window: NSWindow?
    private var status: NSStatusItem?
    private let transferInfo = NSMenuItem()
    private let transferDivider = NSMenuItem.separator()
    private var quitting = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            var folder = try FileManager.default.url(for: .applicationSupportDirectory,
                in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("Locke")
            #if DEBUG
            if let location = ProcessInfo.processInfo.environment["LOCKE_TEST_HOME"] {
                folder = URL(fileURLWithPath: location, isDirectory: true)
            }
            #endif
            let session = try Session(folder: folder)
            self.session = session
            let frame = NSRect(x: 0, y: 0, width: 1060, height: 720)
            let window = NSWindow(contentRect: frame, styleMask: [.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "Locke"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.minSize = NSSize(width: 770, height: 540)
            window.delegate = self
            window.isReleasedWhenClosed = false
            window.center()
            window.setFrameAutosaveName("LockeMainWindow")
            window.contentView = NSHostingView(rootView: RootView(session: session))
            self.window = window
            installMenus()
            observeDownload()
            show()
            Task { await session.load() }
        } catch {
            NSAlert(error: error).runModal()
            NSApp.terminate(nil)
        }
    }

    private func installMenus() {
        let bar = NSMenu()
        func menu(_ name: String) -> NSMenu {
            let item = NSMenuItem()
            let child = NSMenu(title: name)
            bar.addItem(item)
            item.submenu = child
            return child
        }
        let app = menu("Locke")
        app.addItem(withTitle: "About Locke", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Locke", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Locke", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = menu("File")
        file.addItem(withTitle: "New Thread", action: #selector(newThread), keyEquivalent: "n").target = self
        file.addItem(withTitle: "New Project…", action: #selector(newProject), keyEquivalent: "N").target = self
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = menu("Edit")
        for (name, command, key) in [("Undo","undo:","z"),("Redo","redo:","Z"),("Cut","cut:","x"),
                                    ("Copy","copy:","c"),("Paste","paste:","v"),("Select All","selectAll:","a")] {
            edit.addItem(withTitle: name, action: Selector(command), keyEquivalent: key)
        }
        let view = menu("View")
        view.addItem(withTitle: "Toggle Sidebar", action: #selector(toggleSidebar), keyEquivalent: "s")
            .keyEquivalentModifierMask = [.control,.command]
        view.items.first?.target = self
        NSApp.mainMenu = bar

        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(systemSymbolName: "books.vertical", accessibilityDescription: "Locke")
        image?.isTemplate = true
        status.button?.image = image
        status.button?.toolTip = "Locke"
        let actions = NSMenu()
        actions.addItem(transferInfo)
        actions.addItem(transferDivider)
        actions.addItem(withTitle: "Open Locke", action: #selector(show), keyEquivalent: "").target = self
        actions.addItem(.separator())
        actions.addItem(withTitle: "Quit Locke", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        status.menu = actions
        self.status = status
    }

    private func observeDownload() {
        guard !quitting else { return }
        let summary = withObservationTracking {
            session?.download?.menuSummary
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeDownload() }
        }
        transferInfo.title = summary ?? ""
        transferInfo.isHidden = summary == nil
        transferDivider.isHidden = summary == nil
        status?.button?.toolTip = summary ?? "Locke"
    }

    @objc private func show() {
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func newProject() {
        show()
        if session?.space != nil { session?.showProject = true }
    }

    @objc private func newThread() {
        show()
        if session?.workspace != nil { session?.sheet = .thread }
        else { session?.newChat() }
    }

    @objc private func toggleSidebar() { session?.sidebar.toggle() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }

    func windowWillClose(_ notification: Notification) {
        if !quitting { NSApp.setActivationPolicy(.accessory) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !quitting, let session else { return quitting ? .terminateLater : .terminateNow }
        quitting = true
        Task {
            await session.shutdown()
            if let status { NSStatusBar.system.removeStatusItem(status) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
