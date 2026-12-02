import AppKit
import CoreGraphics
import IOKit.ps
import QuartzCore

final class AppDelegate: NSObject, NSApplicationDelegate {

    private let store = SettingsStore.shared

    private var flakeWindows: [NSWindow] = []
    private var flakeViews: [IceView] = []
    private var pileWindows: [NSWindow] = []
    private var pileViews: [PileView] = []
    private var sceneSignature = ""

    private var statusItem: NSStatusItem?
    private var settingsController: SettingsWindowController?

    private var intensityItems: [NSMenuItem] = []
    private var layerItems: [NSMenuItem] = []
    private var displayItems: [NSMenuItem] = []

    private var pauseItem: NSMenuItem?
    private var loginEntry: NSMenuItem?
    private var batteryItem: NSMenuItem?
    private var nightItem: NSMenuItem?
    private var hideItem: NSMenuItem?
    private var windowSnowItem: NSMenuItem?
    private var lowPowerItem: NSMenuItem?

    private var pollTimer: Timer?
    private var onBattery = false
    private var screensAwake = true
    private var lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    private var idleSeconds: TimeInterval = 0

    /// Night runs from 18:00 to 06:00 local time.
    private static let nightStart = 18
    private static let nightEnd = 6
    /// "Idle" means five minutes without a mouse or keyboard event.
    private static let idleThreshold: TimeInterval = 300

    // MARK: - Derived state

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private var isHiddenForNow: Bool {
        guard let until = store.hiddenUntil else { return false }
        return until > Date()
    }

    private var isNight: Bool {
        let hour = Calendar.current.component(.hour, from: Date())
        return hour >= Self.nightStart || hour < Self.nightEnd
    }

    /// One place that decides whether the crystals should be falling.
    private var shouldAnimate: Bool {
        if store.paused { return false }
        if !screensAwake { return false }
        if isHiddenForNow { return false }
        if store.pauseOnBattery && onBattery { return false }
        if store.nightOnly && !isNight { return false }
        if lowPowerMode && store.pauseInLowPower { return false }
        if store.pauseWhenIdle && idleSeconds > Self.idleThreshold { return false }
        return true
    }

    private var windowLevel: NSWindow.Level {
        store.aboveWindows
            ? .floating
            : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    }

