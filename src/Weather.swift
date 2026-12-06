import Foundation

/// What falls over the desktop. Snow is Icefall's own crystal simulation; the other
/// weathers reuse the same particle model with their own shapes and motion.
enum Weather: String, CaseIterable {
    case snow
    case rain
    case hail
    case cloudy
    case money
    case snowballs
    case diwali

    /// Menu and settings title. Kept short enough for a menu column.
    var title: String {
        switch self {
        case .snow: return "Snow"
        case .rain: return "Rain"
        case .hail: return "Hail with lightning"
        case .cloudy: return "Cloudy"
        case .money: return "Money"
        case .snowballs: return "Snowballs"
        case .diwali: return "Diwali"
        }
    }

    /// SF Symbol that pictures this weather, for the settings slider's icon.
    var symbolName: String {
        switch self {
        case .snow: return "snowflake"
        case .rain: return "cloud.rain"
        case .hail: return "cloud.bolt"
        case .cloudy: return "cloud"
        case .money: return "dollarsign.circle"
        case .snowballs: return "snowflake.circle"
        case .diwali: return "sparkles"
        }
    }
}
