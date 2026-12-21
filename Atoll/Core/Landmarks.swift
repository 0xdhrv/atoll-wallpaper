import CoreGraphics
import Foundation

// The desktop read into the scene: what an item is, how old it is and where its
// neighbours sit become landmarks in the water around it. Shore scenes only.

public enum LandmarkKind: String, Hashable, Sendable, CaseIterable {
    /// An app: a lighthouse on a rock just offshore. Its beam sweeps the water at night.
    case lighthouse
    /// A disk: a small volcanic islet beside it.
    case volcano
    /// An alias: stepping stones leading toward its original.
    case stone
    /// One span of a rope bridge between two close islands.
    case bridge
    /// A bottle with a message, beside a recent screenshot.
    case bottle
    /// A ferry shuttling between two far islands. Drawn from a `FerryRoute`.
    case ferry
    /// Steam rising as a new island surfaces. Drawn from a transient effect.
    case steam

    /// Half extent of the sprite, in points.
    public var size: Double {
        switch self {
        case .lighthouse: return 14
        case .volcano: return 18
        case .stone: return 5
        case .bridge: return 13
        case .bottle: return 10
        case .ferry: return 30
        case .steam: return 30
        }
    }

    /// Model height in points in the isometric view; 0 draws the flat sprite.
    public var isoHeight: Double {
        switch self {
        case .lighthouse: return 26
        case .volcano: return 14
        case .stone: return 2
        case .bridge: return 0
        case .bottle: return 4
        case .ferry: return 9
        case .steam: return 0
        }
    }
}

public struct Landmark: Hashable, Sendable {
    public var kind: LandmarkKind
    /// Screen-local pixels.
    public var position: CGPoint
    /// Radians. Bridges run along it; bottles drift in against it.
    public var heading: Double
    /// Seeds shape and sway.
    public var phase: Double
    /// The desktop item it belongs to, when there is one.
    public var itemID: String?

    public init(kind: LandmarkKind, position: CGPoint, heading: Double = 0, phase: Double = 0, itemID: String? = nil) {
        self.kind = kind
        self.position = position
        self.heading = heading
        self.phase = phase
        self.itemID = itemID
    }
}

/// A ferry's crossing between two coasts, in screen-local pixels.
public struct FerryRoute: Hashable, Sendable {
    public var from: CGPoint
    public var to: CGPoint
    /// Seconds, so ferries on one screen don't sail in step.
    public var offset: Double

    public static let speed: Double = 14
    public static let dwell: Double = 6

    public init(from: CGPoint, to: CGPoint, offset: Double = 0) {
        self.from = from
        self.to = to
        self.offset = offset
    }

    /// Where the ferry is at `time`: it waits at each end, then crosses with an ease.
    public func position(at time: Double, scale: Double) -> (point: CGPoint, heading: Double) {
        let dx = Double(to.x - from.x), dy = Double(to.y - from.y)
        let length = hypot(dx, dy)
        let out = atan2(dy, dx)
        guard length > 0 else { return (from, out) }
        let travel = length / (Self.speed * scale)
        let cycle = 2 * (travel + Self.dwell)
        var t = (time + offset).truncatingRemainder(dividingBy: cycle)
        if t < 0 { t += cycle }
        func at(_ k: Double) -> CGPoint { CGPoint(x: Double(from.x) + dx * k, y: Double(from.y) + dy * k) }
        if t < Self.dwell { return (from, out) }
        t -= Self.dwell
        if t < travel { return (at(Easing.easeInOut.apply(t / travel)), out) }
        t -= travel
        if t < Self.dwell { return (to, out + .pi) }
        t -= Self.dwell
        return (at(1 - Easing.easeInOut.apply(t / travel)), out + .pi)
    }
}

/// One desktop item as the landmark planner sees it.
public struct LandmarkItem: Hashable, Sendable {
    public var id: String
    public var kind: ItemKind
    public var name: String
    public var modified: Date?
    /// Icon and label, screen-local pixels.
    public var bounds: CGRect

    public init(id: String, kind: ItemKind, name: String, modified: Date? = nil, bounds: CGRect) {
        self.id = id
        self.kind = kind
        self.name = name
        self.modified = modified
        self.bounds = bounds
    }
}

