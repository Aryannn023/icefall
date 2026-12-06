import CoreGraphics

/// The shapes a falling particle can take. `depth` decides whether a particle
/// belongs to the soft, slow back layer or the sharp front one; snow uses the three
/// crystal shapes, every other weather draws one shape per particle.
enum ParticleShape: Int, CaseIterable {
    case speck
    case flake
    case shard
    case streak
    case stone
    case note
    case ball
    case puff
    case bolt
    case flame
    case smoke
    case spark
    case petal

    /// The three shapes that make up falling snow.
    var isCrystal: Bool {
        self == .speck || self == .flake || self == .shard
    }
}

/// One particle. Deliberately a plain value type: the simulation owns an array of
/// these and both renderers read it, so nothing here touches AppKit or Metal.
struct SnowParticle {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var size: CGFloat = 1
    var speed: CGFloat = 30
    var sway: CGFloat = 6
    var phase: CGFloat = 0
    var swaySpeed: CGFloat = 1
    var rotation: CGFloat = 0
    var spin: CGFloat = 0
    var alpha: CGFloat = 1
    var shape: ParticleShape = .speck
    /// 0 is far away (small, slow, soft), 1 is close to the viewer.
    var depth: CGFloat = 0.5

    var isBackLayer: Bool { depth < 0.34 }
}

/// Which engine draws the falling particles.
enum SnowEngineChoice: String {
    case auto
    case metal
    case cpu
}

/// When the pointer may gather, brush or drag snow. The default requires the
/// Option key, so clicking and dragging a window title bar never disturbs the snow.
enum InteractionMode: String, CaseIterable {
    case holdOption
    case always
    case off

    var title: String {
        switch self {
        case .holdOption: return "Hold Option key"
        case .always: return "Always on"
        case .off: return "Off"
        }
    }

    /// Short form for the menu bar.
    var shortTitle: String {
        switch self {
        case .holdOption: return "Hold Option"
        case .always: return "Always on"
        case .off: return "Off"
        }
    }
}

/// Everything the view needs to run, gathered in one value so a settings change
/// is a single assignment instead of a dozen setters.
struct SnowConfig {
    var intensity: Int = 1
    /// 0…1, scales the drifting wind. 0.5 is the original look.
    var wind: CGFloat = 0.5
    /// 0.6…1.6, multiplies particle size.
    var flakeScale: CGFloat = 1
    var weather: Weather = .snow
    var windowSnow: Bool = false
    var slowMelt: Bool = false
    var reducedMotion: Bool = false
    var engine: SnowEngineChoice = .auto

    // 1.4 — snow on the Dock and the bottom of the display.
    var dockSnow: Bool = false
    /// Fraction of the screen width the Dock occupies, after calibration.
    var dockWidth: CGFloat = 1
    /// Points added to the detected Dock top edge, for calibration.
    var dockTopAdjustment: CGFloat = 0
    /// Draw a thin green line where the app believes the Dock's top edge is.
    var showDockEdge: Bool = false

    // 1.4 — the cleaner vehicle.
    var automaticCleaner: Bool = false
    /// Seconds between automatic cleaner runs when there is snow to clear.
    var cleanerInterval: CGFloat = 90

    // 1.4 — snowballs and snowmen.
    var interactiveSnow: Bool = true

    // 1.5 — when the pointer may interact.
    var interactionMode: InteractionMode = .holdOption

    // 1.5 — Focus Snow: amount multiplier and pile-cap boost.
    var focusScale: CGFloat = 1
    var pileBoost: CGFloat = 0

    // 1.5 — Diwali decorations.
    /// Clay lamps along visible window top edges while the Diwali weather runs.
    var diwaliDiyas: Bool = true
    /// A geometric petal band along the bottom of the screen or the Dock top.
    var diwaliRangoli: Bool = false

    // 1.4 — Christmas extras and energy saving.
    var christmasLights: Bool = false
    /// Low Power Mode while not pausing: fewer crystals, still 30 fps.
    var energySaver: Bool = false

    static let minimumScale: CGFloat = 0.6
    static let maximumScale: CGFloat = 1.6

    var clampedIntensity: Int { min(4, max(0, intensity)) }
    var clampedWind: CGFloat { min(1, max(0, wind)) }
    var clampedScale: CGFloat {
        min(SnowConfig.maximumScale, max(SnowConfig.minimumScale, flakeScale))
    }
    var clampedCleanerInterval: CGFloat {
        min(300, max(45, cleanerInterval))
    }
}
