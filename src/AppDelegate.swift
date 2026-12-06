import AppKit
import CoreGraphics
import IOKit.ps
import QuartzCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {

    private let store = SettingsStore.shared

    private var flakeWindows: [NSWindow] = []
    private var flakeViews: [IceView] = []
    private var pileWindows: [NSWindow] = []
    private var pileViews: [PileView] = []
    private var sceneSignature = ""

    private var statusItem: NSStatusItem?
    private var settingsController: SettingsWindowController?
    private let interaction = InteractionController()
    private let focus = FocusSession()

    private var intensityItems: [NSMenuItem] = []
    private var weatherItems: [NSMenuItem] = []
    private var layerItems: [NSMenuItem] = []
    private var displayItems: [NSMenuItem] = []

    private var pauseItem: NSMenuItem?
    private var loginEntry: NSMenuItem?
    private var batteryItem: NSMenuItem?
    private var nightItem: NSMenuItem?
    private var hideItem: NSMenuItem?
    private var windowSnowItem: NSMenuItem?
    private var cleanerItem: NSMenuItem?
    private var lowPowerItem: NSMenuItem?
    private var christmasLightsItem: NSMenuItem?
    private var diwaliDiyasItem: NSMenuItem?
    private var diwaliRangoliItem: NSMenuItem?
    private var treeItem: NSMenuItem?
    private var interactionRoot: NSMenuItem?
    private var interactionItems: [NSMenuItem] = []
    private var startFocusItem: NSMenuItem?
    private var pauseFocusItem: NSMenuItem?
    private var skipBreakItem: NSMenuItem?
    private var stopFocusItem: NSMenuItem?

    private var pollTimer: Timer?
    private var focusTimer: Timer?
    private var fullScreenTimer: Timer?
    private var fullScreenActive = false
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
        store.followReduceMotion && NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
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
        // A full-screen app owns the display: do not draw over it.
        if fullScreenActive { return false }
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
        syncFocusSettings()
        applyActivationPolicy()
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

        // New users should see the settings once, not just a snowflake in the dark.
        if !store.hasLaunchedBefore {
            store.hasLaunchedBefore = true
            DispatchQueue.main.async { [weak self] in self?.showSettings() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showSettings() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        interaction.stop()
        focusTimer?.invalidate()
        focus.stop()
        pollTimer?.invalidate()
        fullScreenTimer?.invalidate()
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
        parts.append("weather=\(store.weather.rawValue)")
        parts.append("windowSnow=\(store.windowSnow)")
        parts.append("dockSnow=\(store.dockSnow)")
        parts.append("interactive=\(store.interactiveSnow)")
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

        let config = store.snowConfig(
            reducedMotion: reduceMotion,
            energySaver: lowPowerMode && !store.pauseInLowPower,
            focusScale: focus.amountScale(),
            pileBoost: focus.pileBoost()
        )
        let flakeLevel = windowLevel
        let pileLevel = self.pileLevel

        for screen in targetScreens {
            let overlay = overlayFrame(for: screen)

            // Snow needs the pile overlay for its drifts; Diwali needs it for diyas,
            // the rangoli and the warm light strand, even though nothing settles.
            let snowDecor = (store.windowSnow || store.dockSnow || store.interactiveSnow || store.christmasLights)
                && store.weather == .snow
            let diwaliDecor = store.weather == .diwali
                && (store.diwaliDiyas || store.diwaliRangoli || store.christmasLights)
            let pileStore = (snowDecor || diwaliDecor) ? PileStore() : nil
            let view = IceView(
                frame: NSRect(origin: .zero, size: overlay.size),
                screen: screen,
                overlay: overlay,
                config: config,
                pileStore: pileStore,
                animated: false
            )
            // The cleaner is drawn on the pile overlay; keep the menu in step with
            // whether a run is active.
            view.onCleanerStateChanged = { [weak self] in
                self?.updateMenuState()
            }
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

        interaction.views = pileViews
        sceneSignature = currentSceneSignature()
        applyState()
    }

    /// Creates or removes pile overlays for the current settings without touching
    /// the falling-snow layers. Toggling Christmas lights therefore applies live
    /// instead of rebuilding every overlay and restarting the snow.
    private func syncPileOverlays() {
        let snowDecor = (store.windowSnow || store.dockSnow || store.interactiveSnow || store.christmasLights)
            && store.weather == .snow
        let diwaliDecor = store.weather == .diwali
            && (store.diwaliDiyas || store.diwaliRangoli || store.christmasLights)
        let needed = snowDecor || diwaliDecor

        if !needed {
            guard !pileViews.isEmpty || !pileWindows.isEmpty
                || flakeViews.contains(where: { $0.pileStore != nil }) else { return }
            for window in pileWindows { window.orderOut(nil) }
            pileWindows.removeAll()
            pileViews.removeAll()
            for view in flakeViews {
                view.onPilesChanged = nil
                view.attachPileStore(nil)
            }
            interaction.views = []
            return
        }

        let screens = targetScreens
        for (index, view) in flakeViews.enumerated() where view.pileStore == nil {
            guard index < screens.count else { continue }
            let overlay = overlayFrame(for: screens[index])
            let pileStore = PileStore()
            let pileView = PileView(overlay: overlay, store: pileStore)
            view.attachPileStore(pileStore)
            view.onPilesChanged = { [weak pileView] in pileView?.needsDisplay = true }
            let pileWindow = IceWindow(frame: overlay, view: pileView, level: pileLevel)
            pileWindow.orderFrontRegardless()
            pileWindows.append(pileWindow)
            pileViews.append(pileView)
        }
        interaction.views = pileViews
    }

    @objc private func screensChanged() {
        rebuildScenes()
    }

    @objc private func settingsChanged(_ notification: Notification) {
        syncFocusSettings()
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

        fullScreenActive = WindowTracker.hasFullScreenApp()
        let fullScreen = Timer(timeInterval: 2, target: self, selector: #selector(checkFullScreen), userInfo: nil, repeats: true)
        RunLoop.main.add(fullScreen, forMode: .common)
        fullScreenTimer = fullScreen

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

        let events = focus.tick(now: Date())
        if events.isEmpty {
            applyState()
        } else {
            handleFocusEvents(events)
        }
    }

    @objc private func checkFullScreen() {
        let active = WindowTracker.hasFullScreenApp()
        guard active != fullScreenActive else { return }
        fullScreenActive = active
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
        // Timers do not fire while asleep; catch the session up from its absolute
        // end date before drawing again.
        let events = focus.tick(now: Date())
        if events.isEmpty {
            applyState()
        } else {
            handleFocusEvents(events)
        }
    }

    @objc private func accessibilityChanged() {
        // Apply live: turning Reduce Motion on must not restart the snow.
        applyState()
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
        applyActivationPolicy()
        syncPileOverlays()
        let config = store.snowConfig(
            reducedMotion: reduceMotion,
            energySaver: lowPowerMode && !store.pauseInLowPower,
            focusScale: focus.amountScale(),
            pileBoost: focus.pileBoost()
        )
        for view in flakeViews {
            view.apply(config)
            view.isPaused = !animate
        }
        for view in pileViews {
            if animate && !reduceMotion { view.startSparkling() } else { view.stopSparkling() }
            view.isHidden = !animate
            // A settings change (e.g. Show Dock edge) has to repaint the overlay even
            // when no pile is growing.
            view.needsDisplay = true
        }
        // Mouse interaction is only live while there is a snow overlay to draw on.
        interaction.views = pileViews
        interaction.mode = store.interactionMode
        interaction.isEnabled = store.interactionMode != .off
            && store.weather == .snow
            && !pileViews.isEmpty
            && !fullScreenActive
        updateMenuState()
    }

    private func applyActivationPolicy() {
        let policy: NSApplication.ActivationPolicy = store.showDockIcon ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
        }
    }

    // MARK: - Menu bar

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "snowflake", accessibilityDescription: "Icefall")
            image?.isTemplate = true
            button.image = image
            button.imagePosition = .imageLeading
            button.toolTip = "Icefall — falling ice on your desktop"
        }

        let menu = NSMenu()

        let title = NSMenuItem(title: "Icefall", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        let intensityMenu = NSMenu()
        for (index, label) in ["Very light", "Light", "Medium", "Heavy", "Blizzard"].enumerated() {
            let entry = NSMenuItem(title: label, action: #selector(chooseIntensity(_:)), keyEquivalent: "")
            entry.tag = index
            entry.target = self
            intensityMenu.addItem(entry)
            intensityItems.append(entry)
        }
        let intensityRoot = NSMenuItem(title: "Amount of ice", action: nil, keyEquivalent: "")
        intensityRoot.submenu = intensityMenu
        menu.addItem(intensityRoot)

        let weatherMenu = NSMenu()
        for (index, weather) in Weather.allCases.enumerated() {
            let entry = NSMenuItem(title: weather.title, action: #selector(chooseWeather(_:)), keyEquivalent: "")
            entry.tag = index
            entry.target = self
            weatherMenu.addItem(entry)
            weatherItems.append(entry)
        }
        let weatherRoot = NSMenuItem(title: "Weather", action: nil, keyEquivalent: "")
        weatherRoot.submenu = weatherMenu
        menu.addItem(weatherRoot)

        menu.addItem(.separator())

        // Strike Lightning Now - only enabled for Hail weather
        strikeLightningItem = NSMenuItem(title: "Strike Lightning Now", action: #selector(strikeLightningNow), keyEquivalent: "")
        strikeLightningItem.isEnabled = store.weather == .hail
        menu.addItem(strikeLightningItem)

        let startFocus = NSMenuItem(title: "Start Focus", action: #selector(startFocusSession), keyEquivalent: "")
        startFocus.target = self
        menu.addItem(startFocus)
        startFocusItem = startFocus

        let pauseFocus = NSMenuItem(title: "Pause Focus", action: #selector(toggleFocusPause), keyEquivalent: "")
        pauseFocus.target = self
        menu.addItem(pauseFocus)
        pauseFocusItem = pauseFocus

        let skipBreak = NSMenuItem(title: "Skip Break", action: #selector(skipFocusBreak), keyEquivalent: "")
        skipBreak.target = self
        menu.addItem(skipBreak)
        skipBreakItem = skipBreak

        let stopFocus = NSMenuItem(title: "Stop Focus", action: #selector(stopFocusSession), keyEquivalent: "")
        stopFocus.target = self
        menu.addItem(stopFocus)
        stopFocusItem = stopFocus

        menu.addItem(.separator())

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

        let interactionMenu = NSMenu()
        for (index, mode) in InteractionMode.allCases.enumerated() {
            let entry = NSMenuItem(title: mode.title, action: #selector(chooseInteractionMode(_:)), keyEquivalent: "")
            entry.tag = index
            entry.target = self
            interactionMenu.addItem(entry)
            interactionItems.append(entry)
        }
        let interactionRoot = NSMenuItem(title: "Interaction", action: nil, keyEquivalent: "")
        interactionRoot.submenu = interactionMenu
        menu.addItem(interactionRoot)
        self.interactionRoot = interactionRoot

        let lights = NSMenuItem(title: "Christmas Lights", action: #selector(toggleChristmasLights), keyEquivalent: "")
        lights.target = self
        menu.addItem(lights)
        christmasLightsItem = lights

        let diyas = NSMenuItem(title: "Diwali Diyas", action: #selector(toggleDiwaliDiyas), keyEquivalent: "")
        diyas.target = self
        menu.addItem(diyas)
        diwaliDiyasItem = diyas

        let rangoli = NSMenuItem(title: "Rangoli", action: #selector(toggleDiwaliRangoli), keyEquivalent: "")
        rangoli.target = self
        menu.addItem(rangoli)
        diwaliRangoliItem = rangoli

        let cleaner = NSMenuItem(title: "Run Cleaner", action: #selector(runCleaner), keyEquivalent: "")
        cleaner.target = self
        menu.addItem(cleaner)
        cleanerItem = cleaner

        let clear = NSMenuItem(title: "Clear Objects", action: #selector(clearObjects), keyEquivalent: "")
        clear.target = self
        menu.addItem(clear)

        let tree = NSMenuItem(title: "Add Christmas Tree", action: #selector(addChristmasTree), keyEquivalent: "")
        tree.target = self
        menu.addItem(tree)
        treeItem = tree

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

    /// Keep the manually managed item states authoritative; without this AppKit
    /// would re-enable any item whose target implements its action.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(startFocusSession) { return focus.state == .idle }
        if menuItem.action == #selector(toggleFocusPause) { return focus.canPauseOrResume }
        if menuItem.action == #selector(skipFocusBreak) { return focus.canSkipBreak }
        if menuItem.action == #selector(stopFocusSession) { return focus.isActive }
        return menuItem.isEnabled
    }

    private func updateMenuState() {
        for (index, item) in intensityItems.enumerated() {
            item.state = index == store.intensity ? .on : .off
        }
        for (index, item) in layerItems.enumerated() {
            item.state = (index == 1) == store.aboveWindows ? .on : .off
        }
        for (index, item) in weatherItems.enumerated() {
            item.state = index == Weather.allCases.firstIndex(of: store.weather) ? .on : .off
        }
        for (index, item) in displayItems.enumerated() {
            item.state = (index == 0) == store.allDisplays ? .on : .off
        }
        windowSnowItem?.state = store.windowSnow ? .on : .off
        // Only snow settles, so the pile option is meaningless for the rest.
        windowSnowItem?.isEnabled = store.weather == .snow
        let mode = store.interactionMode
        interactionRoot?.title = "Interaction: \(mode.shortTitle)"
        interactionRoot?.isEnabled = store.weather == .snow
        for (index, item) in interactionItems.enumerated() {
            item.state = InteractionMode.allCases[index] == mode ? .on : .off
        }
        christmasLightsItem?.state = store.christmasLights ? .on : .off
        christmasLightsItem?.isEnabled = store.weather == .snow || store.weather == .diwali
        diwaliDiyasItem?.state = store.diwaliDiyas ? .on : .off
        diwaliDiyasItem?.isEnabled = store.weather == .diwali
        diwaliRangoliItem?.state = store.diwaliRangoli ? .on : .off
        diwaliRangoliItem?.isEnabled = store.weather == .diwali
        treeItem?.isEnabled = store.interactiveSnow && store.weather == .snow
        startFocusItem?.isEnabled = focus.state == .idle
        pauseFocusItem?.isEnabled = focus.canPauseOrResume
        pauseFocusItem?.title = focus.isPaused ? "Resume Focus" : "Pause Focus"
        skipBreakItem?.isEnabled = focus.canSkipBreak
        stopFocusItem?.isEnabled = focus.isActive
        statusItem?.button?.title = store.focusShowTime ? (focus.menuTitle() ?? "") : ""
        // Disable while a plow is already driving.
        cleanerItem?.isEnabled = !flakeViews.contains { $0.isCleaning }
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

    @objc private func startFocusSession() {
        guard focus.state == .idle else { return }
        focus.startFocus(now: Date())
        updateFocusAfterChange()
    }

    @objc private func toggleFocusPause() {
        if focus.isPaused {
            guard focus.resume(now: Date()) else { return }
        } else {
            guard focus.pause(now: Date()) else { return }
        }
        updateFocusAfterChange()
    }

    @objc private func skipFocusBreak() {
        focus.skipBreak(now: Date())
        updateFocusAfterChange()
    }

    @objc private func stopFocusSession() {
        focus.stop()
        updateFocusAfterChange()
    }

    private func updateFocusAfterChange() {
        updateFocusTimer()
        applyState()
    }

    private func syncFocusSettings() {
        focus.configure(
            focusMinutes: store.focusMinutes,
            shortBreakMinutes: store.shortBreakMinutes,
            longBreakMinutes: store.longBreakMinutes
        )
    }

    private func updateFocusTimer() {
        if focus.isActive {
            guard focusTimer == nil else { return }
            let timer = Timer(timeInterval: 1, target: self, selector: #selector(focusTick), userInfo: nil, repeats: true)
            RunLoop.main.add(timer, forMode: .common)
            focusTimer = timer
        } else {
            focusTimer?.invalidate()
            focusTimer = nil
        }
    }

    @objc private func focusTick() {
        let events = focus.tick(now: Date())
        if events.isEmpty {
            // The ramp is part of the config, so redraw it while the timer runs.
            applyState()
        } else {
            handleFocusEvents(events)
        }
    }

    private func handleFocusEvents(_ events: [FocusSession.Event]) {
        guard !events.isEmpty else { return }
        var runPlow = false
        for event in events {
            switch event {
            case .focusEnded:
                // Skipped when a long sleep already carried the session past its break.
                if store.focusAutoClear && focus.isBreak { runPlow = true }
            case .breakEnded:
                break
            }
        }
        if runPlow {
            for view in flakeViews { view.startCleaner() }
        }
        if store.focusSound {
            NSSound(named: NSSound.Name("Glass"))?.play()
        }
        updateFocusTimer()
        applyState()
    }

    @objc private func chooseIntensity(_ sender: NSMenuItem) {
        store.intensity = sender.tag
    }

    @objc private func chooseWeather(_ sender: NSMenuItem) {
        let index = min(Weather.allCases.count - 1, max(0, sender.tag))
        store.weather = Weather.allCases[index]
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

    @objc private func chooseInteractionMode(_ sender: NSMenuItem) {
        let index = min(InteractionMode.allCases.count - 1, max(0, sender.tag))
        store.interactionMode = InteractionMode.allCases[index]
    }

    @objc private func toggleChristmasLights() {
        store.christmasLights = !store.christmasLights
    }

    @objc private func toggleDiwaliDiyas() {
        store.diwaliDiyas = !store.diwaliDiyas
    }

    @objc private func toggleDiwaliRangoli() {
        store.diwaliRangoli = !store.diwaliRangoli
    }

    @objc private func addChristmasTree() {
        for view in pileViews {
            view.store.addChristmasTree()
            view.needsDisplay = true
        }
    }

    @objc private func runCleaner() {
        for view in flakeViews {
            view.startCleaner()
        }
        updateMenuState()
    }

    @objc private func clearObjects() {
        for view in pileViews {
            view.store.clearObjects()
            view.needsDisplay = true
        }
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
    @objc private func strikeLightningNow(_ sender: NSMenuItem) {
        // Only strike if Hail weather is active
        guard store.weather == .hail else { return }
        // Find the associated IceView and call strikeLightning
        if let lastView = flakeViews.last {
            lastView.strikeLightning()
        }
    }

}
