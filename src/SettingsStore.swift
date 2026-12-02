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
    }

    /// The bundle identifier the app shipped with before 1.2.
    private static let legacyIdentifier = "local.icefall.app"

    private let defaults = UserDefaults.standard

    private init() {
        defaults.register(defaults: [
            Key.intensity: 1,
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
        ])
        migrateLegacyDomain()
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

    private func notify() {
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    // MARK: - Menu settings

    var intensity: Int {
        get { min(2, max(0, defaults.integer(forKey: Key.intensity))) }
        set { defaults.set(min(2, max(0, newValue)), forKey: Key.intensity); notify() }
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

    func snowConfig(reducedMotion: Bool) -> SnowConfig {
        SnowConfig(
            intensity: intensity,
            wind: CGFloat(wind),
            flakeScale: CGFloat(flakeSize),
            windowSnow: windowSnow,
            slowMelt: slowMelt,
            reducedMotion: reducedMotion,
            engine: engine
        )
    }

    /// Removes every trace: both preference domains and the display map.
    func reset() {
        defaults.removePersistentDomain(forName: Bundle.main.bundleIdentifier ?? "")
        UserDefaults(suiteName: Self.legacyIdentifier)?.removePersistentDomain(forName: Self.legacyIdentifier)
    }
}