public struct DesktopFeatures: Hashable, Sendable {
    public var landmarks: [Landmark] = []
    public var ferries: [FerryRoute] = []

    public init(landmarks: [Landmark] = [], ferries: [FerryRoute] = []) {
        self.landmarks = landmarks
        self.ferries = ferries
    }

    public static let none = DesktopFeatures()
}

public enum LandmarkRules {
    /// Water gaps up to this many points get a bridge; longer ones a ferry.
    public static let bridgeSpan: Double = 200
    public static let ferrySpan: Double = 1000
    public static let maxBridges = 6
    public static let maxFerries = 3
    public static let maxBottles = 6
    /// Screenshots modified within this many seconds wash up in a bottle.
    public static let bottleAge: TimeInterval = 48 * 3600
    /// Planning gives up above this many items: the desktop is a grid, not islands.
    public static let maxItems = 300
}

// MARK: - Planning

/// Lighthouses, volcanoes, stepping stones, bridges, ferries and bottles for
/// one screen. `field` is the coast distance in points before noise and
/// `amplitude` the noise bound, so every placement holds for any coast the
/// noise can draw. Deterministic for the same inputs.
public func planDesktopFeatures(
    items: [LandmarkItem], bounds: CGRect, scale: Double, distance: Double, amplitude: Double,
    field: @escaping FieldSampler, now: Date
) -> DesktopFeatures {
    guard !items.isEmpty, items.count <= LandmarkRules.maxItems else { return .none }
    let rects = items.map(\.bounds)
    var planner = Planner(rects: rects, bounds: bounds, scale: scale, amplitude: amplitude, field: field)

    // An alias reaches its original by stepping stones, so they go down before any bridge.
    for (i, item) in items.enumerated() where item.kind == .alias { planner.stones(for: i, items: items) }

    // Then bridges and ferries: they need the straightest water.
    let links = islandLinks(items: items, scale: scale, distance: distance, amplitude: amplitude, field: field)
    var bridges = 0
    var ferries: [FerryRoute] = []
    for link in links {
        switch link {
        case let .bridge(spans):
            guard bridges < LandmarkRules.maxBridges, spans.allSatisfy({ planner.clearOfLandmarks($0) }) else { continue }
            bridges += 1
            for s in spans { planner.take(s) }
        case let .ferry(route):
            guard ferries.count < LandmarkRules.maxFerries else { continue }
            ferries.append(FerryRoute(from: route.from, to: route.to, offset: Double(ferries.count) * 11))
        }
    }

    var bottles = 0
    for (i, item) in items.enumerated() {
        switch item.kind {
        case .app:
            planner.offshore(.lighthouse, for: i, item: item, lo: 10, hi: 40, ideal: 18)
        case .disk:
            planner.offshore(.volcano, for: i, item: item, lo: 18, hi: 70, ideal: 30)
        default:
            break
        }
        if bottles < LandmarkRules.maxBottles, isScreenshot(name: item.name),
           let m = item.modified, now.timeIntervalSince(m) < LandmarkRules.bottleAge,
           planner.offshore(.bottle, for: i, item: item, lo: 8, hi: 24, ideal: 12) {
            bottles += 1
        }
    }
    return DesktopFeatures(landmarks: planner.placed, ferries: ferries)
}

/// macOS and common tools name screenshots like this, in a few languages.
public func isScreenshot(name: String) -> Bool {
    let n = name.lowercased()
    let prefixes = ["screenshot", "screen shot", "cleanshot", "bildschirmfoto", "capture d", "captura de pantalla",
                    "schermafbeelding", "istantanea schermo", "skärmavbild", "skjermbilde"]
    return prefixes.contains { n.hasPrefix($0) }
}

/// Finder names a new alias "<original> alias"; other locales vary, so only that suffix is trusted.
public func aliasOriginalName(_ name: String) -> String? {
    let suffix = " alias"
    guard name.lowercased().hasSuffix(suffix), name.count > suffix.count else { return nil }
    return String(name.dropLast(suffix.count))
}

