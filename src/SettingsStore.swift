import AppKit

/// Every persisted setting, in one place.
///
/// The `icefall.*` keys are load-bearing: an install that has been running since
/// 1.0 keeps its density, layer and pause choices after upgrading. New settings are
/// additive, and the one rename (the bundle identifier) is handled by
/// `migrateLegacyDomain()`.
final class SettingsStore {

    static let shared = SettingsStore()
    static let didChange = Notification.Name("IcefallSettingsDidChange")

    private enum Key {
        static let intensity = "icefall.intensity"
        static let above = "icefall.aboveWindows"
        static let paused = "icefall.paused"
        static let pauseOnBattery = "icefall.pauseOnBattery"
        static let nightOnly = "icefall.nightOnly"
        static let allDisplays = "icefall.allDisplays"
        static let hiddenUntil = "icefall.hiddenUntil"

        // 1.2
        static let windowSnow = "icefall.windowSnow"
        static let slowMelt = "icefall.slowMelt"
        static let wind = "icefall.wind"
        static let flakeSize = "icefall.flakeSize"
        static let avoidEdges = "icefall.avoidEdges"
        static let displays = "icefall.displays"
        static let engine = "icefall.engine"
        static let pauseWhenIdle = "icefall.pauseWhenIdle"
        static let pauseInLowPower = "icefall.pauseInLowPower"
        static let migrated = "icefall.migratedFromLocalDomain"

        // 1.3
    

    /// Flash intensity 0-100%, default 60, for lightning strikes.
    static let lightningFlashIntensity = "icefall.lightningFlashIntensity"

    /// Enable thunder sound for lightning strikes.
    static let enableThunder = "icefall.enableThunder"
    static let weather = "icefall.weather"

        // 1.4
        static let dockSnow = "icefall.dockSnow"
        static let dockWidth = "icefall.dockWidth"
        static let dockTopAdjustment = "icefall.dockTopAdjustment"
        static let showDockEdge = "icefall.showDockEdge"
        static let automaticCleaner = "icefall.automaticCleaner"
        static let cleanerInterval = "icefall.cleanerInterval"
        static let interactiveSnow = "icefall.interactiveSnow"
        static let christmasLights = "icefall.christmasLights"
        static let showDockIcon = "icefall.showDockIcon"
        static let hasLaunchedBefore = "icefall.hasLaunchedBefore"

        // 1.5
        static let interactionMode = "icefall.interactionMode"
        static let interactionMigrated = "icefall.interactionMigrated"
        static let followReduceMotion = "icefall.followReduceMotion"
        static let focusMinutes = "icefall.focusMinutes"
        static let shortBreakMinutes = "icefall.shortBreakMinutes"
        static let longBreakMinutes = "icefall.longBreakMinutes"
        static let focusAutoClear = "icefall.focusAutoClear"
        static let focusShowTime = "icefall.focusShowTime"
        static let focusSound = "icefall.focusSound"
        static let diwaliDiyas = "icefall.diwaliDiyas"
        static let diwaliRangoli = "icefall.diwaliRangoli"
    }

    /// The bundle identifier the app shipped with before 1.2.
    private static let legacyIdentifier = "local.icefall.app"

    private let defaults = UserDefaults.standard

    private init() {
        defaults.register(defaults: [
            Key.intensity: 2,
            Key.above: false,
            Key.paused: false,
            Key.pauseOnBattery: false,
            Key.nightOnly: false,
            Key.allDisplays: true,
            Key.windowSnow: false,
            Key.slowMelt: false,
            Key.wind: 0.5,
            Key.flakeSize: 1.0,
            Key.avoidEdges: false,
            Key.engine: SnowEngineChoice.auto.rawValue,
            Key.pauseWhenIdle: false,
            Key.pauseInLowPower: true,
            Key.weather: Weather.snow.rawValue,
            Key.dockSnow: false,
            Key.dockWidth: 1.0,
            Key.dockTopAdjustment: 0.0,
            Key.showDockEdge: false,
            Key.automaticCleaner: false,
            Key.cleanerInterval: 90.0,
            Key.interactiveSnow: true,
            Key.christmasLights: false,
            Key.showDockIcon: false,
            Key.hasLaunchedBefore: false,
            Key.interactionMode: InteractionMode.holdOption.rawValue,
            Key.interactionMigrated: false,
            Key.followReduceMotion: true,
            Key.focusMinutes: 25,
            Key.shortBreakMinutes: 5,
            Key.longBreakMinutes: 15,
            Key.focusAutoClear: true,
            Key.focusShowTime: true,
            Key.focusSound: false,
            Key.diwaliDiyas: true,
            Key.diwaliRangoli: false,
        ])
        migrateLegacyDomain()
        migrateInteractionMode()
    }

