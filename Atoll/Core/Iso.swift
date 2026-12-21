import CoreGraphics
import Foundation

// Isometric view, ported from web/src/lib/atoll/iso.ts. The ground is a world
// plane seen at the classic 2:1 angle: world (x, y) lands on screen at
// (x - y, (x + y) / 2), and something h points tall rises h points up the
// screen. Icons stay where Finder put them, so each island's footprint is
// built in world space under its icon, pushed down the screen by the cliff
// height so the island's top lands under the icon. World space is in points.

@inlinable public func isoToWorld(_ p: CGPoint) -> CGPoint { CGPoint(x: p.y + p.x / 2, y: p.y - p.x / 2) }
@inlinable public func isoToScreen(_ w: CGPoint) -> CGPoint { CGPoint(x: w.x - w.y, y: (w.x + w.y) / 2) }

/// World tile edge, points: four pixel-art cells, or 16 pt when smooth.
public func isoTile(cell: Double) -> Double { cell > 0 ? cell * 4 : 16 }

/// Heights snapped to whole pixel-art cells. Mirrors qh() in the shader.
public func isoSnapHeight(_ v: Double, cell: Double) -> Double {
    cell > 0.5 ? max(cell, (v / cell + 0.5).rounded(.down) * cell) : v
}

public struct IsoHeights: Hashable, Sendable {
    /// Island, cloud or treetop height.
    public var top: Double
    /// Beach step on the shore.
    public var beach: Double
    /// Cloud thickness.
    public var slab: Double
    /// The highest point anything reaches; free clouds float above the rest.
    public var maxH: Double
}

public func isoHeights(height: Double, cell: Double, generator: GeneratorKind) -> IsoHeights {
    let top = isoSnapHeight(height, cell: cell)
    let unit = max(cell, 2)
    let slab = isoSnapHeight(max(height * 0.4, 2 * unit), cell: cell)
    return IsoHeights(
        top: top,
        beach: isoSnapHeight(height * 0.4, cell: cell),
        slab: slab,
        maxH: generator == .canopy ? top + slab + 5 * unit : top
    )
}

/// A screen shape (pixels) as a world square in points. Islands and clouds
/// hold the whole rect once their top is raised by `top` points. A clearing
/// sits on the ground, but trees in front of it rise `top` points up the
/// screen, so its square also holds the rect pushed that far down.
public func isoShape(_ s: TerrainShape, scale: Double, top: Double, generator: GeneratorKind) -> TerrainShape {
    let raised = generator != .clearing
    let c = isoToWorld(CGPoint(x: s.center.x / scale, y: s.center.y / scale + (raised ? top : top / 2)))
    let half = Double(s.halfSize.height + s.halfSize.width / 2) / scale + (raised ? 0 : top / 2)
    return TerrainShape(center: c, halfSize: CGSize(width: half, height: half), t: s.t)
}

/// World-space params: one unit per point, and tile snapping moves a coast up
/// to half a tile diagonal, so labels need that much more room to stay dry.
public func isoParams(_ params: TerrainParams, tile: Double) -> TerrainParams {
    var p = params
    p.scale = 1
    let floor = minimumDistance(amplitude: params.windingAmplitude, bands: params.bands, pixelCell: params.pixelCell)
        + tile * 0.5.squareRoot()
    p.distance = max(params.distance, floor)
    return p
}

/// Coast distance in points for a screen point given in pixels.
public func isoGround(_ p: CGPoint, scale: Double, world: [TerrainShape], params: TerrainParams) -> Double {
    fieldValue(at: isoToWorld(CGPoint(x: p.x / scale, y: p.y / scale)), shapes: world, params: params)
}

/// What a screen point (pixels) sits on: negative on an island top (distance
/// inside its coast), otherwise the distance to the nearest cliff, footprint
/// swept up the screen by the cliff height. Visitors and scenery use it to
/// stay clear. In a clearing everything walks on the ground.
public func isoSurface(_ p: CGPoint, scale: Double, world: [TerrainShape], params: TerrainParams,
                       top: Double, generator: GeneratorKind) -> Double {
    if generator == .clearing { return isoGround(p, scale: scale, world: world, params: params) }
    let rise = top * scale
    let onTop = isoGround(CGPoint(x: p.x, y: p.y + rise), scale: scale, world: world, params: params)
    if onTop <= 0 { return onTop }
    var d = onTop
    for k in [0, 0.25, 0.5, 0.75] {
        d = min(d, isoGround(CGPoint(x: p.x, y: p.y + rise * k), scale: scale, world: world, params: params))
    }
    return d
}

