import CoreGraphics
import Foundation

// MARK: - Finder reply

/// Plain form of Finder's answer. `FinderReader` converts Apple Event
/// descriptors into this; fixtures in AtollTests/Fixtures are this as JSON.
public struct FinderReply: Codable, Hashable, Sendable {
    public var names: [String]
    public var displayNames: [String]?
    /// Four-char class codes, e.g. "docf", "cfol", "appf", "cdis", "alia".
    public var classes: [String]
    /// Desktop positions as [x, y] in global points.
    public var positions: [[Double]]
    public var iconSize: Int?
    public var textSize: Int?
    /// "lbot" or "lrgt".
    public var labelPosition: String?
    /// True when Finder hides the desktop (CreateDesktop false or Stage Manager).
    public var desktopHidden: Bool?
    /// Modification dates as seconds since 1970, one per name; 0 when unknown. Best effort.
    public var modified: [Double]?

    public init(
        names: [String], displayNames: [String]? = nil, classes: [String], positions: [[Double]],
        iconSize: Int? = nil, textSize: Int? = nil, labelPosition: String? = nil, desktopHidden: Bool? = nil,
        modified: [Double]? = nil
    ) {
        self.names = names
        self.displayNames = displayNames
        self.classes = classes
        self.positions = positions
        self.iconSize = iconSize
        self.textSize = textSize
        self.labelPosition = labelPosition
        self.desktopHidden = desktopHidden
        self.modified = modified
    }
}

public func itemKind(forClassCode code: String) -> ItemKind {
    switch code {
    case "cfol": return .folder
    case "appf": return .app
    case "cdis": return .disk
    case "alia": return .alias
    default: return .file
    }
}

/// Turns Finder's reply into a layout. A hidden desktop is an empty layout, not an error.
public func parseFinderReply(_ reply: FinderReply, readAt: Date) -> IconLayout {
    let options = IconViewOptions(
        iconSize: CGFloat(clamp(reply.iconSize ?? 64, 16, 512)),
        textSize: CGFloat(clamp(reply.textSize ?? 12, 8, 32)),
        labelPosition: reply.labelPosition == "lrgt" ? .right : .bottom
    )
    if reply.desktopHidden == true {
        return IconLayout(items: [], options: options, readAt: readAt)
    }
    let count = min(reply.names.count, reply.classes.count, reply.positions.count)
    var items: [DesktopItem] = []
    items.reserveCapacity(count)
    for i in 0..<count {
        let pos = reply.positions[i]
        guard pos.count >= 2, pos[0].isFinite, pos[1].isFinite else { continue }
        let display = reply.displayNames.flatMap { i < $0.count ? $0[i] : nil }
        let modified = reply.modified.flatMap { $0.count == reply.names.count && $0[i].isFinite && $0[i] > 0 ? $0[i] : nil }
        items.append(DesktopItem(
            name: reply.names[i],
            displayName: display,
            kind: itemKind(forClassCode: reply.classes[i]),
            globalCenter: CGPoint(x: pos[0], y: pos[1]),
            modified: modified.map { Date(timeIntervalSince1970: $0) }
        ))
    }
    return IconLayout(items: items, options: options, readAt: readAt)
}

// MARK: - Rects

/// Measures the single-line width of `text` in the system font at `textSize`, in points.
public typealias TextMeasure = @Sendable (_ text: String, _ textSize: CGFloat) -> CGFloat

/// Image and label rects in global points (y down) for one item.
public func iconRectInPoints(item: DesktopItem, options: IconViewOptions, measure: TextMeasure) -> (image: CGRect, label: CGRect) {
    let s = options.iconSize
    let image = CGRect(x: item.globalCenter.x - s / 2, y: item.globalCenter.y - s / 2, width: s, height: s)
    let maxWidth = 2 * s + 16
    let measured = measure(item.displayName, options.textSize)
    let width = min(measured, maxWidth)
    let lines: CGFloat = measured > maxWidth ? 2 : 1
    let height = lines * 1.25 * options.textSize
    let label: CGRect
    switch options.labelPosition {
    case .bottom:
        label = CGRect(x: item.globalCenter.x - width / 2, y: image.maxY + 4, width: width, height: height)
    case .right:
        label = CGRect(x: image.maxX + 6, y: item.globalCenter.y - height / 2, width: width, height: height)
    }
    return (image, label)
}

/// Rects for the items whose centre sits on `screen`, in screen-local pixels.
public func iconRects(layout: IconLayout, screen: ScreenGeometry, measure: TextMeasure) -> [IconRect] {
    layout.items.compactMap { item in
        guard screen.frame.contains(item.globalCenter) else { return nil }
        let r = iconRectInPoints(item: item, options: layout.options, measure: measure)
        return IconRect(
            itemID: item.id,
            image: toLocalPixels(r.image, screen: screen),
            label: toLocalPixels(r.label, screen: screen)
        )
    }
}

public func toLocalPixels(_ r: CGRect, screen: ScreenGeometry) -> CGRect {
    CGRect(
        x: (r.minX - screen.frame.minX) * screen.scale,
        y: (r.minY - screen.frame.minY) * screen.scale,
        width: r.width * screen.scale,
        height: r.height * screen.scale
    )
}

