import AppKit
import AtollCore
import QuartzCore

/// Lets the wallpaper react to the cursor without ever taking a click: host
/// windows ignore the mouse, so this listens to global mouse events (which
/// need no Accessibility permission) and only acts when the cursor is over
/// bare desktop, not over some app's window.
@MainActor
final class CursorTracker {
    private unowned let model: AppModel
    private var monitors: [Any] = []
    private var activation: NSObjectProtocol?
    private var lastMove: Double = 0
    private var pendingTarget: Int64?
    private var pendingMove: Task<Void, Never>?
    private var lastRipple: (point: CGPoint, time: Double, screen: UUID)?
    private var activeScreen: UUID?
    private var windows: [Int64: WindowInfo] = [:]
    /// Show Desktop (or click-wallpaper-to-reveal) is on: windows are slid
    /// aside on screen, but macOS still reports them at their old frames.
    private var revealed = false

    private struct WindowInfo {
        let layer: Int
        let ownerPID: pid_t
    }

    private static let finderID = "com.apple.finder"

    init(model: AppModel) {
        self.model = model
    }

    func start() {
        guard monitors.isEmpty else { return }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak self] event in
            let target = Self.targetWindow(of: event)
            MainActor.assumeIsolated { self?.moved(target: target) }
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] event in
            let target = Self.targetWindow(of: event)
            MainActor.assumeIsolated { self?.clicked(target: target) }
        }) { monitors.append(m) }
        // Any other app coming forward ends a reveal.
        activation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                if id != Self.finderID { self?.revealed = false }
            }
        }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        activation = nil
        pendingMove?.cancel()
        pendingMove = nil
        pendingTarget = nil
        revealed = false
        clearCursor()
    }

    private var canReact: Bool {
        model.interactive && !model.isOff && model.pauseReason == nil
    }

    /// Where the cursor is, as (host, screen-local pixels).
    private func locate() -> (HostWindowController.Host, CGPoint)? {
        let p = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(p, $0.frame, false) }),
              let uuid = screen.displayUUID, let host = model.hosts.hosts[uuid],
              host.renderer.policy == .live else { return nil }
        let f = screen.frame
        let local = CGPoint(x: (p.x - f.minX) * screen.backingScaleFactor, y: (f.maxY - p.y) * screen.backingScaleFactor)
        return (host, local)
    }

    /// The window that will receive this event, as the WindowServer decided
    /// it. Click-through overlays (screen recorders, agent cursors) are
    /// skipped, which a plain hit test of on-screen windows can't do.
    nonisolated private static func targetWindow(of event: NSEvent) -> Int64 {
        event.cgEvent?.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent) ?? 0
    }

    /// Window IDs are not reused within a login session, so answers are cached.
    private func info(_ window: Int64) -> WindowInfo? {
        guard window > 0 else { return nil }
        if let known = windows[window] { return known }
        guard let w = (CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(window)) as? [[String: Any]])?.first
        else { return nil }
        let found = WindowInfo(
            layer: w[kCGWindowLayer as String] as? Int ?? 0,
            ownerPID: pid_t(w[kCGWindowOwnerPID as String] as? Int ?? 0)
        )
        if windows.count > 512 { windows.removeAll() }
        windows[window] = found
        return found
    }

    /// No window, or one below the normal layer (Finder's desktop icons).
    private func isDesktop(_ window: Int64) -> Bool {
        guard let w = info(window) else { return true }
        return w.layer < 0
    }

    /// A Finder browser window: real cover even while the desktop is revealed.
    private func isFinderWindow(_ window: Int64) -> Bool {
        guard let w = info(window), w.layer >= 0 else { return false }
        return NSRunningApplication(processIdentifier: w.ownerPID)?.bundleIdentifier == Self.finderID
    }

    private var finderIsFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.finderID
    }

    private func overDesktop(_ target: Int64) -> Bool {
        isDesktop(target) || (revealed && finderIsFrontmost && !isFinderWindow(target))
    }

    private func moved(target: Int64) {
        // Coalesce bursts without dropping the last move or desktop exit.
        let delay = lastMove + 1.0 / 30 - CACurrentMediaTime()
        if delay <= 0, pendingMove == nil {
            updateCursor(target: target)
            return
        }
        pendingTarget = target
        guard pendingMove == nil else { return }
        pendingMove = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, let target = self.pendingTarget else { return }
            self.pendingMove = nil
            self.pendingTarget = nil
            self.updateCursor(target: target)
        }
    }

    private func updateCursor(target: Int64) {
        let now = CACurrentMediaTime()
        lastMove = now
        guard canReact, overDesktop(target), let (host, local) = locate() else {
            clearCursor()
            return
        }
        if let active = activeScreen, active != host.uuid { clearCursor() }
        activeScreen = host.uuid
        let scene = host.renderer.scene
        scene.cursor = local

        // A small ring trails the cursor across open water or ground.
        let scale = Double(host.geometry.scale)
        let spacing = 28 * scale
        let far = lastRipple.map { $0.screen != host.uuid || hypot(Double($0.point.x - local.x), Double($0.point.y - local.y)) > spacing } ?? true
        let rested = lastRipple.map { now - $0.time > 0.09 } ?? true
        if far, rested, scene.isOpen(at: local) {
            scene.addRipple(at: local, now: now, splash: false)
            lastRipple = (local, now, host.uuid)
        }
        host.renderer.requestFrame()
    }

    private func clicked(target: Int64) {
        guard canReact, let (host, local) = locate() else { return }
        if overDesktop(target) {
            splash(host: host, at: local)
            return
        }
        // While windows are slid aside, macOS still names a window here. If
        // the click brings Finder forward without landing on a Finder window,
        // it hit the desktop.
        guard !isFinderWindow(target) else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard let self, self.canReact, self.finderIsFrontmost else { return }
            self.revealed = true
            self.splash(host: host, at: local)
        }
    }

    /// Clicks on icons belong to Finder; only open space splashes.
    private func splash(host: HostWindowController.Host, at local: CGPoint) {
        guard host.renderer.policy == .live, host.renderer.scene.isOpen(at: local) else { return }
        host.renderer.scene.addRipple(at: local, now: CACurrentMediaTime(), splash: true)
        host.renderer.requestFrame()
    }

    private func clearCursor() {
        guard let uuid = activeScreen else { return }
        model.hosts.hosts[uuid]?.renderer.scene.cursor = nil
        activeScreen = nil
    }
}
