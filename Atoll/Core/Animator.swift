import CoreGraphics
import Foundation

public enum Easing: Sendable {
    case linear, easeIn, easeOut, easeInOut
    /// Overshoots by about 8% and settles: land "pops" up.
    case easeOutBack

    public func apply(_ x: Double) -> Double {
        let x = min(max(x, 0), 1)
        switch self {
        case .linear: return x
        case .easeIn: return x * x * x
        case .easeOut: return 1 - pow(1 - x, 3)
        case .easeInOut: return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
        case .easeOutBack:
            let c1 = 1.2, c3 = c1 + 1
            return 1 + c3 * pow(x - 1, 3) + c1 * pow(x - 1, 2)
        }
    }
}

/// Turns successive rect sets into per-frame terrain shapes: growing (600 ms
/// ease-out), sinking (600 ms ease-in) and sliding (600 ms ease-in-out).
/// Merging needs no special case: the smooth union forms the neck.
public struct TerrainAnimator: Sendable {
    public static let duration: Double = 0.6

    struct Track: Sendable {
        var fromRect: CGRect
        var toRect: CGRect
        var fromT: Double
        var toT: Double
        var start: Double
        var easing: Easing

        func state(at now: Double, duration: Double) -> (rect: CGRect, t: Double) {
            let x = duration <= 0 ? 1 : easing.apply((now - start) / duration)
            let rect = CGRect(
                x: fromRect.minX + (toRect.minX - fromRect.minX) * x,
                y: fromRect.minY + (toRect.minY - fromRect.minY) * x,
                width: fromRect.width + (toRect.width - fromRect.width) * x,
                height: fromRect.height + (toRect.height - fromRect.height) * x
            )
            return (rect, fromT + (toT - fromT) * x)
        }

        func finished(at now: Double, duration: Double) -> Bool { now - start >= duration }
    }

    private var tracks: [String: Track] = [:]
    private var sinkCounter = 0
    public var duration: Double

    /// Moves shorter than this slide; longer moves sink and regrow. Pixels.
    public var slideThreshold: Double

    public init(duration: Double = TerrainAnimator.duration, slideThreshold: Double = 240) {
        self.duration = duration
        self.slideThreshold = slideThreshold
    }

    /// Sets the new target rects, keyed by id. With `animate` false every shape
    /// jumps to its end state (Low Power Mode, Reduce Motion, first read).
    public mutating func setTarget(_ rects: [(id: String, rect: CGRect)], now: Double, animate: Bool) {
        if !animate {
            tracks = [:]
            for (id, rect) in rects {
                tracks[id] = Track(fromRect: rect, toRect: rect, fromT: 1, toT: 1, start: now - duration, easing: .linear)
            }
            return
        }
        var next: [String: Track] = [:]
        let incoming = Dictionary(rects.map { ($0.id, $0.rect) }, uniquingKeysWith: { a, _ in a })

        for (id, track) in tracks {
            let cur = track.state(at: now, duration: duration)
            if let target = incoming[id], track.toT > 0 {
                if target == track.toRect {
                    next[id] = track
                    continue
                }
                let dx = Double(target.midX - cur.rect.midX), dy = Double(target.midY - cur.rect.midY)
                if hypot(dx, dy) < slideThreshold {
                    next[id] = Track(fromRect: cur.rect, toRect: target, fromT: cur.t, toT: 1, start: now, easing: .easeInOut)
                } else {
                    next[sinkKey(id)] = Track(fromRect: cur.rect, toRect: cur.rect, fromT: cur.t, toT: 0, start: now, easing: .easeIn)
                    next[id] = Track(fromRect: target, toRect: target, fromT: 0, toT: 1, start: now, easing: .easeOutBack)
                }
            } else if track.toT > 0 {
                // Removed: sink where it stands.
                next[sinkKey(id)] = Track(fromRect: cur.rect, toRect: cur.rect, fromT: cur.t, toT: 0, start: now, easing: .easeIn)
            } else if !track.finished(at: now, duration: duration) {
                next[id] = track
            }
        }
        for (id, rect) in rects where next[id] == nil {
            next[id] = Track(fromRect: rect, toRect: rect, fromT: 0, toT: 1, start: now, easing: .easeOutBack)
        }
        tracks = next
    }

    private mutating func sinkKey(_ id: String) -> String {
        sinkCounter += 1
        return "\(id)#sink\(sinkCounter)"
    }

    /// Jumps every transition to its end state (Low Power Mode mid-transition).
    public mutating func finishAll(now: Double) {
        var next: [String: Track] = [:]
        for (id, track) in tracks where track.toT > 0 {
            next[id] = Track(fromRect: track.toRect, toRect: track.toRect, fromT: 1, toT: 1, start: now - duration, easing: .linear)
        }
        tracks = next
    }

    public func shapes(at now: Double) -> [TerrainShape] {
        tracks.keys.sorted().compactMap { id in
            let s = tracks[id]!.state(at: now, duration: duration)
            return s.t > 0.0001 ? TerrainShape(rect: s.rect, t: s.t) : nil
        }
    }

    public func isAnimating(at now: Double) -> Bool {
        tracks.values.contains { !$0.finished(at: now, duration: duration) }
    }

    /// Drops fully sunk tracks.
    public mutating func prune(now: Double) {
        tracks = tracks.filter { $0.value.toT > 0 || !$0.value.finished(at: now, duration: duration) }
    }

    public var settledRects: [CGRect] {
        tracks.keys.sorted().compactMap { tracks[$0]!.toT > 0 ? tracks[$0]!.toRect : nil }
    }
}