    /// Preferences live in the bundle's domain, so changing the identifier in 1.2
    /// would otherwise look like a fresh install. Copy the old domain once.
    private func migrateLegacyDomain() {
        guard !defaults.bool(forKey: Key.migrated) else { return }
        defer { defaults.set(true, forKey: Key.migrated) }

        guard let old = UserDefaults(suiteName: Self.legacyIdentifier) else { return }
        let oldDomain = old.persistentDomain(forName: Self.legacyIdentifier) ?? [:]
        // Compare against what is actually stored, not what `object(forKey:)`
        // returns: registered defaults would make every key look already set.
        let stored = defaults.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]
        for (key, value) in oldDomain where key.hasPrefix("icefall.") && stored[key] == nil {
            defaults.set(value, forKey: key)
        }
    }

    /// 1.4 stored a single "interactive snow" switch. Carry it forward once: on
    /// becomes "Hold Option key" (the safer new default), off becomes "Off". A
    /// user who never touched it keeps the registered 1.5 default.
    private func migrateInteractionMode() {
        guard !defaults.bool(forKey: Key.interactionMigrated) else { return }
        defer { defaults.set(true, forKey: Key.interactionMigrated) }

        let domain = defaults.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]
        guard domain[Key.interactionMode] == nil else { return }
        guard let legacy = domain[Key.interactiveSnow] as? Bool else { return }
        let mode: InteractionMode = legacy ? .holdOption : .off
        defaults.set(mode.rawValue, forKey: Key.interactionMode)
    }

    private func notify() {
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    // MARK: - Menu settings

    var intensity: Int {
        get { min(4, max(0, defaults.integer(forKey: Key.intensity))) }
        set { defaults.set(min(4, max(0, newValue)), forKey: Key.intensity); notify() }
    }

    var aboveWindows: Bool {
        get { defaults.bool(forKey: Key.above) }
        set { defaults.set(newValue, forKey: Key.above); notify() }
    }

    var paused: Bool {
        get { defaults.bool(forKey: Key.paused) }
        set { defaults.set(newValue, forKey: Key.paused); notify() }
    }

    var pauseOnBattery: Bool {
        get { defaults.bool(forKey: Key.pauseOnBattery) }
        set { defaults.set(newValue, forKey: Key.pauseOnBattery); notify() }
    }

    var nightOnly: Bool {
        get { defaults.bool(forKey: Key.nightOnly) }
        set { defaults.set(newValue, forKey: Key.nightOnly); notify() }
    }

    var allDisplays: Bool {
        get { defaults.bool(forKey: Key.allDisplays) }
        set { defaults.set(newValue, forKey: Key.allDisplays); notify() }
    }

    var hiddenUntil: Date? {
        get {
            let stamp = defaults.double(forKey: Key.hiddenUntil)
            return stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
        }
        set {
            if let newValue {
                defaults.set(newValue.timeIntervalSince1970, forKey: Key.hiddenUntil)
            } else {
                defaults.removeObject(forKey: Key.hiddenUntil)
            }
            notify()
        }
    }

    // MARK: - Snow settings

    var windowSnow: Bool {
        get { defaults.bool(forKey: Key.windowSnow) }
        set { defaults.set(newValue, forKey: Key.windowSnow); notify() }
    }

    var slowMelt: Bool {
        get { defaults.bool(forKey: Key.slowMelt) }
        set { defaults.set(newValue, forKey: Key.slowMelt); notify() }
    }

    var wind: Double {
        get { min(1, max(0, defaults.double(forKey: Key.wind))) }
        set { defaults.set(min(1, max(0, newValue)), forKey: Key.wind); notify() }
    }

    var flakeSize: Double {
        get { min(Double(SnowConfig.maximumScale), max(Double(SnowConfig.minimumScale), defaults.double(forKey: Key.flakeSize))) }
        set {
            let clamped = min(Double(SnowConfig.maximumScale), max(Double(SnowConfig.minimumScale), newValue))
            defaults.set(clamped, forKey: Key.flakeSize)
            notify()
        }
    }

    var avoidEdges: Bool {
        get { defaults.bool(forKey: Key.avoidEdges) }
        set { defaults.set(newValue, forKey: Key.avoidEdges); notify() }
    }

    var pauseWhenIdle: Bool {
        get { defaults.bool(forKey: Key.pauseWhenIdle) }
        set { defaults.set(newValue, forKey: Key.pauseWhenIdle); notify() }
    }

    /// On by default, as asked: macOS starts Low Power Mode when the battery is
    /// low or the machine is hot, and drawing snow then is rude. Turning it off is
    /// one menu item, because a completely still desktop looks like a bug.
    var pauseInLowPower: Bool {
        get { defaults.bool(forKey: Key.pauseInLowPower) }
        set { defaults.set(newValue, forKey: Key.pauseInLowPower); notify() }
    }

    var engine: SnowEngineChoice {
        get {
            let raw = defaults.string(forKey: Key.engine) ?? ""
            return SnowEngineChoice(rawValue: raw) ?? .auto
        }
        set { defaults.set(newValue.rawValue, forKey: Key.engine); notify() }
    }

    /// Snow on the Dock and the bottom of the display. Off by default.
    var dockSnow: Bool {
        get { defaults.bool(forKey: Key.dockSnow) }
        set { defaults.set(newValue, forKey: Key.dockSnow); notify() }
    }

    /// Fraction of the screen width the Dock occupies (0.1…1).
    var dockWidth: Double {
        get { min(1, max(0.1, defaults.double(forKey: Key.dockWidth))) }
        set { defaults.set(min(1, max(0.1, newValue)), forKey: Key.dockWidth); notify() }
    }

    /// Points added to the detected Dock top edge (-30…30), for calibration.
    var dockTopAdjustment: Double {
        get { min(30, max(-30, defaults.double(forKey: Key.dockTopAdjustment))) }
        set { defaults.set(min(30, max(-30, newValue)), forKey: Key.dockTopAdjustment); notify() }
    }

    /// Diagnostic overlay: a green line where the Dock top is believed to be.
    var showDockEdge: Bool {
        get { defaults.bool(forKey: Key.showDockEdge) }
        set { defaults.set(newValue, forKey: Key.showDockEdge); notify() }
    }

    /// Run the cleaner on a timer when there is snow to clear.
    var automaticCleaner: Bool {
        get { defaults.bool(forKey: Key.automaticCleaner) }
        set { defaults.set(newValue, forKey: Key.automaticCleaner); notify() }
    }

    /// Seconds between automatic runs (45…300).
    var cleanerInterval: Double {
        get { min(300, max(45, defaults.double(forKey: Key.cleanerInterval))) }
        set { defaults.set(min(300, max(45, newValue)), forKey: Key.cleanerInterval); notify() }
    }

    /// When snowballs, brushing and object dragging are allowed.
    var interactionMode: InteractionMode {
        get {
            let raw = defaults.string(forKey: Key.interactionMode) ?? ""
            return InteractionMode(rawValue: raw) ?? .holdOption
        }
        set { defaults.set(newValue.rawValue, forKey: Key.interactionMode); notify() }
    }

    /// Compatibility façade for the 1.4 name: true unless the mode is Off.
    var interactiveSnow: Bool {
        get { interactionMode != .off }
        set { interactionMode = newValue ? .holdOption : .off }
    }

    /// Respect macOS's Reduce Motion setting while it is on.
    var followReduceMotion: Bool {
        get { defaults.bool(forKey: Key.followReduceMotion) }
        set { defaults.set(newValue, forKey: Key.followReduceMotion); notify() }
    }

    // MARK: - Focus Snow

    var focusMinutes: Int {
        get { min(180, max(1, defaults.integer(forKey: Key.focusMinutes))) }
        set { defaults.set(min(180, max(1, newValue)), forKey: Key.focusMinutes); notify() }
    }

    var shortBreakMinutes: Int {
        get { min(60, max(1, defaults.integer(forKey: Key.shortBreakMinutes))) }
        set { defaults.set(min(60, max(1, newValue)), forKey: Key.shortBreakMinutes); notify() }
    }

    var longBreakMinutes: Int {
        get { min(120, max(1, defaults.integer(forKey: Key.longBreakMinutes))) }
        set { defaults.set(min(120, max(1, newValue)), forKey: Key.longBreakMinutes); notify() }
    }

    /// Run the cleaner when a focus session turns into a break.
    var focusAutoClear: Bool {
        get { defaults.bool(forKey: Key.focusAutoClear) }
        set { defaults.set(newValue, forKey: Key.focusAutoClear); notify() }
    }

    /// Show the remaining minutes in the menu bar while a session exists.
    var focusShowTime: Bool {
        get { defaults.bool(forKey: Key.focusShowTime) }
        set { defaults.set(newValue, forKey: Key.focusShowTime); notify() }
    }

    /// Optional system sound when a session or break ends. Off by default.
    var focusSound: Bool {
        get { defaults.bool(forKey: Key.focusSound) }
        set { defaults.set(newValue, forKey: Key.focusSound); notify() }
    }

    /// Clay lamps on visible window edges while Diwali is selected.
    var diwaliDiyas: Bool {
        get { defaults.bool(forKey: Key.diwaliDiyas) }
        set { defaults.set(newValue, forKey: Key.diwaliDiyas); notify() }
    }

    /// A petal band at the bottom of the screen or the Dock top.
    var diwaliRangoli: Bool {
        get { defaults.bool(forKey: Key.diwaliRangoli) }
        set { defaults.set(newValue, forKey: Key.diwaliRangoli); notify() }
    }

    /// Coloured lights along window edges. Off by default.
    var christmasLights: Bool {
        get { defaults.bool(forKey: Key.christmasLights) }
        set { defaults.set(newValue, forKey: Key.christmasLights); notify() }
    }

    /// Show Icefall in the Dock and the app switcher. Off by default.
    var showDockIcon: Bool {
        get { defaults.bool(forKey: Key.showDockIcon) }
        set { defaults.set(newValue, forKey: Key.showDockIcon); notify() }
    }

    /// Set once, so the first launch can open Settings.
    var hasLaunchedBefore: Bool {
        get { defaults.bool(forKey: Key.hasLaunchedBefore) }
        set { defaults.set(newValue, forKey: Key.hasLaunchedBefore) }
    }

    /// What falls. Anything unreadable (a future build's weather, a hand-edited
    /// preference) falls back to snow rather than drawing nothing.
    var weather: Weather {
        get {
            let raw = defaults.string(forKey: Key.weather) ?? ""
            return Weather(rawValue: raw) ?? .snow
        }
        set { defaults.set(newValue.rawValue, forKey: Key.weather); notify() }
    }

    // MARK: - Displays

    /// A stable key for a screen: the CoreGraphics display UUID when there is one,
    /// the localised name otherwise. Never the index, which changes on replug.
    static func identifier(for screen: NSScreen) -> String {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        if let number,
           let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue(),
           let string = CFUUIDCreateString(nil, uuid) as String? {
            return string
        }
        return screen.localizedName
    }

    /// Per-display choice; empty means "every display", matching the old menu.
    func isEnabled(_ screen: NSScreen) -> Bool {
        let map = defaults.dictionary(forKey: Key.displays) as? [String: Bool] ?? [:]
        return map[Self.identifier(for: screen)] ?? true
    }

    func setEnabled(_ enabled: Bool, for screen: NSScreen) {
        var map = defaults.dictionary(forKey: Key.displays) as? [String: Bool] ?? [:]
        map[Self.identifier(for: screen)] = enabled
        defaults.set(map, forKey: Key.displays)
        notify()
    }

    func forgetDisplays() {
        defaults.removeObject(forKey: Key.displays)
        notify()
    }

    // MARK: - Derived

    func snowConfig(
        reducedMotion: Bool,
        energySaver: Bool = false,
        focusScale: CGFloat = 1,
        pileBoost: CGFloat = 0
    ) -> SnowConfig {
        SnowConfig(
            intensity: intensity,
            wind: CGFloat(wind),
            flakeScale: CGFloat(flakeSize),
            weather: weather,
            windowSnow: windowSnow,
            slowMelt: slowMelt,
            reducedMotion: reducedMotion,
            engine: engine,
            dockSnow: dockSnow,
            dockWidth: CGFloat(dockWidth),
            dockTopAdjustment: CGFloat(dockTopAdjustment),
            showDockEdge: showDockEdge,
            automaticCleaner: automaticCleaner,
            cleanerInterval: CGFloat(cleanerInterval),
            interactiveSnow: interactiveSnow,
            interactionMode: interactionMode,
            focusScale: focusScale,
            pileBoost: pileBoost,
            diwaliDiyas: diwaliDiyas,
            diwaliRangoli: diwaliRangoli,
            christmasLights: christmasLights,
            energySaver: energySaver
        )
    }

    /// Removes every trace: both preference domains and the display map.
    func reset() {
        defaults.removePersistentDomain(forName: Bundle.main.bundleIdentifier ?? "")
        UserDefaults(suiteName: Self.legacyIdentifier)?.removePersistentDomain(forName: Self.legacyIdentifier)
    }
}
