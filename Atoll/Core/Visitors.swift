import CoreGraphics
import Foundation

/// A small ambient visitor (FR-12). Positions are screen-local pixels.
public struct Visitor: Hashable, Sendable {
    public var kind: VisitorKind
    public var position: CGPoint
    /// Radians, 0 = +x.
    public var heading: Double
    /// Animation phase (paddle strokes, wing beats), seconds.
    public var phase: Double
    /// Dropped in for a while rather than living in the scene.
    public var isGuest = false
    public var resting = false

    public init(kind: VisitorKind, position: CGPoint, heading: Double, phase: Double = 0) {
        self.kind = kind
        self.position = position
        self.heading = heading
        self.phase = phase
    }

    /// Points per second.
    public var speed: Double {
        switch kind {
        case .kayak: return 18
        case .kiteFlier: return 12
        case .duck: return 10
        case .birds: return 30
        case .sailboat: return 14
        case .petals: return 8
        case .seal: return 10
        case .koi: return 9
        case .butterflies: return 14
        case .leaves: return 10
        case .tumbleweed: return 20
        case .turtle: return 6
        case .cat: return 11
        }
    }
}

public enum VisitorRules {
    /// Visitors stay where the coast is at least this far away.
    public static let openWater: Double = 40
    /// Never closer than this to any icon rect.
    public static let iconClearance: Double = 24
    public static let maxPerScreen = 2
}

/// Field sampler for visitors: signed distance from the coast in points.
public typealias FieldSampler = (CGPoint) -> Double

/// Picks up to `count` spawn points in open space, deterministically from `seed`.
public func spawnVisitors(
    kind: VisitorKind, count: Int, bounds: CGRect, rects: [CGRect], scale: Double,
    field: FieldSampler, seed: UInt64
) -> [Visitor] {
    var rng = SplitMix64(seed: seed)
    var result: [Visitor] = []
    var attempts = 0
    while result.count < min(count, VisitorRules.maxPerScreen), attempts < 200 {
        attempts += 1
        let p = CGPoint(
            x: Double.random(in: Double(bounds.minX)...Double(bounds.maxX), using: &rng),
            y: Double.random(in: Double(bounds.minY)...Double(bounds.maxY), using: &rng)
        )
        guard isAllowed(p, rects: rects, scale: scale, field: field, margin: 20) else { continue }
        if result.contains(where: { hypot(Double($0.position.x - p.x), Double($0.position.y - p.y)) < 200 * scale }) { continue }
        result.append(Visitor(kind: kind, position: p, heading: Double.random(in: 0..<(2 * .pi), using: &rng)))
    }
    return result
}

func isAllowed(_ p: CGPoint, rects: [CGRect], scale: Double, field: FieldSampler, margin: Double = 0) -> Bool {
    field(p) > VisitorRules.openWater + margin
        && distanceToRects(p, rects: rects, scale: scale) > VisitorRules.iconClearance + margin
}

