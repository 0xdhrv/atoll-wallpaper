import CoreGraphics
import Foundation

// MARK: - Colour

public struct RGB: Codable, Hashable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    public init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        r = Double((v >> 16) & 0xff) / 255
        g = Double((v >> 8) & 0xff) / 255
        b = Double(v & 0xff) / 255
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let s = try c.decode(String.self)
        guard let v = RGB(hex: s) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Bad hex colour \(s)")
        }
        self = v
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(hexString)
    }

    public var hexString: String {
        String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }

    /// WCAG 2 relative luminance.
    public var relativeLuminance: Double {
        func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    public static let white = RGB(r: 1, g: 1, b: 1)
}

/// WCAG 2 contrast ratio between two colours (1...21).
public func contrastRatio(_ a: RGB, _ b: RGB) -> Double {
    let la = a.relativeLuminance, lb = b.relativeLuminance
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
}

// MARK: - Theme definition

public enum GeneratorKind: String, Codable, Hashable, Sendable, CaseIterable {
    /// Land inside the field, water outside, foam on the coast.
    case shore
    /// Cloud puffs over each icon, ground outside, offset cloud shadow.
    case canopy
    /// Open ground inside, tree canopy outside, canopy edge shadow.
    case clearing
}

public enum VisitorKind: String, Codable, Hashable, Sendable, CaseIterable {
    case kayak, kiteFlier, duck, birds, sailboat, petals
    case seal, koi, butterflies, leaves, tumbleweed, turtle, cat
}

/// Still scenery placed in open space, never near a label.
public enum DecorationKind: String, Codable, Hashable, Sendable, CaseIterable {
    case rock, lilyPad, iceberg, coral, flower, cactus, palm, reed, yarn, pawPrints

    public enum Zone: Sendable {
        /// On land, inside the coast but away from every label.
        case land
        /// In shallow water near the coast.
        case shallows
        /// Open water or open ground.
        case open
    }

    public var zone: Zone {
        switch self {
        case .palm: return .land
        case .reed, .coral, .lilyPad: return .shallows
        case .rock, .iceberg, .flower, .cactus, .yarn, .pawPrints: return .open
        }
    }

    /// Half extent of the sprite, in points.
    public var size: Double {
        switch self {
        case .rock: return 10
        case .lilyPad: return 9
        case .iceberg: return 16
        case .coral: return 11
        case .flower: return 7
        case .cactus: return 11
        case .palm: return 16
        case .reed: return 9
        case .yarn: return 7
        case .pawPrints: return 10
        }
    }
}

public enum ThemeStyle: String, Codable, Hashable, Sendable, CaseIterable {
    case painted
    /// Hand-drawn: paper land, ink hatching in the water.
    case ink
    /// Clearing generator only: rippled sand dunes instead of tree crowns.
    case dunes
}

/// Generic palette slots; each generator reads them in its own way.
public struct ThemePalette: Codable, Hashable, Sendable {
    /// Under labels: dry sand, cloud body, clearing grass. Must reach 4.5:1 against white.
    public var plate: RGB
    /// Edge of the field: wet sand, cloud rim, clearing edge.
    public var edge: RGB
    /// Coast line: foam, cloud highlight, canopy edge shadow.
    public var line: RGB
    /// Just outside the field: shallows, near ground, canopy near the edge.
    public var near: RGB
    /// Open space: deep water, open ground, deep canopy.
    public var far: RGB
    /// Sparkles, mottling, blossoms.
    public var accent: RGB
    /// Cloud shadows, canopy shadow, ink.
    public var shadow: RGB

    public init(plate: RGB, edge: RGB, line: RGB, near: RGB, far: RGB, accent: RGB, shadow: RGB) {
        self.plate = plate
        self.edge = edge
        self.line = line
        self.near = near
        self.far = far
        self.accent = accent
        self.shadow = shadow
    }
}

/// Band edges in points of signed distance from the coast (negative inside).
public struct ThemeBands: Codable, Hashable, Sendable {
    /// s at or below this is the label plate (dry sand). Default −12.
    public var plate: Double
    /// Foam line width outside the coast. Default 8.
    public var line: Double
    /// Where the shallows end. Default 60.
    public var near: Double

    public init(plate: Double = -12, line: Double = 8, near: Double = 60) {
        self.plate = plate
        self.line = line
        self.near = near
    }

    /// Edges left out of a scene file take their defaults.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            plate: try c.decodeIfPresent(Double.self, forKey: .plate) ?? -12,
            line: try c.decodeIfPresent(Double.self, forKey: .line) ?? 8,
            near: try c.decodeIfPresent(Double.self, forKey: .near) ?? 60
        )
    }

    public static let standard = ThemeBands()
}