private struct Planner {
    let rects: [CGRect]
    let bounds: CGRect
    let scale: Double
    let amplitude: Double
    let field: FieldSampler
    var placed: [Landmark] = []

    init(rects: [CGRect], bounds: CGRect, scale: Double, amplitude: Double, field: @escaping FieldSampler) {
        self.rects = rects
        self.bounds = bounds
        self.scale = scale
        self.amplitude = amplitude
        self.field = field
    }

    mutating func take(_ l: Landmark) { placed.append(l) }

    /// No other landmark under this one.
    func clearOfLandmarks(_ l: Landmark) -> Bool {
        !placed.contains { hypot(Double($0.position.x - l.position.x), Double($0.position.y - l.position.y)) < (l.kind.size + $0.kind.size + 4) * scale }
    }

    func clear(_ p: CGPoint, size: Double) -> Bool {
        let margin = (size + 12) * scale
        guard bounds.insetBy(dx: margin, dy: margin).contains(p) else { return false }
        guard distanceToRects(p, rects: rects, scale: scale) > size + VisitorRules.iconClearance else { return false }
        return !placed.contains { hypot(Double($0.position.x - p.x), Double($0.position.y - p.y)) < (size + $0.kind.size + 6) * scale }
    }

    /// A spot just offshore of `item`'s own coast, nearer to it than to any other item.
    @discardableResult
    mutating func offshore(_ kind: LandmarkKind, for index: Int, item: LandmarkItem, lo: Double, hi: Double, ideal: Double) -> Bool {
        let r = item.bounds
        let c = CGPoint(x: r.midX, y: r.midY)
        let others = rects.enumerated().filter { $0.offset != index }.map(\.element)
        let start = Double(max(r.width, r.height)) / 2 / scale
        var best: (CGPoint, Double, Double)?
        // Seeded by the item so each one faces its own way, and the same way every read.
        var h = StableHasher()
        h.combine(item.id)
        let turn = Double(h.value % 360) * .pi / 180
        for step in 0..<20 {
            let radius = (start + Double(step) * 8) * scale
            for a in 0..<32 {
                let angle = turn + Double(a) * .pi / 16
                let p = CGPoint(x: Double(c.x) + cos(angle) * radius, y: Double(c.y) + sin(angle) * radius)
                let f = field(p) - amplitude
                guard f > lo, f < hi, clear(p, size: kind.size) else { continue }
                let own = distanceToRects(p, rects: [r], scale: scale)
                guard others.isEmpty || own <= distanceToRects(p, rects: others, scale: scale) else { continue }
                let score = abs(f - ideal) + Double(step) * 0.5
                if best == nil || score < best!.1 { best = (p, score, angle) }
            }
        }
        guard let (p, _, angle) = best else { return false }
        placed.append(Landmark(kind: kind, position: p, heading: angle, phase: Double(h.value % 1000) / 100, itemID: item.id))
        return true
    }

    /// Up to five stones from an alias toward its original, or else its nearest neighbour.
    mutating func stones(for index: Int, items: [LandmarkItem]) {
        let item = items[index]
        let r = item.bounds
        let target: CGPoint
        if let original = aliasOriginalName(item.name),
           let o = items.first(where: { $0.id != item.id && $0.name == original }) {
            target = CGPoint(x: o.bounds.midX, y: o.bounds.midY)
        } else if let nearest = items.indices.filter({ $0 != index }).min(by: {
            gap(items[$0].bounds, r) < gap(items[$1].bounds, r)
        }) {
            target = CGPoint(x: items[nearest].bounds.midX, y: items[nearest].bounds.midY)
        } else {
            target = CGPoint(x: bounds.midX, y: bounds.midY)
        }
        let c = CGPoint(x: r.midX, y: r.midY)
        let dx = Double(target.x - c.x), dy = Double(target.y - c.y)
        let length = hypot(dx, dy)
        guard length > 1 else { return }
        let ux = dx / length, uy = dy / length
        var count = 0
        var last: CGPoint?
        var t = Double(max(r.width, r.height)) / 2
        while t < length, count < 5 {
            t += 3 * scale
            let side = (count % 2 == 0 ? 3.0 : -3.0) * scale
            let p = CGPoint(x: Double(c.x) + ux * t - uy * side, y: Double(c.y) + uy * t + ux * side)
            if let last, hypot(Double(p.x - last.x), Double(p.y - last.y)) < 13 * scale { continue }
            let f = field(p) - amplitude
            if f > 60 { break } // past the shallows: the stones stop
            guard f > 6, clear(p, size: LandmarkKind.stone.size) else { continue }
            placed.append(Landmark(kind: .stone, position: p, heading: atan2(uy, ux), phase: Double(count) * 1.7, itemID: item.id))
            last = p
            count += 1
        }
    }
}

