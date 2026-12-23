import AppKit
import DevStorageCore
import SwiftUI

/// Colours and type from the design. The design is drawn for daylight; the second value of each
/// pair is the same scene at night.
enum Theme {
    static let ink = pair(0x14202E, 0xEDF4FB)
    static let body = pair(0x34455A, 0xBFCEDD)
    static let muted = pair(0x4B5D72, 0x9FB2C6)
    static let hairline = pair(0x14202E, 0xFFFFFF).opacity(0.10)
    static let groove = pair(0x14202E, 0x02070D).opacity(0.16)
    /// The dark pill behind whatever is current, and the main buttons.
    static let primary = pair(0x14202E, 0x2F73B8)
    static let accent = pair(0x3478BE, 0x4C95DC)
    static let code = pair(0x14202E, 0x08111B)
    static let ghost = pair(0x14202E, 0xFFFFFF).opacity(0.35)

    static let sky = [pair(0xFAFBFD, 0x0B131D), pair(0xF1F5F8, 0x101C2A), pair(0xE6EDF3, 0x18293C)]
    static let lagoon = [pair(0xF8FAFC, 0x0C141E), pair(0xEBF0F5, 0x111D2B), pair(0xD9E3EC, 0x17283A)]
    static let sun = pair(0xFFFFFF, 0x24384F)
    static let waterLine = nsPair(0xCBDDEB, 0x1E3B57)
    static let waterFar = nsPair(0xE3EDF5, 0x1A2F45)
    static let sea = [pair(0xCBDDEB, 0x1E3B57), pair(0xB3CBDF, 0x19324B), pair(0x9DB9D1, 0x132740), pair(0x8CABC6, 0x0D1D30)]
    static let drifts = [nsPair(0xD3E2F0, 0x182C42), nsPair(0xFBFCFE, 0x1B3048), nsPair(0xC7D8E7, 0x15344F)]

    /// Water inside orbs and cards.
    static let blueWater = nsPair(0x93C2EF, 0x2F6FB0)
    static let clearWater = nsPair(0xDDE6EE, 0x4A6078)
    static let tube = [Color(hex: 0xD6E8FA), Color(hex: 0x7CB2E8), Color(hex: 0x4D8CCB)]
    static let greyTube = [Color(hex: 0xDCE5EE), Color(hex: 0x9DB0C3), Color(hex: 0x73879C)]

    /// Wide and heavy, for titles and numbers.
    static func display(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight).width(.expanded)
    }

    static func pair(_ light: UInt32, _ dark: UInt32) -> Color { Color(nsColor: nsPair(light, dark)) }

    static func nsPair(_ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light)
        }
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
}

extension Safety {
    /// The small dot next to a name.
    var dot: Color {
        switch self {
        case .rebuilds: Color(hex: 0x7CB2E8)
        case .leftover: Color(hex: 0xF0B39F)
        case .yours: Color.white
        }
    }
    /// The colour inside a glass bubble, from its lit middle to its edge. Painted rather than set as
    /// a glass tint, because macOS drops tints while a window is in the background.
    var body: [Color] {
        switch self {
        case .rebuilds: [Theme.pair(0xBAD9F6, 0x4D90D0).opacity(0.92), Theme.pair(0x7CB2E8, 0x2C6AAB).opacity(0.86), Theme.pair(0xA9CDF1, 0x3F82C4).opacity(0.90)]
        case .leftover: [Theme.pair(0xFAE0D7, 0xB06A51).opacity(0.94), Theme.pair(0xF2BEAC, 0x8E4B36).opacity(0.90), Theme.pair(0xF8D9CE, 0xA65F47).opacity(0.92)]
        case .yours: [Theme.pair(0xFFFFFF, 0x54697F).opacity(0.62), Theme.pair(0xEEF3F8, 0x36495D).opacity(0.46), Theme.pair(0xFFFFFF, 0x5E748B).opacity(0.70)]
        }
    }
    var water: NSColor { self == .rebuilds ? Theme.blueWater : Theme.clearWater }
    var tube: [Color] { self == .rebuilds ? Theme.tube : Theme.greyTube }
}

enum Format {
    static let binaryUnitsKey = "useBinaryUnits"

    static func size(_ bytes: Int64) -> String {
        let binary = UserDefaults.standard.bool(forKey: binaryUnitsKey)
        let step = binary ? 1024.0 : 1000.0
        let units = binary ? ["bytes", "KiB", "MiB", "GiB", "TiB"] : ["bytes", "KB", "MB", "GB", "TB"]
        var value = Double(bytes), index = 0
        while abs(value) >= step, index < units.count - 1 { value /= step; index += 1 }
        let digits = index >= 3 ? 1 : 0
        return value.formatted(.number.precision(.fractionLength(digits))) + " " + units[index]
    }

    /// The number and its unit, for places that set them in different sizes.
    static func parts(_ bytes: Int64) -> (number: String, unit: String) {
        let pieces = size(bytes).split(separator: " ", maxSplits: 1)
        return (String(pieces[0]), String(pieces.last ?? ""))
    }

    /// Whole days, so "Today" and "Yesterday" read the way people use them.
    static func age(_ date: Date?) -> String {
        guard let date else { return "Unknown" }
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: .now)).day ?? 0
        switch days {
        case ..<1: return "Today"
        case 1: return "Yesterday"
        case ..<14: return "\(days) days ago"
        case ..<60: return "\(days / 7) weeks ago"
        case ..<365: return "\(days / 30) months ago"
        default: return days < 730 ? "1 year ago" : "\(days / 365) years ago"
        }
    }

    static func path(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }

    static func count(_ number: Int, _ singular: String, _ plural: String? = nil) -> String {
        "\(number.formatted()) \(number == 1 ? singular : plural ?? singular + "s")"
    }
}