/// A screen heading as the matching heading on the world plane.
public func isoWorldHeading(_ screenHeading: Double) -> Double {
    let w = isoToWorld(CGPoint(x: cos(screenHeading), y: sin(screenHeading)))
    return atan2(Double(w.y), Double(w.x))
}

/// Integer cell hash; the same bits as hash21() in the shader.
public func isoHash21(_ x: Double, _ y: Double) -> Double {
    let ix = UInt32(bitPattern: Int32(truncatingIfNeeded: Int(x.rounded(.down))))
    let iy = UInt32(bitPattern: Int32(truncatingIfNeeded: Int(y.rounded(.down))))
    var h = (ix &* 1_597_334_677) ^ (iy &* 3_812_015_801)
    h = (h ^ (h >> 16)) &* 2_246_822_519
    h = (h ^ (h >> 13)) &* 3_266_489_917
    h ^= h >> 16
    return Double(h) / 4_294_967_296
}

/// Grid of world tiles the bake fills: tile size, origin and tiles per side.
public struct IsoGrid: Hashable, Sendable {
    public var tile: Double
    public var origin: CGPoint
    public var count: Int
    public var heights: IsoHeights
    public var cell: Double

    /// Covers every world point a screen of `size` points can show.
    public init(size: CGSize, cell: Double, height: Double, generator: GeneratorKind) {
        self.cell = cell
        tile = isoTile(cell: cell)
        heights = isoHeights(height: height, cell: cell, generator: generator)
        let margin = heights.maxH + 2 * tile
        let span = Double(size.height + size.width / 2) + 2 * margin
        count = Int((span / tile).rounded(.up))
        origin = CGPoint(x: -margin, y: -Double(size.width) / 2 - margin)
    }
}

/// Height of the trees or dunes under a ground point (pixels) outside a
/// clearing, so scenery and visitors out there stand on top. Mirrors spanOf()
/// in the shader, from the coast distance before noise.
public func isoClearingHeight(_ p: CGPoint, scale: Double, field: Double, grid: IsoGrid, dunes: Bool) -> Double {
    guard field > 0 else { return 0 }
    let w = isoToWorld(CGPoint(x: p.x / scale, y: p.y / scale))
    let cx = ((Double(w.x) - grid.origin.x) / grid.tile).rounded(.down)
    let cy = ((Double(w.y) - grid.origin.y) / grid.tile).rounded(.down)
    let top = grid.heights.top
    if dunes {
        let x = grid.origin.x + (cx + 0.5) * grid.tile
        let y = grid.origin.y + (cy + 0.5) * grid.tile
        let roll = 0.5 + 0.5 * sin(x / 41 + 1.3) * sin(y / 33 + 0.7)
        let ramp = min(1, max(0.35, field / (3 * grid.tile)))
        return isoSnapHeight(top * (0.45 + 0.55 * roll) * ramp, cell: grid.cell)
    }
    return isoSnapHeight(top * (isoHash21(cx + 57, cy + 3) > 0.5 ? 1 : 0.75), cell: grid.cell)
}

extension VisitorKind {
    /// Model height in points in the isometric view.
    public var isoHeight: Double {
        switch self {
        case .kayak: return 12
        case .kiteFlier: return 36
        case .duck: return 9
        case .birds: return 36
        case .sailboat: return 25
        case .petals, .leaves: return 24
        case .seal: return 8
        case .koi: return 2
        case .butterflies: return 14
        case .tumbleweed: return 11
        case .turtle: return 5
        case .cat: return 13
        }
    }

    /// Carried by the wind over the treetops rather than standing on them.
    public var floatsOverTrees: Bool { self == .leaves || self == .petals }
}

extension DecorationKind {
    /// Model height in points in the isometric view.
    public var isoHeight: Double {
        switch self {
        case .rock: return 9
        case .lilyPad: return 4
        case .iceberg: return 12
        case .coral: return 6
        case .flower: return 8
        case .cactus: return 18
        case .palm: return 22
        case .reed: return 13
        case .yarn: return 10
        case .pawPrints: return 1
        }
    }
}