public struct ThemeDefinition: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var generator: GeneratorKind
    public var priority: String
    public var palette: ThemePalette
    public var dusk: ThemePalette?
    public var bands: ThemeBands
    public var visitor: VisitorKind?
    public var style: ThemeStyle
    public var decorations: [DecorationKind]

    public init(
        id: String, name: String, generator: GeneratorKind, priority: String = "P0",
        palette: ThemePalette, dusk: ThemePalette? = nil, bands: ThemeBands = .standard,
        visitor: VisitorKind? = nil, style: ThemeStyle = .painted, decorations: [DecorationKind] = []
    ) {
        self.id = id
        self.name = name
        self.generator = generator
        self.priority = priority
        self.palette = palette
        self.dusk = dusk
        self.bands = bands
        self.visitor = visitor
        self.style = style
        self.decorations = decorations
    }

    enum CodingKeys: String, CodingKey {
        case id, name, generator, priority, palette, dusk, bands, visitor, style, decorations
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        generator = try c.decode(GeneratorKind.self, forKey: .generator)
        priority = try c.decodeIfPresent(String.self, forKey: .priority) ?? "P0"
        palette = try c.decode(ThemePalette.self, forKey: .palette)
        dusk = try c.decodeIfPresent(ThemePalette.self, forKey: .dusk)
        bands = try c.decodeIfPresent(ThemeBands.self, forKey: .bands) ?? .standard
        visitor = try c.decodeIfPresent(VisitorKind.self, forKey: .visitor)
        style = try c.decodeIfPresent(ThemeStyle.self, forKey: .style) ?? .painted
        decorations = try c.decodeIfPresent([DecorationKind].self, forKey: .decorations) ?? []
    }

    public var hasDuskPalette: Bool { dusk != nil }

    /// The settings this theme's panel shows, in panel order.
    public var settingsSchema: [SettingKey] {
        var keys: [SettingKey] = [.brightness]
        if visitor != nil { keys.append(.visitors) }
        keys += [.pixelArt, .pixelSize, .height]
        switch generator {
        case .shore: keys += [.distance, .winding]
        case .clearing: keys += [.distance]
        case .canopy: keys += [.cloudSize, .cloudCover]
        }
        return keys
    }

    public var generatorTag: String {
        switch generator {
        case .shore: return "Shore"
        case .canopy: return "Canopy"
        case .clearing: return "Clearing"
        }
    }

    /// Minimum contrast of every plate colour against Finder's white label text.
    public var plateContrast: Double {
        var c = contrastRatio(palette.plate, .white)
        if let dusk { c = min(c, contrastRatio(dusk.plate, .white)) }
        return c
    }

    /// Themes below 4.5:1 are refused at load time.
    public var isLegible: Bool { plateContrast >= 4.5 }
}

/// Decodes theme files and drops any whose plate fails the contrast check.
public func loadThemes(_ files: [Data]) -> (themes: [ThemeDefinition], rejected: [String]) {
    var themes: [ThemeDefinition] = []
    var rejected: [String] = []
    let decoder = JSONDecoder()
    for data in files {
        guard let theme = try? decoder.decode(ThemeDefinition.self, from: data) else {
            rejected.append("<unreadable>")
            continue
        }
        if theme.isLegible { themes.append(theme) } else { rejected.append(theme.id) }
    }
    // The first file with an id wins, so a user's scene replaces a built-in one.
    var seen = Set<String>()
    themes = themes.filter { seen.insert($0.id).inserted }
    let order = ["P0": 0, "P1": 1, "P2": 2]
    themes.sort { (order[$0.priority] ?? 9, $0.name) < (order[$1.priority] ?? 9, $1.name) }
    return (themes, rejected)
}

// MARK: - Settings

public enum SettingKey: String, Codable, CaseIterable, Hashable, Sendable {
    case brightness, distance, winding, cloudSize, cloudCover, visitors, pixelArt, pixelSize, iso, height

    public var label: String {
        switch self {
        case .brightness: return "Wallpaper brightness"
        case .distance: return "Distance from icons"
        case .winding: return "Winding coast"
        case .cloudSize: return "Cloud size"
        case .cloudCover: return "Clouds over the meadow"
        case .visitors: return "Ambient visitors"
        case .pixelArt: return "Pixel art"
        case .pixelSize: return "Pixel size"
        case .iso: return "Isometric view"
        case .height: return "Height"
        }
    }

    public var section: String {
        switch self {
        case .brightness, .visitors: return "General"
        case .pixelArt, .pixelSize: return "Style"
        case .iso, .height: return "Isometric view"
        case .distance, .winding: return "Shoreline"
        case .cloudSize: return "Around icons"
        case .cloudCover: return "Clouds"
        }
    }

