import CoreGraphics
import Foundation

// MARK: - Desktop items

public enum ItemKind: String, Codable, Hashable, Sendable {
    case file, folder, app, disk, alias
}

/// One item Finder reports on the desktop.
public struct DesktopItem: Codable, Hashable, Sendable {
    /// Finder's `name` (stable identity, includes the extension).
    public var name: String
    /// Finder's `displayed name` (what the label shows; may hide the extension).
    public var displayName: String
    public var kind: ItemKind
    /// Centre of the icon image, in global points: origin at the top-left of
    /// the main display, y pointing down.
    public var globalCenter: CGPoint
    /// Finder's `modification date`, when it answered one.
    public var modified: Date?

    public init(name: String, displayName: String? = nil, kind: ItemKind, globalCenter: CGPoint, modified: Date? = nil) {
        self.name = name
        self.displayName = displayName ?? name
        self.kind = kind
        self.globalCenter = globalCenter
        self.modified = modified
    }

    /// Identity across reads. Disks and files can share a name, so the kind is part of it.
    public var id: String { "\(kind.rawValue):\(name)" }
}

public enum LabelPosition: String, Codable, Hashable, Sendable {
    case bottom, right
}

public struct IconViewOptions: Codable, Hashable, Sendable {
    public var iconSize: CGFloat
    public var textSize: CGFloat
    public var labelPosition: LabelPosition

    public init(iconSize: CGFloat, textSize: CGFloat, labelPosition: LabelPosition) {
        self.iconSize = iconSize
        self.textSize = textSize
        self.labelPosition = labelPosition
    }

    public static let finderDefault = IconViewOptions(iconSize: 64, textSize: 12, labelPosition: .bottom)
}

public struct IconLayout: Codable, Hashable, Sendable {
    public var items: [DesktopItem]
    public var options: IconViewOptions
    /// When Finder answered. The status line's time always comes from here.
    public var readAt: Date

    public init(items: [DesktopItem], options: IconViewOptions, readAt: Date) {
        self.items = items
        self.options = options
        self.readAt = readAt
    }

    public static func empty(readAt: Date) -> IconLayout {
        IconLayout(items: [], options: .finderDefault, readAt: readAt)
    }
}

// MARK: - Screens and rects

public struct ScreenGeometry: Hashable, Sendable {
    public var displayUUID: UUID
    /// Frame in global points, same space as `DesktopItem.globalCenter`
    /// (top-left of the main display, y down).
    public var frame: CGRect
    public var scale: CGFloat

    public init(displayUUID: UUID, frame: CGRect, scale: CGFloat) {
        self.displayUUID = displayUUID
        self.frame = frame
        self.scale = scale
    }

    public var pixelSize: CGSize {
        CGSize(width: (frame.width * scale).rounded(), height: (frame.height * scale).rounded())
    }

    /// Converts a frame from AppKit's global space (bottom-left of the main
    /// display, y up) into the y-down space Finder uses.
    public static func flipped(appKitFrame f: CGRect, mainScreenHeight: CGFloat) -> CGRect {
        CGRect(x: f.minX, y: mainScreenHeight - f.maxY, width: f.width, height: f.height)
    }
}

/// Screen-local pixel rects (origin top-left, y down) for one desktop item.
public struct IconRect: Hashable, Sendable {
    public var itemID: String
    public var image: CGRect
    public var label: CGRect

    public init(itemID: String, image: CGRect, label: CGRect) {
        self.itemID = itemID
        self.image = image
        self.label = label
    }

    public var bounds: CGRect { image.union(label) }
}

// MARK: - Transitions

public enum Transition: Hashable, Sendable {
    case grow(id: String)
    case sink(id: String)
    case move(id: String, from: CGPoint, to: CGPoint)
}

// MARK: - Sync state

public enum PauseReason: String, Hashable, Sendable {
    case lowPower, battery, thermal, user
}

public enum ReadFailure: Error, Hashable, Sendable {
    case permissionDenied
    case timeout
    case finderNotRunning
    case other(Int)
}

public enum ReadOutcome: Hashable, Sendable {
    case started
    /// A successful read. `placed` counts items that landed on some display.
    case layout(IconLayout, placed: Int)
    case failed(ReadFailure)
}

public enum SyncState: Hashable, Sendable {
    case firstRun
    case loading
    case complete(count: Int, at: Date)
    case partial(placed: Int, total: Int, at: Date)
    /// `since` is the last successful read, never the last frame.
    case stale(since: Date)
    case permissionNeeded
    case noInput(at: Date)
    case paused(reason: PauseReason)
    case off

    /// Time of the last good read, when there is one.
    public var lastGoodRead: Date? {
        switch self {
        case let .complete(_, at), let .partial(_, _, at), let .noInput(at): return at
        case let .stale(since): return since
        default: return nil
        }
    }

    /// The menu bar icon carries a "!" badge in these states.
    public var needsBadge: Bool {
        switch self {
        case .stale, .permissionNeeded: return true
        default: return false
        }
    }
}
