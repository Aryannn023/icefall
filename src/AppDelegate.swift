import AppKit
import IOKit.ps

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
        static let pauseOnBattery = "icefall.pauseOnBattery"
        static let nightOnly = "icefall.nightOnly"
        static let allDisplays = "icefall.allDisplays"
        static let hiddenUntil = "icefall.hiddenUntil"
    }

    /// Night runs from 18:00 to 06:00 local time.
    private static let nightStart = 18
    private static let nightEnd = 6

    private var windows: [NSWindow] = []
    private var views: [IceView] = []
    private var statusItem: NSStatusItem?

    private var intensityItems: [NSMenuItem] = []
    private var layerItems: [NSMenuItem] = []
    private var displayItems: [NSMenuItem] = []

    private var pauseItem: NSMenuItem?
    private var loginItemMenuEntry: NSMenuItem?
    private var batteryItem: NSMenuItem?
    private var nightItem: NSMenuItem?
    private var hideItem: NSMenuItem?

    private var pollTimer: Timer?
    private var onBattery = false
    private var screensAwake = true

    // MARK: - Stored settings

    private var intensity: Int { UserDefaults.standard.integer(forKey: Key.intensity) }
    private var aboveWindows: Bool { UserDefaults.standard.bool(forKey: Key.above) }
    private var paused: Bool { UserDefaults.standard.bool(forKey: Key.paused) }
    private var pauseOnBattery: Bool { UserDefaults.standard.bool(forKey: Key.pauseOnBattery) }
    private var nightOnly: Bool { UserDefaults.standard.bool(forKey: Key.nightOnly) }
    private var allDisplays: Bool { UserDefaults.standard.bool(forKey: Key.allDisplays) }

    private var hiddenUntil: Date? {
        let stamp = UserDefaults.standard.double(forKey: Key.hiddenUntil)
        return stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
    }

    // MARK: - Derived state

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private var isHiddenForNow: Bool {
        guard let until = hiddenUntil else { return false }
        return until > Date()
    }

    private var isNight: Bool {
        let hour = Calendar.current.component(.hour, from: Date())
        return hour >= Self.nightStart || hour < Self.nightEnd
    }

    /// One place that decides whether the crystals should be falling.
    private var shouldAnimate: Bool {
        if paused { return false }
        if !screensAwake { return false }
        if isHiddenForNow { return false }
        if pauseOnBattery && onBattery { return false }
        if nightOnly && !isNight { return false }
        return true
    }

    /// Reduce Motion trades density for the same look, calmer.
    private var viewIntensity: Int {
        reduceMotion ? min(intensity, 0) : intensity
    }

    private var windowLevel: NSWindow.Level {
        aboveWindows
            ? .floating
            : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    }

    private var targetScreens: [NSScreen] {
        guard !allDisplays else { return NSScreen.screens }
        return NSScreen.main.map { [$0] } ?? Array(NSScreen.screens.prefix(1))
    }

    // MARK: - Lifecycle

    func applicationWillFinishLaunching(_ notification: Notification) {
        // A second copy would draw a second layer of ice on top of the first.
        if anotherInstanceIsRunning() {
            NSApp.terminate(nil)
            exit(0)
        }

        UserDefaults.standard.register(defaults: [
            Key.intensity: 1,
            Key.above: false,
            Key.paused: false,
            Key.pauseOnBattery: false,
            Key.nightOnly: false,
            Key.allDisplays: true,
        ])
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        buildStatusItem()
        buildWindows()
        // Keep the login agent pointing at wherever the app lives now.
        if LoginItem.isEnabled { try? LoginItem.setEnabled(true) }
        startMonitoring()
        applyState()
    }

    func applicationWillTerminate(_ notification: Notification) {
        pollTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    private func anotherInstanceIsRunning() -> Bool {
        let identifier = Bundle.main.bundleIdentifier ?? "local.icefall.app"
        let current = NSRunningApplication.current
        let same = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
        return same.contains { $0 != current }
    }

    // MARK: - Windows

    private func buildWindows() {
        for window in windows { window.orderOut(nil) }
        windows.removeAll()
        views.removeAll()

        let level = windowLevel
        for screen in targetScreens {
            let view = IceView(
                frame: NSRect(origin: .zero, size: screen.frame.size),
                intensity: viewIntensity
            )
            let window = IceWindow(screen: screen, view: view, level: level)
            window.orderFrontRegardless()
            windows.append(window)
            views.append(view)
        }
        applyState()
    }

    @objc private func screensChanged() {
        buildWindows()
    }

    // MARK: - Monitoring

    private func startMonitoring() {
        onBattery = powerSourceIsBattery()

        let poll = Timer(timeInterval: 20, target: self, selector: #selector(poll), userInfo: nil, repeats: true)
        RunLoop.main.add(poll, forMode: .common)
        pollTimer = poll

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(screenSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(screenWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(screenSleep), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(screenWake), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(accessibilityChanged), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    @objc private func poll() {
        let battery = powerSourceIsBattery()
        if battery != onBattery { onBattery = battery }

        if let until = hiddenUntil, until <= Date() {
            UserDefaults.standard.removeObject(forKey: Key.hiddenUntil)
        }

        applyState()
    }

    @objc private func screenSleep() {
        screensAwake = false
        applyState()
    }

    @objc private func screenWake() {
        screensAwake = true
        applyState()
    }

    @objc private func accessibilityChanged() {
        buildWindows()
    }

    private func powerSourceIsBattery() -> Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue()
        else { return false }
        return (type as String) == (kIOPSBatteryPowerValue as String)
    }

    private func applyState() {
        let animate = shouldAnimate
        let reduced = reduceMotion
        for view in views {
            view.reducedMotion = reduced
            view.isPaused = !animate
        }
        updateMenuState()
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
        for (index, label) in ["Light", "Medium", "Blizzard"].enumerated() {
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

        let displayMenu = NSMenu()
        for (index, label) in ["All displays", "Main display only"].enumerated() {
            let entry = NSMenuItem(title: label, action: #selector(chooseDisplay(_:)), keyEquivalent: "")
            entry.tag = index
            entry.target = self
            displayMenu.addItem(entry)
            displayItems.append(entry)
        }
        let displayRoot = NSMenuItem(title: "Screens", action: nil, keyEquivalent: "")
        displayRoot.submenu = displayMenu
        menu.addItem(displayRoot)

        menu.addItem(.separator())

        let login = NSMenuItem(title: "Start at login", action: #selector(toggleLoginItem), keyEquivalent: "")
        login.target = self
        menu.addItem(login)
        loginItemMenuEntry = login

        menu.addItem(.separator())

        let battery = NSMenuItem(title: "Pause on battery", action: #selector(toggleBatteryPause), keyEquivalent: "")
        battery.target = self
        menu.addItem(battery)
        batteryItem = battery

        let night = NSMenuItem(title: "Night only (6pm–6am)", action: #selector(toggleNightOnly), keyEquivalent: "")
        night.target = self
        menu.addItem(night)
        nightItem = night

        let hide = NSMenuItem(title: "Hide for an hour", action: #selector(toggleHideForAnHour), keyEquivalent: "")
        hide.target = self
        menu.addItem(hide)
        hideItem = hide

        menu.addItem(.separator())

        let pause = NSMenuItem(title: "Pause", action: #selector(togglePause), keyEquivalent: "")
        pause.target = self
        menu.addItem(pause)
        pauseItem = pause

        menu.addItem(.separator())

        let uninstall = NSMenuItem(title: "Uninstall Icefall…", action: #selector(uninstall), keyEquivalent: "")
        uninstall.target = self
        menu.addItem(uninstall)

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
        for (index, item) in displayItems.enumerated() {
            item.state = (index == 0) == allDisplays ? .on : .off
        }
        loginItemMenuEntry?.state = LoginItem.isEnabled ? .on : .off
        batteryItem?.state = pauseOnBattery ? .on : .off
        nightItem?.state = nightOnly ? .on : .off
        hideItem?.title = isHiddenForNow ? "Show ice again" : "Hide for an hour"
        pauseItem?.title = (paused || !shouldAnimate) ? "Resume" : "Pause"
    }

    // MARK: - Menu actions

    @objc private func chooseIntensity(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.tag, forKey: Key.intensity)
        for view in views { view.setIntensity(viewIntensity) }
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

    @objc private func chooseDisplay(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.tag == 0, forKey: Key.allDisplays)
        buildWindows()
    }

    @objc private func togglePause() {
        let next = !paused
        UserDefaults.standard.set(next, forKey: Key.paused)
        // Taking manual control clears a timed hide.
        if next { UserDefaults.standard.removeObject(forKey: Key.hiddenUntil) }
        applyState()
    }

    @objc private func toggleBatteryPause() {
        UserDefaults.standard.set(!pauseOnBattery, forKey: Key.pauseOnBattery)
        applyState()
    }

    @objc private func toggleNightOnly() {
        UserDefaults.standard.set(!nightOnly, forKey: Key.nightOnly)
        applyState()
    }

    @objc private func toggleHideForAnHour() {
        if isHiddenForNow {
            UserDefaults.standard.removeObject(forKey: Key.hiddenUntil)
        } else {
            let until = Date().addingTimeInterval(3600)
            UserDefaults.standard.set(until.timeIntervalSince1970, forKey: Key.hiddenUntil)
        }
        applyState()
    }

    @objc private func toggleLoginItem() {
        let enabled = !LoginItem.isEnabled
        do {
            try LoginItem.setEnabled(enabled)
        } catch {
            NSSound.beep()
            presentAlert(
                "Couldn’t \(enabled ? "turn on" : "turn off") Start at login",
                error.localizedDescription
            )
        }
        updateMenuState()
    }

    @objc private func uninstall() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Uninstall Icefall?"
        alert.informativeText = "This removes the login item and saved preferences, then moves Icefall.app to the Trash."
        alert.addButton(withTitle: "Uninstall")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        try? LoginItem.setEnabled(false)
        if let identifier = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: identifier)
        }

        let bundle = Bundle.main.bundleURL
        if bundle.pathExtension == "app" {
            try? FileManager.default.trashItem(at: bundle, resultingItemURL: nil)
        }

        NSApp.terminate(nil)
    }

    private func presentAlert(_ message: String, _ detail: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.runModal()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