    /// Settled snow always sits above windows, even when the falling crystals are
    /// configured to fall behind them. Snow on a window edge that you cannot see
    /// would be pointless; the falling layer stays where the user put it.
    private var pileLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)))
    }

    private var targetScreens: [NSScreen] {
        guard store.allDisplays else {
            return NSScreen.main.map { [$0] } ?? Array(NSScreen.screens.prefix(1))
        }
        return NSScreen.screens.filter { store.isEnabled($0) }
    }

    /// The rectangle an overlay covers: the whole screen, or the visible area when
    /// the user asked the snow to stay off the menu bar and the Dock.
    private func overlayFrame(for screen: NSScreen) -> NSRect {
        store.avoidEdges ? screen.visibleFrame : screen.frame
    }

    // MARK: - Lifecycle

    func applicationWillFinishLaunching(_ notification: Notification) {
        // A second copy would draw a second layer of ice on top of the first.
        if anotherInstanceIsRunning() {
            NSApp.terminate(nil)
            exit(0)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        buildStatusItem()
        rebuildScenes()
        startMonitoring()
        LoginItem.migrateIfNeeded()
        applyState()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsChanged(_:)),
            name: SettingsStore.didChange,
            object: nil
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        pollTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    private func anotherInstanceIsRunning() -> Bool {
        let identifier = Bundle.main.bundleIdentifier ?? "com.aryannn.icefall"
        let current = NSRunningApplication.current
        let same = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
        return same.contains { $0 != current }
    }

    // MARK: - Overlays

    private func currentSceneSignature() -> String {
        var parts = targetScreens.map { screen in
            "\(SettingsStore.identifier(for: screen)):\(NSStringFromRect(overlayFrame(for: screen)))"
        }
        parts.append("edges=\(store.avoidEdges)")
        parts.append("windowSnow=\(store.windowSnow)")
        return parts.joined(separator: "|")
    }

    private func rebuildScenes() {
        for view in flakeViews { view.isPaused = true }
        for window in flakeWindows { window.orderOut(nil) }
        for window in pileWindows { window.orderOut(nil) }
        flakeWindows.removeAll()
        flakeViews.removeAll()
        pileWindows.removeAll()
        pileViews.removeAll()

        let config = store.snowConfig(reducedMotion: reduceMotion)
        let flakeLevel = windowLevel
        let pileLevel = self.pileLevel

        for screen in targetScreens {
            let overlay = overlayFrame(for: screen)

            let pileStore = store.windowSnow ? PileStore() : nil
            let view = IceView(
                frame: NSRect(origin: .zero, size: overlay.size),
                screen: screen,
                overlay: overlay,
                config: config,
                pileStore: pileStore,
                animated: false
            )
            let window = IceWindow(frame: overlay, view: view, level: flakeLevel)
            window.orderFrontRegardless()
            flakeWindows.append(window)
            flakeViews.append(view)

            if let pileStore {
                let pileView = PileView(overlay: overlay, store: pileStore)
                view.onPilesChanged = { [weak pileView] in
                    pileView?.needsDisplay = true
                }
                let pileWindow = IceWindow(frame: overlay, view: pileView, level: pileLevel)
                pileWindow.orderFrontRegardless()
                pileWindows.append(pileWindow)
                pileViews.append(pileView)
            }
        }

        sceneSignature = currentSceneSignature()
        applyState()
    }

    @objc private func screensChanged() {
        rebuildScenes()
    }

    @objc private func settingsChanged(_ notification: Notification) {
        if currentSceneSignature() != sceneSignature {
            rebuildScenes()
        } else {
            applyState()
        }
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
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(powerStateChanged),
            name: .NSProcessInfoPowerStateDidChange,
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
        onBattery = powerSourceIsBattery()
        idleSeconds = IdleMonitor.secondsSinceLastInput() ?? 0

        if let until = store.hiddenUntil, until <= Date() {
            store.hiddenUntil = nil
        }

        applyState()
    }

    @objc private func powerStateChanged() {
        lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        applyState()
    }

    @objc private func screenSleep() {
        screensAwake = false
        applyState()
    }

    @objc private func screenWake() {
        screensAwake = true
        idleSeconds = 0
        applyState()
    }

    @objc private func accessibilityChanged() {
        rebuildScenes()
    }

    private func powerSourceIsBattery() -> Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue()
        else { return false }
        return (type as String) == (kIOPSBatteryPowerValue as String)
    }

    private func applyState() {
        let animate = shouldAnimate
        if ProcessInfo.processInfo.environment["ICEFALL_DEBUG"] != nil {
            NSLog(
                "Icefall: animate=%d paused=%d screensAwake=%d lowPower=%d pausedOnBattery=%d idle=%.0fs views=%d",
                animate ? 1 : 0,
                store.paused ? 1 : 0,
                screensAwake ? 1 : 0,
                lowPowerMode ? 1 : 0,
                store.pauseOnBattery ? 1 : 0,
                idleSeconds,
                flakeViews.count
            )
        }
        let config = store.snowConfig(reducedMotion: reduceMotion)
        for view in flakeViews {
            view.apply(config)
            view.isPaused = !animate
        }
        for view in pileViews {
            if animate { view.startSparkling() } else { view.stopSparkling() }
            view.isHidden = !animate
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

        let windowSnow = NSMenuItem(title: "Snow on windows", action: #selector(toggleWindowSnow), keyEquivalent: "")
        windowSnow.target = self
        menu.addItem(windowSnow)
        windowSnowItem = windowSnow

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

        let settings = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        let login = NSMenuItem(title: "Start at login", action: #selector(toggleLoginItem), keyEquivalent: "")
        login.target = self
        menu.addItem(login)
        loginEntry = login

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

        let lowPower = NSMenuItem(title: "Pause in Low Power Mode", action: #selector(toggleLowPowerPause), keyEquivalent: "")
        lowPower.target = self
        menu.addItem(lowPower)
        lowPowerItem = lowPower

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
            item.state = index == store.intensity ? .on : .off
        }
        for (index, item) in layerItems.enumerated() {
            item.state = (index == 1) == store.aboveWindows ? .on : .off
        }
        for (index, item) in displayItems.enumerated() {
            item.state = (index == 0) == store.allDisplays ? .on : .off
        }
        windowSnowItem?.state = store.windowSnow ? .on : .off
        loginEntry?.state = LoginItem.isEnabled ? .on : .off
        batteryItem?.state = store.pauseOnBattery ? .on : .off
        nightItem?.state = store.nightOnly ? .on : .off
        lowPowerItem?.state = store.pauseInLowPower ? .on : .off
        hideItem?.title = isHiddenForNow ? "Show ice again" : "Hide for an hour"
        // Say why it is still, otherwise a paused overlay just looks broken.
        if store.paused {
            pauseItem?.title = "Resume"
        } else if lowPowerMode && store.pauseInLowPower {
            pauseItem?.title = "Resume (Low Power Mode)"
        } else if !shouldAnimate {
            pauseItem?.title = "Resume"
        } else {
            pauseItem?.title = "Pause"
        }
    }

    // MARK: - Menu actions

    @objc private func chooseIntensity(_ sender: NSMenuItem) {
        store.intensity = sender.tag
    }

    @objc private func chooseLayer(_ sender: NSMenuItem) {
        store.aboveWindows = sender.tag == 1
        // The level is a property of the window, so it is applied directly rather
        // than through a rebuild (which would restart the snow).
        let level = windowLevel
        for window in flakeWindows {
            window.level = level
            window.orderFrontRegardless()
        }
        updateMenuState()
    }

    @objc private func toggleWindowSnow() {
        store.windowSnow = !store.windowSnow
    }

    @objc private func chooseDisplay(_ sender: NSMenuItem) {
        store.allDisplays = sender.tag == 0
    }

    @objc private func togglePause() {
        let next = !store.paused
        store.paused = next
        // Taking manual control clears a timed hide.
        if next { store.hiddenUntil = nil }
    }

    @objc private func toggleBatteryPause() {
        store.pauseOnBattery = !store.pauseOnBattery
    }

    @objc private func toggleNightOnly() {
        store.nightOnly = !store.nightOnly
    }

    @objc private func toggleLowPowerPause() {
        store.pauseInLowPower = !store.pauseInLowPower
    }

    @objc private func toggleHideForAnHour() {
        if isHiddenForNow {
            store.hiddenUntil = nil
        } else {
            store.hiddenUntil = Date().addingTimeInterval(3600)
        }
    }

    @objc private func showSettings() {
        if settingsController == nil {
            settingsController = SettingsWindowController(store: store)
        }
        settingsController?.show()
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
        store.reset()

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

/// Seconds since the last input event.
///
/// `CGEventSource` reports the session's idle time without any accessibility or
/// input-monitoring permission — it is a timer, not an event tap. If the system
/// declines to answer, the feature simply stays inactive.
enum IdleMonitor {
    static func secondsSinceLastInput() -> TimeInterval? {
        guard let anyEvent = CGEventType(rawValue: 0xFFFF_FFFF) else { return nil }
        let seconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyEvent)
        guard seconds.isFinite, seconds >= 0, seconds < 86_400 * 7 else { return nil }
        return seconds
    }
}
