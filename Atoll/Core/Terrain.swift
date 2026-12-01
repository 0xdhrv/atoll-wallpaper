import CoreGraphics
import Foundation

// MARK: - Params

/// One rounded rect in the field. Pixels, screen-local, y down.
public struct TerrainShape: Hashable, Sendable {
    public var center: CGPoint
    public var halfSize: CGSize
    /// Growth, 0 (no land) to 1 (full island).
    public var t: Double

    public init(center: CGPoint, halfSize: CGSize, t: Double) {
        self.center = center
        self.halfSize = halfSize
        self.t = t
    }

    public init(rect: CGRect, t: Double = 1) {
        self.init(center: CGPoint(x: rect.midX, y: rect.midY), halfSize: CGSize(width: rect.width / 2, height: rect.height / 2), t: t)
    }
}

public struct TerrainParams: Hashable, Sendable {
    public var generator: GeneratorKind
    /// Distance from icons to the coast, in points, after clamping.
    public var distance: Double
    /// Coast noise amplitude in points.
    public var windingAmplitude: Double
    public var seed: UInt32
    /// Smooth-union radius in points.
    public var smoothingK: Double
    /// Corner radius of each icon rect in points.
    public var cornerRadius: Double
    /// Pixels per point on this display.
    public var scale: Double
    /// Clutter tide: extra shallows width in points.
    public var shallowsExtra: Double
    public var bands: ThemeBands
    /// Pixel-art cell in points, 0 when smooth.
    public var pixelCell: Double = 0

    public static let smoothing: Double = 24
    public static let corner: Double = 12
    /// A label must sit this far inside the plate band.
    public static let plateMargin: Double = 12
}

/// Smallest distance that still keeps a dry plate under every label rect plus
/// 12 pt, whatever the sliders say. Accounts for the band (12), the margin
/// (12), the rounded corner (0.42 × r), the coast noise, pixel-art snapping
/// (half a cell's diagonal) and 3 pt of bake error.
public func minimumDistance(amplitude: Double, bands: ThemeBands = .standard, pixelCell: Double = 0) -> Double {
    let root2 = 2.0.squareRoot()
    return -bands.plate + TerrainParams.plateMargin + (root2 - 1) * TerrainParams.corner + amplitude
        + pixelCell * root2 / 2 + 3
}

/// Clutter tide (FR-20): the shallows widen as the desktop fills.
public func clutterTide(itemCount: Int) -> Double {
    switch itemCount {
    case ...10: return 0
    case ...30: return 20
    default: return 40
    }
}

public func terrainSeed(themeID: String, displayUUID: UUID) -> UInt32 {
    var h = StableHasher()
    h.combine(themeID)
    h.combine(displayUUID.uuidString)
    return UInt32(truncatingIfNeeded: h.value ^ (h.value >> 32))
}

public func terrainParams(theme: ThemeDefinition, settings: ThemeSettings, screen: ScreenGeometry, itemCount: Int) -> TerrainParams {
    let requested: Double
    let amplitude: Double
    switch theme.generator {
    case .shore:
        requested = settings.distance
        amplitude = settings.winding * 0.24
    case .clearing:
        requested = settings.distance
        amplitude = 14
    case .canopy:
        requested = settings.cloudSize
        amplitude = 8
    }
    return TerrainParams(
        generator: theme.generator,
        distance: max(requested, minimumDistance(amplitude: amplitude, bands: theme.bands, pixelCell: settings.pixelCell)),
        windingAmplitude: amplitude,
        seed: terrainSeed(themeID: theme.id, displayUUID: screen.displayUUID),
        smoothingK: TerrainParams.smoothing,
        cornerRadius: TerrainParams.corner,
        scale: Double(screen.scale),
        shallowsExtra: clutterTide(itemCount: itemCount),
        bands: theme.bands,
        pixelCell: settings.pixelCell
    )
}

// MARK: - CPU field (mirrors Shaders/Terrain.metal)

@inlinable
public func smoothMin(_ a: Double, _ b: Double, _ k: Double) -> Double {
    guard k > 0 else { return min(a, b) }
    let h = max(k - abs(a - b), 0) / k
    return min(a, b) - h * h * k * 0.25
}

/// Signed distance to a rounded box (half-size `h`, radius `r`) centred at the origin.
@inlinable
public func sdRoundBox(_ p: CGPoint, _ h: CGSize, _ r: Double) -> Double {
    let r = min(r, Double(min(h.width, h.height)))
    let qx = abs(Double(p.x)) - Double(h.width) + r
    let qy = abs(Double(p.y)) - Double(h.height) + r
    let outside = hypot(max(qx, 0), max(qy, 0))
    return outside + min(max(qx, qy), 0) - r
}

/// Field value at pixel `p`, in points, before coast noise. Negative is land.
public func fieldValue(at p: CGPoint, shapes: [TerrainShape], params: TerrainParams) -> Double {
    let scale = params.scale
    var d = 1e9
    for s in shapes {
        let local = CGPoint(x: p.x - s.center.x, y: p.y - s.center.y)
        let h = CGSize(width: s.halfSize.width * s.t, height: s.halfSize.height * s.t)
        let box = sdRoundBox(local, h, params.cornerRadius * scale * s.t) / scale
        let di = box - params.distance * s.t + (1 - s.t) * (params.windingAmplitude + 8)
        d = smoothMin(d, di, params.smoothingK)
    }
    return d
}

/// Distance in points from `p` (pixels) to the nearest rect edge; 0 inside.
public func distanceToRects(_ p: CGPoint, rects: [CGRect], scale: Double) -> Double {
    var best = Double.infinity
    for r in rects {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX)
        let dy = max(r.minY - p.y, 0, p.y - r.maxY)
        best = min(best, hypot(Double(dx), Double(dy)) / scale)
    }
    return best
}

// MARK: - Islands

/// Groups rects that share an island, approximating the coast with a fixed
/// join distance (twice the coast distance). Indices into `rects`.
public func islandGroups(rects: [CGRect], joinDistance: Double) -> [[Int]] {
    var parent = Array(rects.indices)
    func find(_ i: Int) -> Int {
        var i = i
        while parent[i] != i {
            parent[i] = parent[parent[i]]
            i = parent[i]
        }
        return i
    }
    for i in rects.indices {
        for j in rects.indices where j > i {
            let a = rects[i], b = rects[j]
            let dx = max(a.minX - b.maxX, 0, b.minX - a.maxX)
            let dy = max(a.minY - b.maxY, 0, b.minY - a.maxY)
            if hypot(Double(dx), Double(dy)) < joinDistance {
                parent[find(i)] = find(j)
            }
        }
    }
    var groups: [Int: [Int]] = [:]
    for i in rects.indices { groups[find(i), default: []].append(i) }
    return groups.values.map { $0.sorted() }.sorted { $0[0] < $1[0] }
}

/// FR-19: an island is named only when it holds exactly one folder.
public func islandName(items: [DesktopItem]) -> String? {
    let folders = items.filter { $0.kind == .folder }
    return folders.count == 1 ? folders[0].displayName : nil
}

// MARK: - Random

/// Deterministic generator (SplitMix64) so visitors and noise never depend on launch.
public struct SplitMix64: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) { state = seed }

    public mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return z ^ (z >> 31)
    }
}
