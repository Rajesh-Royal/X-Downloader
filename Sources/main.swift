import AppKit
import SwiftUI

let appName =
    Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
    ?? ProcessInfo.processInfo.processName
let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
let files = FileManager.default
// Keep the original storage path and window key so existing installations retain their state.
let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(
    "SplitFetch")
let applications = files.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
let destination = applications.appendingPathComponent("\(appName).app")
let requirementsText = """
    Requires macOS 14 or later on Apple silicon or Intel, an internet connection and space for your download.

    Everything else is built in. No Python, Homebrew, FFmpeg or administrator password is needed.

    For educational purposes only. Use is limited to noncommercial learning, teaching and research. Save only authorized content and follow each service’s terms. This app is unaffiliated with X Corp. and FxTwitter.
    """

func requirements() {
    let alert = NSAlert()
    alert.messageText = "\(appName) \(version) • Requirements"
    alert.informativeText =
        requirementsText + """


            Paste a public X post to review media via FxTwitter. Direct HTTP and HTTPS links also work. Pasting opens the file review. Choose a queue and run one file at a time or up to six in parallel. Queue for later keeps the files paused until you resume.

            Closing the last window pauses the queue. Reopen \(appName) and choose Resume. Links for unfinished files are stored locally. Removing a row deletes its log.
            """
    alert.addButton(withTitle: "OK")
    if let license = Bundle.main.url(forResource: "LICENSE", withExtension: "txt") {
        alert.addButton(withTitle: "View License")
        if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(license) }
    } else {
        alert.runModal()
    }
}

func problem(_ message: String) {
    let alert = NSAlert()
    alert.messageText = appName
    alert.informativeText = message
    alert.alertStyle = .warning
    alert.runModal()
}

func install(_ bundle: URL, to destination: URL) throws {
    try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
    let temp = destination.deletingLastPathComponent().appendingPathComponent(".\(appName)-\(UUID()).app")
    defer { try? files.removeItem(at: temp) }
    try files.copyItem(at: bundle, to: temp)
    guard Bundle(url: temp)?.bundleIdentifier == Bundle.main.bundleIdentifier else {
        throw CocoaError(.fileReadCorruptFile)
    }
    try files.moveItem(at: temp, to: destination)
}

// Show requirements before touching queue data. A portable copy never overwrites an installed app.
func offerInstall() -> Bool {
    let url = Bundle.main.bundleURL
    let path = url.resolvingSymlinksInPath().path
    if path == destination.resolvingSymlinksInPath().path || path.hasPrefix("/Applications/") { return false }
    let exists = files.fileExists(atPath: destination.path)
    let alert = NSAlert()
    alert.messageText = exists ? "\(appName) is already installed" : "Install \(appName)?"
    alert.informativeText =
        requirementsText + "\n\n"
        + (exists
            ? "Open the installed copy in ~/Applications or run this copy once."
            : "Install & Open copies \(appName) to your Applications folder (~/Applications) and opens it.")
    alert.addButton(withTitle: exists ? "Open installed copy" : "Install & Open")
    alert.addButton(withTitle: "Run Once")
    alert.addButton(withTitle: "Quit")
    switch alert.runModal() {
    case .alertFirstButtonReturn:
        do {
            if !exists { try install(url, to: destination) }
            guard Bundle(url: destination)?.bundleIdentifier == Bundle.main.bundleIdentifier else {
                throw CocoaError(.fileWriteFileExists)
            }
            let config = NSWorkspace.OpenConfiguration()
            config.createsNewApplicationInstance = true
            NSWorkspace.shared.openApplication(at: destination, configuration: config) { _, error in
                DispatchQueue.main.async {
                    if let error = error { problem(error.localizedDescription) }
                    NSApp.terminate(nil)
                }
            }
        } catch {
            problem(
                "Could not install \(appName). \(error.localizedDescription) You can run it from this location instead."
            )
            return false
        }
        return true
    case .alertSecondButtonReturn: return false
    default:
        NSApp.terminate(nil)
        return true
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    var manager: Manager?
    var window: NSWindow?
    var lock: Int32 = -1
    @objc func showHelp() { requirements() }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        if offerInstall() { return }
        do {
            try files.createDirectory(
                at: support, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            lock = Darwin.open(support.appendingPathComponent("instance.lock").path, O_CREAT | O_RDWR, 0o600)
            guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else {
                problem("\(appName) cannot lock its queue. Check whether another copy is running.")
                NSApp.terminate(nil)
                return
            }
            let engine = try Manager(directory: support)
            manager = engine
            let home = Home(model: Dashboard(engine))
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 550, height: 620),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = appName
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: home)
            w.contentMinSize = NSSize(width: 495, height: 535)
            w.center()
            w.setFrameAutosaveName("SplitFetch")
            window = w
            w.makeKeyAndOrderFront(nil)
        } catch {
            problem("Could not load the queue. \(error.localizedDescription)\n\n\(support.path)")
            NSApp.terminate(nil)
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { window != nil }
    func applicationWillTerminate(_ notification: Notification) {
        manager?.shutdown()
        if lock >= 0 { Darwin.close(lock) }
    }
}

let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
let bar = NSMenu()
func submenu(_ title: String) -> NSMenu {
    let menu = NSMenu(title: title)
    bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
    return menu
}
let main = submenu(appName)
main.addItem(
    withTitle: "About \(appName)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
    keyEquivalent: "")
main.addItem(withTitle: "Requirements and Help", action: #selector(Delegate.showHelp), keyEquivalent: "?").target =
    delegate
main.addItem(.separator())
main.addItem(withTitle: "Hide \(appName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
main.addItem(withTitle: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
let edit = submenu("Edit")
for (title, action, key) in [
    ("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"),
    ("Select All", "selectAll:", "a"),
] {
    edit.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
}
let win = submenu("Window")
win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
app.mainMenu = bar
app.run()