// MARK: - Islands linked by a minimum spanning tree

enum IslandLink {
    case bridge([Landmark])
    case ferry(FerryRoute)
}

/// Gap between two rects in pixels, 0 when they touch.
func gap(_ a: CGRect, _ b: CGRect) -> Double {
    let dx = max(Double(a.minX - b.maxX), 0, Double(b.minX - a.maxX))
    let dy = max(Double(a.minY - b.maxY), 0, Double(b.minY - a.maxY))
    return hypot(dx, dy)
}

/// The closest pair of points between two rects.
func closestPoints(_ a: CGRect, _ b: CGRect) -> (CGPoint, CGPoint) {
    func axis(_ a0: CGFloat, _ a1: CGFloat, _ b0: CGFloat, _ b1: CGFloat) -> (CGFloat, CGFloat) {
        if a1 < b0 { return (a1, b0) }
        if b1 < a0 { return (a0, b1) }
        let m = (max(a0, b0) + min(a1, b1)) / 2
        return (m, m)
    }
    let x = axis(a.minX, a.maxX, b.minX, b.maxX)
    let y = axis(a.minY, a.maxY, b.minY, b.maxY)
    return (CGPoint(x: x.0, y: y.0), CGPoint(x: x.1, y: y.1))
}

/// Kruskal over island groups, weighted by the water gap between their closest
/// rects. Each edge becomes a bridge, a ferry, or nothing when the water
/// between them isn't one clean crossing.
func islandLinks(items: [LandmarkItem], scale: Double, distance: Double, amplitude: Double, field: FieldSampler) -> [IslandLink] {
    let rects = items.map(\.bounds)
    let groups = islandGroups(rects: rects, joinDistance: 2 * distance * scale)
    guard groups.count > 1 else { return [] }

    struct Edge { var a: Int, b: Int, gap: Double, pa: CGPoint, pb: CGPoint }
    var edges: [Edge] = []
    for i in groups.indices {
        for j in groups.indices where j > i {
            var best: Edge?
            for ri in groups[i] {
                for rj in groups[j] {
                    let g = gap(rects[ri], rects[rj])
                    if best == nil || g < best!.gap {
                        let (pa, pb) = closestPoints(rects[ri], rects[rj])
                        best = Edge(a: i, b: j, gap: g, pa: pa, pb: pb)
                    }
                }
            }
            if let best, best.gap / scale < LandmarkRules.ferrySpan + 2 * distance { edges.append(best) }
        }
    }
    edges.sort { ($0.gap, $0.a, $0.b) < ($1.gap, $1.a, $1.b) }

    var parent = Array(groups.indices)
    func find(_ i: Int) -> Int {
        var i = i
        while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
        return i
    }
    var links: [IslandLink] = []
    for e in edges {
        let ra = find(e.a), rb = find(e.b)
        guard ra != rb else { continue }
        parent[ra] = rb
        if let link = crossing(from: e.pa, to: e.pb, rects: rects, scale: scale, amplitude: amplitude, field: field) {
            links.append(link)
        }
    }
    return links
}

