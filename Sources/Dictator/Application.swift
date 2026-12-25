import AVFoundation
import AppKit
import SwiftUI
import DictatorCore
import ServiceManagement

@main struct Application {
    @MainActor static func main() {
        let options = CommandLine.arguments.dropFirst()
        func instances() -> [NSRunningApplication] {
            NSRunningApplication.runningApplications(withBundleIdentifier: "io.github.willhatfield.dictator")
                .filter { $0.processIdentifier != getpid() && $0.bundleURL == Bundle.main.bundleURL }
        }
        func status(_ app: NSRunningApplication) -> RuntimeStatus? {
            RuntimeStatus.read(supportFolder.appendingPathComponent(".instance"), running: app.processIdentifier)
        }
        if options.contains("--status") {
            let running = instances()
            print("Menu bar app running", !running.isEmpty)
            if let live = running.compactMap(status).first {
                print("Microphone authorized", live.microphone)
                print("Accessibility trusted", live.accessibility)
                print("Recording shortcuts active", live.shortcuts)
                print("Speech model ready", live.model)
                print("Voice detector ready", live.detector)
                print("Busy", live.busy)
                print("Paused", live.paused)
            } else { print("Open Dictator to check its permissions.") }
            print("Launch at login registered", SMAppService.mainApp.status == .enabled)
            print("Login approval needed", SMAppService.mainApp.status == .requiresApproval)
            return
        }
        if options.contains("--uninstall") || options.contains("--stop-for-update") {
            let running = instances()
            if options.contains("--stop-for-update"), running.contains(where: { status($0)?.busy == true }) {
                print("Finish or cancel the active dictation or timing test, then update again.")
                exit(1)
            }
            running.forEach { _ = $0.terminate() }
            let end = Date().addingTimeInterval(5)
            while running.contains(where: { !$0.isTerminated }) && Date() < end {
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            }
            guard running.allSatisfy({ $0.isTerminated }) else {
                print("Quit Dictator from the menu bar and try again.")
                exit(1)
            }
            if options.contains("--uninstall"), SMAppService.mainApp.status != .notRegistered {
                do { try SMAppService.mainApp.unregister() } catch { print(error.localizedDescription) }
            }
            return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

enum SectionName: String, CaseIterable, Identifiable {
    case general = "General"
    case writing = "Writing"
    case profiles = "Profiles"
    case statistics = "Statistics"
    case history = "History"
    case snippets = "Snippets"
    case dictionary = "Dictionary"
    case corrections = "Personalization"
    case models = "Model"
    case microphone = "Microphone"
    case shortcuts = "Shortcuts"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .general: "switch.2"
        case .writing: "text.alignleft"
        case .profiles: "square.stack.3d.up"
        case .statistics: "chart.bar"
        case .history: "clock.arrow.circlepath"
        case .snippets: "text.badge.plus"
        case .dictionary: "book"
        case .corrections: "person.crop.circle.badge.checkmark"
        case .models: "cpu"
        case .microphone: "mic"
        case .shortcuts: "keyboard"
        }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let controller = Controller()
    private var item: NSStatusItem!
    private var window: NSWindow?
    private var lockFile: Int32 = -1
    private var published: RuntimeStatus?
    private var observers = [NSObjectProtocol]()

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            try FileManager.default.createDirectory(at: supportFolder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            lockFile = open(supportFolder.appendingPathComponent(".instance").path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
            guard lockFile >= 0, flock(lockFile, LOCK_EX | LOCK_NB) == 0 else { NSApp.terminate(nil); return }
            _ = fcntl(lockFile, F_SETFD, FD_CLOEXEC)
        } catch {
            NSAlert(error: error).runModal()
            NSApp.terminate(nil)
            return
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.toolTip = "Dictator"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        configureEditMenu()
        controller.updateIcon = { [weak self] in self?.icon() }
        controller.start()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.screensDidSleepNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.controller.sleep() }
            })
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.screensDidWakeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.controller.wake() }
            })
        }
        // An in-place update must not take focus from the user's editor.
        // The menu icon still indicates any setup needed after a new signature.
        if !CommandLine.arguments.contains("--background-update"),
           controller.requiresSetup || !controller.alert.isEmpty { show(.general) }
    }

    private func configureEditMenu() {
        let main = NSMenu()
        let app = NSMenu()
        main.addItem(withTitle: "Dictator", action: nil, keyEquivalent: "").submenu = app
        app.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(withTitle: "Quit Dictator", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "Edit")
        main.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        for (name, action, key) in [("Undo","undo:","z"),("Redo","redo:","Z"),("Cut","cut:","x"),
                                    ("Copy","copy:","c"),("Paste","paste:","v"),("Select All","selectAll:","a")] {
            edit.addItem(withTitle: name, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        NSApp.mainMenu = main
    }
    private func icon() {
        let live = RuntimeStatus(pid: getpid(), microphone: controller.micAccess, accessibility: controller.access,
                                 shortcuts: controller.shortcutReady && !controller.testing,
                                 model: controller.ready, detector: controller.ready && controller.voiceDetector,
                                 busy: controller.busy || controller.testing, paused: controller.preferences.paused)
        if live != published, live.publish(to: lockFile) { published = live }
        let name = controller.preferences.paused ? "pause.circle" :
            controller.recording ? "mic.fill" : controller.busy ? "ellipsis.circle" :
            controller.requiresSetup ? "mic.badge.plus" : "waveform"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Dictator")
            ?? NSImage(systemSymbolName: "mic", accessibilityDescription: "Dictator")
        image?.isTemplate = true
        item?.button?.image = image
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let paused = controller.preferences.paused
        let status = paused ? "Paused" : controller.requiresSetup ? "Setup needed" :
            controller.recording ? "Recording" : controller.ready ? "Ready" : "Loading model"
        menu.addItem(withTitle: "Dictator  ·  \(status)", action: nil, keyEquivalent: "")
        if controller.recovery.item?.interrupted == true {
            let title = controller.recovery.armed ? "Cancel resume" : "Resume on next press"
            menu.addItem(withTitle: title, action: #selector(resumeTake), keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        for section in SectionName.allCases {
            let entry = menu.addItem(withTitle: section.rawValue + "…", action: #selector(openSection(_:)), keyEquivalent: section == .general ? "," : "")
            entry.image = NSImage(systemSymbolName: section.icon, accessibilityDescription: nil)
            entry.representedObject = section.rawValue
            entry.target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: paused ? "Resume dictation" : "Pause dictation", action: #selector(pause), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit Dictator", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }
    @objc private func resumeTake() { controller.recovery.toggleResume() }
    @objc private func pause() { controller.preferences.paused.toggle() }
    @objc private func openSection(_ sender: NSMenuItem) {
        show(SectionName(rawValue: sender.representedObject as? String ?? "") ?? .general)
    }
    private func show(_ section: SectionName) {
        controller.refresh()
        controller.refreshAccess()
        controller.section = section
        if window == nil {
            let root = NSHostingController(rootView: SettingsView(app: controller))
            let main = NSWindow(contentViewController: root)
            main.styleMask = [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView]
            main.title = "Dictator"
            main.toolbarStyle = .unified
            main.isReleasedWhenClosed = false
            main.setContentSize(NSSize(width: 810, height: 600))
            main.setFrameAutosaveName("Dictator.Settings")
            main.center()
            window = main
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        controller.returnedToSettings()
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show(.general)
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) {
        if item != nil { controller.quit() }
        if published != nil { RuntimeStatus.clear(lockFile) }
        if lockFile >= 0 { close(lockFile) }
    }
}