    public var helper: String {
        switch self {
        case .brightness: return "Dim the wallpaper to make filenames easier to read. 100% keeps the original colors."
        case .distance: return "How far the shoreline sits from your icons."
        case .winding: return "How much the shoreline twists and turns."
        case .cloudSize: return "How far the clouds around your icons spread out."
        case .cloudCover: return "How many clouds drift over the open meadow."
        case .visitors: return "Show the kayak, kite flier and other small visitors."
        case .pixelArt: return "Draw the landscape as pixel art, with dithered water and stepped motion."
        case .pixelSize: return "How big each pixel is."
        case .iso: return "Tilt the scene into 3D, with raised islands, clouds and trees, and modelled visitors."
        case .height: return "How tall islands, clouds and trees stand in the isometric view."
        }
    }

    public var range: ClosedRange<Double> {
        switch self {
        case .brightness: return 40...100
        case .distance, .cloudSize: return 32...160
        case .winding, .cloudCover: return 0...100
        case .visitors, .pixelArt: return 0...1
        case .pixelSize: return 2...8
        case .iso: return 0...1
        case .height: return 8...32
        }
    }

    public var step: Double? { self == .pixelSize || self == .height ? 1 : nil }

    public var isToggle: Bool { self == .visitors || self == .pixelArt || self == .iso }

    public func format(_ v: Double) -> String {
        switch self {
        case .brightness, .cloudCover: return "\(Int(v.rounded()))%"
        case .distance, .cloudSize, .pixelSize, .height: return "\(Int(v.rounded())) pt"
        case .winding: return "\(Int(v.rounded()))"
        case .visitors, .pixelArt, .iso: return v >= 0.5 ? "On" : "Off"
        }
    }
}

/// Slider values for one theme. Stored per theme id.
public struct ThemeSettings: Codable, Hashable, Sendable {
    /// Percent, 40–100.
    public var brightness: Double = 100
    /// Points, 32–160.
    public var distance: Double = 44
    /// 0–100.
    public var winding: Double = 22
    /// Points, 32–160.
    public var cloudSize: Double = 44
    /// Percent, 0–100.
    public var cloudCover: Double = 18
    public var visitors: Bool = true
    public var pixelArt: Bool = true
    /// Points per pixel-art pixel, 2–8.
    public var pixelSize: Double = 3
    /// Isometric view: raised tile islands and 3D visitors.
    public var iso: Bool = false
    /// Isometric island, cloud or tree height in points, 8–32.
    public var height: Double = 24

    public init() {}

    /// Keys missing from older saved settings take their defaults.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ThemeSettings()
        brightness = try c.decodeIfPresent(Double.self, forKey: .brightness) ?? d.brightness
        distance = try c.decodeIfPresent(Double.self, forKey: .distance) ?? d.distance
        winding = try c.decodeIfPresent(Double.self, forKey: .winding) ?? d.winding
        cloudSize = try c.decodeIfPresent(Double.self, forKey: .cloudSize) ?? d.cloudSize
        cloudCover = try c.decodeIfPresent(Double.self, forKey: .cloudCover) ?? d.cloudCover
        visitors = try c.decodeIfPresent(Bool.self, forKey: .visitors) ?? d.visitors
        pixelArt = try c.decodeIfPresent(Bool.self, forKey: .pixelArt) ?? d.pixelArt
        pixelSize = try c.decodeIfPresent(Double.self, forKey: .pixelSize) ?? d.pixelSize
        iso = try c.decodeIfPresent(Bool.self, forKey: .iso) ?? d.iso
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? d.height
    }

    public static let defaults = ThemeSettings()

    /// Pixel-art cell size in points, or 0 when drawing smooth.
    public var pixelCell: Double { pixelArt ? pixelSize.rounded() : 0 }

    public subscript(key: SettingKey) -> Double {
        get {
            switch key {
            case .brightness: return brightness
            case .distance: return distance
            case .winding: return winding
            case .cloudSize: return cloudSize
            case .cloudCover: return cloudCover
            case .visitors: return visitors ? 1 : 0
            case .pixelArt: return pixelArt ? 1 : 0
            case .pixelSize: return pixelSize
            case .iso: return iso ? 1 : 0
            case .height: return height
            }
        }
        set {
            let v = min(max(newValue, key.range.lowerBound), key.range.upperBound)
            switch key {
            case .brightness: brightness = v
            case .distance: distance = v
            case .winding: winding = v
            case .cloudSize: cloudSize = v
            case .cloudCover: cloudCover = v
            case .visitors: visitors = v >= 0.5
            case .pixelArt: pixelArt = v >= 0.5
            case .pixelSize: pixelSize = v.rounded()
            case .iso: iso = v >= 0.5
            case .height: height = v.rounded()
            }
        }
    }

    /// Reduce Motion turns visitors off by default.
    public static func defaults(reduceMotion: Bool) -> ThemeSettings {
        var s = ThemeSettings()
        s.visitors = !reduceMotion
        return s
    }
}
