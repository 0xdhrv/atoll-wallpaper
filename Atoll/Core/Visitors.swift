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

/// Advances one visitor: a wander force plus a push away from land. A step
/// that would leave open space is refused and the visitor turns instead.
public func stepVisitor(
    _ v: Visitor, dt: Double, bounds: CGRect, rects: [CGRect], scale: Double,
    field: FieldSampler, rng: inout SplitMix64
) -> Visitor {
    var v = v
    v.phase += dt
    // Wander.
    v.heading += Double.random(in: -0.6...0.6, using: &rng) * dt

    // Push away from the field's gradient when land is near.
    let here = field(v.position)
    if here < VisitorRules.openWater + 60 {
        let e = 4 * scale
        let gx = field(CGPoint(x: v.position.x + e, y: v.position.y)) - field(CGPoint(x: v.position.x - e, y: v.position.y))
        let gy = field(CGPoint(x: v.position.x, y: v.position.y + e)) - field(CGPoint(x: v.position.x, y: v.position.y - e))
        if gx != 0 || gy != 0 {
            let away = atan2(gy, gx)
            let strength = min(1, (VisitorRules.openWater + 60 - here) / 60) * 2.5 * dt
            v.heading += angleDelta(from: v.heading, to: away) * strength
        }
    }
    // Keep off the screen edges.
    let margin = 30 * scale
    let c = CGPoint(x: bounds.midX, y: bounds.midY)
    if v.position.x < bounds.minX + margin || v.position.x > bounds.maxX - margin
        || v.position.y < bounds.minY + margin || v.position.y > bounds.maxY - margin {
        let toward = atan2(Double(c.y - v.position.y), Double(c.x - v.position.x))
        v.heading += angleDelta(from: v.heading, to: toward) * min(1, 2 * dt)
    }

    let step = v.speed * scale * dt
    let next = CGPoint(x: v.position.x + cos(v.heading) * step, y: v.position.y + sin(v.heading) * step)
    if bounds.contains(next), isAllowed(next, rects: rects, scale: scale, field: field) {
        v.position = next
    } else {
        v.heading += .pi * 0.5 + Double.random(in: 0...0.5, using: &rng)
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