/// Walks the straight line between two coasts. One clean run of water becomes
/// a bridge when short and a ferry route when long.
func crossing(from a: CGPoint, to b: CGPoint, rects: [CGRect], scale: Double, amplitude: Double, field: FieldSampler) -> IslandLink? {
    let dx = Double(b.x - a.x), dy = Double(b.y - a.y)
    let length = hypot(dx, dy)
    guard length > 0 else { return nil }
    let step = 3 * scale
    let n = Int(length / step) + 1
    let samples = (0...n).map { i -> (CGPoint, Double) in
        let k = Double(i) / Double(n)
        let p = CGPoint(x: Double(a.x) + dx * k, y: Double(a.y) + dy * k)
        return (p, field(p))
    }
    // Exactly one run of water, so the line never crosses a third island.
    var runs: [(Int, Int)] = []
    var start: Int?
    for (i, s) in samples.enumerated() {
        if s.1 > 0 { if start == nil { start = i } } else if let s0 = start { runs.append((s0, i - 1)); start = nil }
    }
    if let s0 = start { runs.append((s0, samples.count - 1)) }
    guard runs.count == 1, let (i0, i1) = runs.first, i0 > 0, i1 < samples.count - 1 else { return nil }
    let water = Double(i1 - i0) * length / Double(n) / scale
    let heading = atan2(dy, dx)

    if water <= LandmarkRules.bridgeSpan {
        // Planks from sand to sand: past the noise on both ends, but never onto a label.
        var lo = i0, hi = i1
        while lo > 0, samples[lo - 1].1 > -(amplitude + 8), samples[lo - 1].1 > -20 { lo -= 1 }
        while hi < samples.count - 1, samples[hi + 1].1 > -(amplitude + 8), samples[hi + 1].1 > -20 { hi += 1 }
        let p0 = samples[lo].0, p1 = samples[hi].0
        let span = hypot(Double(p1.x - p0.x), Double(p1.y - p0.y))
        let pieces = max(1, Int((span / scale / 20).rounded(.up)))
        var spans: [Landmark] = []
        for k in 0..<pieces {
            let t = (Double(k) + 0.5) / Double(pieces)
            let p = CGPoint(x: Double(p0.x) + Double(p1.x - p0.x) * t, y: Double(p0.y) + Double(p1.y - p0.y) * t)
            guard distanceToRects(p, rects: rects, scale: scale) > LandmarkKind.bridge.size + 2 else { return nil }
            spans.append(Landmark(kind: .bridge, position: p, heading: heading, phase: Double(k)))
        }
        return .bridge(spans)
    }
    guard water <= LandmarkRules.ferrySpan else { return nil }
    // A ferry waits a little way out from each coast.
    let wait = amplitude + 18
    guard let from = samples[i0...i1].first(where: { $0.1 > wait })?.0,
          let to = samples[i0...i1].last(where: { $0.1 > wait })?.0,
          hypot(Double(to.x - from.x), Double(to.y - from.y)) > 80 * scale else { return nil }
    return .ferry(FerryRoute(from: from, to: to))
}

// MARK: - Age and clutter

/// Moss on an island's sand: none for a month, full after a year.
public func mossAmount(modified: Date?, now: Date) -> Double {
    guard let modified else { return 0 }
    let days = now.timeIntervalSince(modified) / 86_400
    return min(max((days - 30) / 335, 0), 1)
}

/// One island's moss for the composite pass, in screen-local pixels.
public struct MossSource: Hashable, Sendable {
    public var center: CGPoint
    public var halfSize: CGSize
    public var amount: Double

    public init(center: CGPoint, halfSize: CGSize, amount: Double) {
        self.center = center
        self.halfSize = halfSize
        self.amount = amount
    }
}

/// The mossiest items, at most `limit`.
public func mossSources(items: [LandmarkItem], now: Date, limit: Int = 48) -> [MossSource] {
    items.compactMap { item -> MossSource? in
        let a = mossAmount(modified: item.modified, now: now)
        guard a > 0.01 else { return nil }
        return MossSource(center: CGPoint(x: item.bounds.midX, y: item.bounds.midY),
                          halfSize: CGSize(width: item.bounds.width / 2, height: item.bounds.height / 2), amount: a)
    }
    .sorted { $0.amount > $1.amount }
    .prefix(limit)
    .map { $0 }
}

/// Swell on open water: calm up to ten items, whitecaps by sixty.
public func clutterSwell(itemCount: Int) -> Double {
    min(max(Double(itemCount - 10) / 50, 0), 1)
}