public struct ScreenAssignment: Hashable, Sendable {
    public var byScreen: [UUID: [IconRect]]
    public var unplaced: [DesktopItem]
    public var placedCount: Int { byScreen.values.reduce(0) { $0 + $1.count } }
}

/// Places each item on the display that contains its centre. Items outside
/// every display are returned as unplaced, never clamped to an edge.
public func assignToScreens(_ layout: IconLayout, screens: [ScreenGeometry], measure: TextMeasure) -> ScreenAssignment {
    var byScreen: [UUID: [IconRect]] = [:]
    for screen in screens { byScreen[screen.displayUUID] = [] }
    var unplaced: [DesktopItem] = []
    for item in layout.items {
        guard let screen = screens.first(where: { $0.frame.contains(item.globalCenter) }) else {
            unplaced.append(item)
            continue
        }
        let r = iconRectInPoints(item: item, options: layout.options, measure: measure)
        byScreen[screen.displayUUID, default: []].append(IconRect(
            itemID: item.id,
            image: toLocalPixels(r.image, screen: screen),
            label: toLocalPixels(r.label, screen: screen)
        ))
    }
    return ScreenAssignment(byScreen: byScreen, unplaced: unplaced)
}

// MARK: - Hash and diff

/// FNV-1a, stable across launches (unlike `Hasher`).
public struct StableHasher: Sendable {
    public private(set) var value: UInt64 = 0xcbf2_9ce4_8422_2325

    public init() {}

    public mutating func combine(_ s: String) {
        for b in s.utf8 { combineByte(b) }
        combineByte(0)
    }

    public mutating func combine(_ v: Int64) {
        var x = UInt64(bitPattern: v)
        for _ in 0..<8 {
            combineByte(UInt8(x & 0xff))
            x >>= 8
        }
    }

    private mutating func combineByte(_ b: UInt8) {
        value ^= UInt64(b)
        value &*= 0x0000_0100_0000_01b3
    }
}

/// Stable hash of names, kinds, positions (to 0.5 pt), modification days and view options. `readAt` is excluded.
public func layoutHash(_ layout: IconLayout) -> UInt64 {
    var h = StableHasher()
    h.combine(Int64(layout.options.iconSize * 2))
    h.combine(Int64(layout.options.textSize * 2))
    h.combine(layout.options.labelPosition.rawValue)
    for item in layout.items.sorted(by: { $0.id < $1.id }) {
        h.combine(item.id)
        h.combine(item.displayName)
        h.combine(Int64((item.globalCenter.x * 2).rounded()))
        h.combine(Int64((item.globalCenter.y * 2).rounded()))
        // By the day: moss and bottles follow file age, not every save.
        if let m = item.modified { h.combine(Int64((m.timeIntervalSince1970 / 86_400).rounded(.down))) }
    }
    return h.value
}

/// Grow, sink and move transitions per item, sorted by id for determinism.
public func diffLayouts(old: IconLayout, new: IconLayout) -> [Transition] {
    var oldByID: [String: DesktopItem] = [:]
    for item in old.items { oldByID[item.id] = item }
    var newByID: [String: DesktopItem] = [:]
    for item in new.items { newByID[item.id] = item }

    var result: [Transition] = []
    for id in Set(oldByID.keys).union(newByID.keys).sorted() {
        switch (oldByID[id], newByID[id]) {
        case (nil, .some):
            result.append(.grow(id: id))
        case (.some, nil):
            result.append(.sink(id: id))
        case let (.some(a), .some(b)):
            if hypot(a.globalCenter.x - b.globalCenter.x, a.globalCenter.y - b.globalCenter.y) > 0.5 {
                result.append(.move(id: id, from: a.globalCenter, to: b.globalCenter))
            }
        default:
            break
        }
    }
    return result
}

// MARK: - Rect cap

/// Above `maxCount` rects, merges them into grid cells (64 pt, doubling until
/// the count fits). Every input rect stays covered by some output rect.
public func capRects(_ rects: [CGRect], maxCount: Int = 512, cellPixels: CGFloat) -> [CGRect] {
    guard rects.count > maxCount, cellPixels > 0 else { return rects }
    var cell = cellPixels
    while true {
        var cells = Set<SIMDPair>()
        for r in rects {
            let x0 = Int((r.minX / cell).rounded(.down)), x1 = Int(((r.maxX - 0.001) / cell).rounded(.down))
            let y0 = Int((r.minY / cell).rounded(.down)), y1 = Int(((r.maxY - 0.001) / cell).rounded(.down))
            for x in x0...max(x0, x1) {
                for y in y0...max(y0, y1) { cells.insert(SIMDPair(x: x, y: y)) }
            }
        }
        if cells.count <= maxCount {
            return cells.sorted { ($0.y, $0.x) < ($1.y, $1.x) }.map {
                CGRect(x: CGFloat($0.x) * cell, y: CGFloat($0.y) * cell, width: cell, height: cell)
            }
        }
        cell *= 2
    }
}

struct SIMDPair: Hashable {
    var x: Int
    var y: Int
}

@inlinable
func clamp<T: Comparable>(_ v: T, _ lo: T, _ hi: T) -> T { min(max(v, lo), hi) }
