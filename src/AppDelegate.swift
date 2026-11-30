import AppKit

/// Starts the app at login via a per-user LaunchAgent in ~/Library/LaunchAgents.
/// The agent holds no state of its own: the plist being present is the "on" state,
/// so turning it off is simply removing the file.
enum LoginItem {
    static let label = "local.icefall.app.login"

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    static func setEnabled(_ enabled: Bool) throws {
        let fileManager = FileManager.default

        guard enabled else {
            if fileManager.fileExists(atPath: plistURL.path) {
                try fileManager.removeItem(at: plistURL)
            }
            return
        }

        let executable = Bundle.main.executableURL?.resolvingSymlinksInPath()
        guard let program = executable?.path else {
            throw CocoaError(.fileNoSuchFile)
        }

        let agent: [String: Any] = [
            "Label": label,
            "ProgramArguments": [program],
            "RunAtLoad": true,
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: agent, format: .xml, options: 0)
        try fileManager.createDirectory(
            at: plistURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: plistURL, options: .atomic)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {

    private enum Key {
        static let intensity = "icefall.intensity"
        static let above = "icefall.aboveWindows"
        static let paused = "icefall.paused"
    }

    private var windows: [NSWindow] = []
    private var views: [IceView] = []
    private var statusItem: NSStatusItem?
    private var intensityItems: [NSMenuItem] = []
    private var layerItems: [NSMenuItem] = []
    private var pauseItem: NSMenuItem?
    private var loginItemMenuEntry: NSMenuItem?

    private var intensity: Int { UserDefaults.standard.integer(forKey: Key.intensity) }
    private var aboveWindows: Bool { UserDefaults.standard.bool(forKey: Key.above) }
    private var paused: Bool { UserDefaults.standard.bool(forKey: Key.paused) }

    private var windowLevel: NSWindow.Level {
        aboveWindows
            ? .floating
            : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    }

    // MARK: - Lifecycle

    func applicationWillFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [
            Key.intensity: 1,
            Key.above: false,
            Key.paused: false,
        ])
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        buildStatusItem()
        buildWindows()
        // Keep the login agent pointing at wherever the app lives now.
        if LoginItem.isEnabled { try? LoginItem.setEnabled(true) }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Windows

    private func buildWindows() {
        for window in windows { window.orderOut(nil) }
        windows.removeAll()
        views.removeAll()

        let level = windowLevel
        for screen in NSScreen.screens {
            let view = IceView(
                frame: NSRect(origin: .zero, size: screen.frame.size),
                intensity: intensity
            )
            let window = IceWindow(screen: screen, view: view, level: level)
            window.orderFrontRegardless()
            windows.append(window)
            views.append(view)
            view.isPaused = paused
        }
    }

    @objc private func screensChanged() {
        buildWindows()
    }

    // MARK: - Menu bar

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "snowflake", accessibilityDescription: "Icefall")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Icefall — falling ice on your desktop"
        }

        let menu = NSMenu()

        let title = NSMenuItem(title: "Icefall", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        let intensityMenu = NSMenu()
        let intensityTitles = ["Light", "Medium", "Blizzard"]
        for (index, label) in intensityTitles.enumerated() {
            let entry = NSMenuItem(title: label, action: #selector(chooseIntensity(_:)), keyEquivalent: "")
            entry.tag = index
            entry.target = self
            intensityMenu.addItem(entry)
            intensityItems.append(entry)
        }
        let intensityRoot = NSMenuItem(title: "Amount of ice", action: nil, keyEquivalent: "")
        intensityRoot.submenu = intensityMenu
        menu.addItem(intensityRoot)

        let layerMenu = NSMenu()
        for (index, label) in ["Behind windows", "Above everything"].enumerated() {
            let entry = NSMenuItem(title: label, action: #selector(chooseLayer(_:)), keyEquivalent: "")
            entry.tag = index
            entry.target = self
            layerMenu.addItem(entry)
            layerItems.append(entry)
        }
        let layerRoot = NSMenuItem(title: "Draw", action: nil, keyEquivalent: "")
        layerRoot.submenu = layerMenu
        menu.addItem(layerRoot)

        menu.addItem(.separator())

        let login = NSMenuItem(title: "Start at login", action: #selector(toggleLoginItem), keyEquivalent: "")
        login.target = self
        menu.addItem(login)
        loginItemMenuEntry = login

        menu.addItem(.separator())

        let pause = NSMenuItem(title: "Pause", action: #selector(togglePause), keyEquivalent: "")
        pause.target = self
        menu.addItem(pause)
        pauseItem = pause

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit Icefall", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        item.menu = menu
        statusItem = item
        updateMenuState()
    }

    private func updateMenuState() {
        for (index, item) in intensityItems.enumerated() {
            item.state = index == intensity ? .on : .off
        }
        for (index, item) in layerItems.enumerated() {
            item.state = (index == 1) == aboveWindows ? .on : .off
        }
        pauseItem?.title = paused ? "Resume" : "Pause"
        loginItemMenuEntry?.state = LoginItem.isEnabled ? .on : .off
    }

    // MARK: - Menu actions

    @objc private func chooseIntensity(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.tag, forKey: Key.intensity)
        for view in views { view.setIntensity(sender.tag) }
        updateMenuState()
    }

    @objc private func chooseLayer(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.tag == 1, forKey: Key.above)
        let level = windowLevel
        for window in windows {
            window.level = level
            window.orderFrontRegardless()
        }
        updateMenuState()
    }

    @objc private func togglePause() {
        let next = !paused
        UserDefaults.standard.set(next, forKey: Key.paused)
        for view in views { view.isPaused = next }
        updateMenuState()
    }

    @objc private func toggleLoginItem() {
        let enabled = !LoginItem.isEnabled
        do {
            try LoginItem.setEnabled(enabled)
        } catch {
            NSSound.beep()
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = enabled
                ? "Couldn’t turn on Start at login"
                : "Couldn’t turn off Start at login"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
        updateMenuState()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