/// Steer once per frame, so the cursor and nearby obstacles can't turn a
/// visitor independently in opposite directions.
public func stepVisitor(
    _ v: Visitor, dt: Double, bounds: CGRect, rects: [CGRect], scale: Double,
    field: FieldSampler, rng: inout SplitMix64, cursor: CGPoint? = nil
) -> Visitor {
    var v = v
    v.phase += dt
    let p = v.position
    var goal = v.heading + Double.random(in: -0.15...0.15, using: &rng)
    var speed = v.speed
    var edgeRange = 48.0
    if let cursor {
        let dx = Double(cursor.x - p.x), dy = Double(cursor.y - p.y)
        let d = hypot(dx, dy) / scale
        if v.kind == .cat {
            // Keep a little slack so small cursor movements don't restart a resting cat.
            v.resting = d <= (v.resting ? 36 : 30)
            if v.resting { return v }
            let chase = min(1, max(0, (260 - d) / 40))
            goal += angleDelta(from: goal, to: atan2(dy, dx)) * chase
            speed *= min(1, (d - 28) / 16)
            // Leave enough room to catch a cursor right in the corner.
            edgeRange -= 32 * chase
        } else if d > 0, d < 90 {
            goal += angleDelta(from: goal, to: atan2(-dy, -dx)) * (1 - d / 90)
        }
    } else {
        v.resting = false
    }

    // Both edges contribute in a corner. Include icon clearance in the same
    // distance field as the coast, so we steer before a step is refused.
    func pressure(_ distance: Double, range: Double) -> Double {
        // In tight channels the nearest wall must outweigh the far one.
        max(0, 1 - distance / range) * (1 + max(0, 1 - distance / 8))
    }
    func edge(_ pixels: CGFloat) -> Double { pressure(Double(pixels) / scale, range: edgeRange) }
    var nx = edge(p.x - bounds.minX) - edge(bounds.maxX - p.x)
    var ny = edge(p.y - bounds.minY) - edge(bounds.maxY - p.y)
    func clearance(_ point: CGPoint) -> Double {
        min(field(point) - VisitorRules.openWater,
            distanceToRects(point, rects: rects, scale: scale) - VisitorRules.iconClearance)
    }
    let here = clearance(p)
    if here < 60 {
        let e = 4 * scale
        let gx = clearance(CGPoint(x: p.x + e, y: p.y)) - clearance(CGPoint(x: p.x - e, y: p.y))
        let gy = clearance(CGPoint(x: p.x, y: p.y + e)) - clearance(CGPoint(x: p.x, y: p.y - e))
        let length = hypot(gx, gy)
        if length > 0 {
            let weight = pressure(max(0, here), range: 60) / length
            nx += gx * weight
            ny += gy * weight
        }
    }

    // Narrow the safe range of headings toward the tangent. When facing a
    // wall head-on, keep the current side rather than flipping at ±π.
    let strength = hypot(nx, ny)
    if strength > 0 {
        let inward = atan2(ny, nx)
        let limit = Double.pi * max(0.15, 1 - 0.65 * strength)
        let offset = angleDelta(from: inward, to: goal)
        if abs(offset) > limit {
            let side = abs(offset) > 0.75 * .pi ? angleDelta(from: inward, to: v.heading) : offset
            goal = inward + (side < 0 ? -limit : limit)
        }
    }
    let turn = angleDelta(from: v.heading, to: goal) * (1 - exp(-4 * dt))
    let maxTurn = 3.5 * dt
    v.heading += max(-maxTurn, min(maxTurn, turn))

    let step = speed * scale * dt
    let next = CGPoint(x: p.x + cos(v.heading) * step, y: p.y + sin(v.heading) * step)
    // Play mode can leave a visitor inside the buffer. Let it work its way out.
    func canMove(_ point: CGPoint) -> Bool {
        bounds.contains(point) && clearance(point) > min(0, here)
    }
    if canMove(next) {
        v.position = next
    } else {
        // Keep the unblocked component while turning in a narrow passage.
        let horizontal = CGPoint(x: next.x, y: p.y)
        let vertical = CGPoint(x: p.x, y: next.y)
        if next.x != p.x, canMove(horizontal) {
            v.position = horizontal
        } else if next.y != p.y, canMove(vertical) {
            v.position = vertical
        }
    }
    return v
}

func angleDelta(from a: Double, to b: Double) -> Double {
    var d = (b - a).truncatingRemainder(dividingBy: 2 * .pi)
    if d > .pi { d -= 2 * .pi }
    if d < -.pi { d += 2 * .pi }
    return d
}

// MARK: - Decorations

public struct Decoration: Hashable, Sendable {
    public var kind: DecorationKind
    /// Screen-local pixels.
    public var position: CGPoint
    /// Radians.
    public var rotation: Double
    /// 0.8...1.2 size variation.
    public var scale: Double
    /// Seconds offset for sway and bob.
    public var phase: Double
}

/// Scatters still scenery into open space, deterministically from `seed`.
/// `field` is the coast distance before noise; `amplitude` is the noise bound,
/// so every placement holds for any coast the noise can draw.
public func placeDecorations(
    kinds: [DecorationKind], count: Int, bounds: CGRect, rects: [CGRect], scale: Double,
    field: (CGPoint) -> Double, amplitude: Double, seed: UInt64
) -> [Decoration] {
    guard !kinds.isEmpty, count > 0 else { return [] }
    var rng = SplitMix64(seed: seed ^ 0xDEC0)
    var result: [Decoration] = []
    var attempts = 0
    while result.count < count, attempts < count * 60 {
        attempts += 1
        let kind = kinds[Int.random(in: 0..<kinds.count, using: &rng)]
        let p = CGPoint(
            x: Double.random(in: Double(bounds.minX)...Double(bounds.maxX), using: &rng),
            y: Double.random(in: Double(bounds.minY)...Double(bounds.maxY), using: &rng)
        )
        let f = field(p)
        let ok: Bool
        switch kind.zone {
        case .land: ok = f < -(16 + amplitude) && f > -70
        case .shallows: ok = f > 12 + amplitude && f < 60
        case .open: ok = f > 36 + amplitude
        }
        // Never closer than the sprite plus 24 pt to a label or icon.
        guard ok, distanceToRects(p, rects: rects, scale: scale) > kind.size + VisitorRules.iconClearance else { continue }
        let spacing = 2.4 * kind.size * scale
        guard !result.contains(where: { hypot(Double($0.position.x - p.x), Double($0.position.y - p.y)) < spacing }) else { continue }
        result.append(Decoration(
            kind: kind, position: p,
            rotation: Double.random(in: 0..<(2 * .pi), using: &rng),
            scale: Double.random(in: 0.8...1.2, using: &rng),
            phase: Double.random(in: 0..<10, using: &rng)
        ))
    }
    return result
}
