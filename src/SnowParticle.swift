import CoreGraphics

/// The three shapes an ice crystal can take. `depth` decides whether a crystal
/// belongs to the soft, slow back layer or the sharp front one.
enum SnowKind {
    case speck
    case flake
    case shard
}

/// One crystal. Deliberately a plain value type: the simulation owns an array of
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
    var kind: SnowKind = .speck
    /// 0 is far away (small, slow, soft), 1 is close to the viewer.
    var depth: CGFloat = 0.5

    var isBackLayer: Bool { depth < 0.34 }
}

/// Which engine draws the falling crystals.
enum SnowEngineChoice: String {
    case auto
    case metal
    case cpu
}

/// Everything the view needs to run, gathered in one value so a settings change
/// is a single assignment instead of a dozen setters.
struct SnowConfig {
    var intensity: Int = 1
    /// 0…1, scales the drifting wind. 0.5 is the original look.
    var wind: CGFloat = 0.5
    /// 0.6…1.6, multiplies crystal size.
    var flakeScale: CGFloat = 1
    var windowSnow: Bool = false
    var slowMelt: Bool = false
    var reducedMotion: Bool = false
    var engine: SnowEngineChoice = .auto

    static let minimumScale: CGFloat = 0.6
    static let maximumScale: CGFloat = 1.6

    var clampedIntensity: Int { min(2, max(0, intensity)) }
    var clampedWind: CGFloat { min(1, max(0, wind)) }
    var clampedScale: CGFloat {
        min(SnowConfig.maximumScale, max(SnowConfig.minimumScale, flakeScale))
    }
}
