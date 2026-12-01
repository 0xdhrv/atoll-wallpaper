import Foundation

/// The sync state machine: what the menu shows after each Finder read.
/// Paused and Off are applied on top by the app (`displayState`), because they don't come from a read.
public func syncState(previous: SyncState, result: ReadOutcome, now: Date) -> SyncState {
    switch result {
    case .started:
        switch previous {
        case .firstRun, .permissionNeeded: return .loading
        default: return previous
        }
    case let .layout(layout, placed):
        let total = layout.items.count
        if total == 0 { return .noInput(at: layout.readAt) }
        if placed < total { return .partial(placed: placed, total: total, at: layout.readAt) }
        return .complete(count: total, at: layout.readAt)
    case .failed(.permissionDenied):
        return .permissionNeeded
    case .failed:
        if let last = previous.lastGoodRead { return .stale(since: last) }
        if case .permissionNeeded = previous { return .permissionNeeded }
        return .loading
    }
}

/// Composes the sync state with the app-level Off and Paused conditions.
public func displayState(sync: SyncState, isOff: Bool, pause: PauseReason?) -> SyncState {
    if isOff { return .off }
    switch sync {
    case .firstRun, .permissionNeeded: return sync
    default: break
    }
    if let pause { return .paused(reason: pause) }
    return sync
}

public func relativeTime(from date: Date, now: Date) -> String {
    let seconds = max(0, now.timeIntervalSince(date))
    if seconds < 60 { return "just now" }
    let minutes = Int(seconds / 60)
    if minutes < 60 { return "\(minutes) min ago" }
    let hours = minutes / 60
    if hours < 24 { return hours == 1 ? "1 hour ago" : "\(hours) hours ago" }
    let days = hours / 24
    return days == 1 ? "1 day ago" : "\(days) days ago"
}

/// Exact menu copy for each state.
public func statusLine(_ state: SyncState, now: Date = Date()) -> String {
    switch state {
    case .firstRun: return "Set up Atoll…"
    case .loading: return "Reading your desktop…"
    case let .complete(count, at):
        return "Synced \(relativeTime(from: at, now: now)) · \(count) \(count == 1 ? "icon" : "icons")"
    case let .partial(placed, total, _):
        return "Synced · \(placed) of \(total) icons placed"
    case let .stale(since):
        return "Last synced \(relativeTime(from: since, now: now))"
    case .permissionNeeded: return "Finder access needed"
    case .noInput: return "No icons on the desktop"
    case let .paused(reason):
        switch reason {
        case .lowPower: return "Paused · Low Power Mode"
        case .battery: return "Paused · On battery"
        case .thermal: return "Paused · Mac is warm"
        case .user: return "Paused · By you"
        }
    case .off: return "Wallpaper off"
    }
}

/// Copy for the settings side panel, when the state needs explaining.
public func panelMessage(_ state: SyncState, generator: GeneratorKind) -> String? {
    switch state {
    case let .partial(placed, total, _):
        let off = total - placed
        return off == 1
            ? "1 item is off-screen, so it doesn't get land."
            : "\(off) items are off-screen, so they don't get land."
    case .stale:
        return "Finder didn't answer. Showing your last known layout."
    case .permissionNeeded:
        return "Atoll can't see where your icons are. Allow Atoll under Privacy & Security → Automation → Finder."
    case .noInput:
        switch generator {
        case .canopy:
            return "Your desktop is empty, so the whole screen is open meadow. Drop a file on the desktop to gather a cloud."
        case .clearing:
            return "Your desktop is empty, so the whole screen is forest. Drop a file on the desktop to open a clearing."
        case .shore:
            return "Your desktop is empty, so the whole screen is open water. Drop a file on the desktop to raise an island."
        }
    default:
        return nil
    }
}
