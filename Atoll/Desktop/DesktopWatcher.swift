import AppKit
import CoreServices

/// Owns every FR-02 trigger. macOS sends no notification when an icon moves,
/// so cheap signals each say "ask Finder again" after a short delay.
@MainActor
final class DesktopWatcher {
    enum Trigger: String {
        case fileSystem, mouseUp, volume, finderLaunched, wake, unlock, poll, manual, screens
    }

    /// Called with the trigger and how long to wait before reading.
    var onTrigger: ((Trigger, TimeInterval) -> Void)?
    /// Called when the display set changes (hosts must be rebuilt first).
    var onScreensChanged: (() -> Void)?
    /// Called on sleep/lock (true) and wake/unlock (false).
    var onAsleepChanged: ((Bool) -> Void)?

    private var stream: FSEventStreamRef?
    private var mouseMonitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var pollTimer: Timer?
    private(set) var isAsleep = false
    private var isLocked = false

    /// Whether the global mouse-up monitor installed. If not, the poll runs
    /// every 3 s while Finder is frontmost instead.
    private(set) var mouseMonitorAvailable = false

    func start() {
        startFSEvents()
        startMouseMonitor()
        startNotifications()
        schedulePoll()
    }

    func stop() {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        stream = nil
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers.removeAll()
        distributedObservers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
        distributedObservers.removeAll()
        pollTimer?.invalidate()
        pollTimer = nil
    }

    static var finderIsFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == FinderReader.finderBundleID
    }

    static var leftMouseIsDown: Bool { NSEvent.pressedMouseButtons & 1 != 0 }

    // MARK: - FSEvents on ~/Desktop

    private func startFSEvents() {
        let desktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop").path
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let cPaths = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
            let changed = (0..<count).contains { i in
                DesktopWatcher.isLayoutChange(path: String(cString: cPaths[i]), flags: flags[i])
            }
            guard changed else { return }
            let watcher = Unmanaged<DesktopWatcher>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated {
                watcher.fire(.fileSystem, after: 0.25)
            }
        }
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault, callback, &context, [desktop] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagFileEvents)
        ) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    /// Only items added, removed or renamed directly on the Desktop change the
    /// layout. Metadata, xattr and .DS_Store writes don't: Finder makes those
    /// itself, sometimes in answer to Atoll's own reads, which would loop.
    nonisolated static func isLayoutChange(path: String, flags: FSEventStreamEventFlags) -> Bool {
        let structural = FSEventStreamEventFlags(
            kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved | kFSEventStreamEventFlagItemRenamed
        )
        let rescan = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged)
        if flags & rescan != 0 { return true }
        guard flags & structural != 0 else { return false }
        let url = URL(fileURLWithPath: path)
        guard !url.lastPathComponent.hasPrefix(".") else { return false }
        let desktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop").standardizedFileURL.path
        return url.deletingLastPathComponent().standardizedFileURL.path == desktop
    }

    // MARK: - Mouse-up while Finder is frontmost

    private func startMouseMonitor() {
        // Global mouse monitors don't need the Accessibility permission (only
        // key monitors do). If installation fails, fall back to a faster poll.
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, DesktopWatcher.finderIsFrontmost else { return }
                self.fire(.mouseUp, after: 0.3)
            }
        }
        mouseMonitorAvailable = mouseMonitor != nil
    }

    // MARK: - Workspace notifications

    private func startNotifications() {
        let nc = NSWorkspace.shared.notificationCenter
        // Only the launched app's bundle id crosses into the main actor.
        func on(_ name: Notification.Name, _ body: @escaping @MainActor (String?) -> Void) {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { note in
                let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                MainActor.assumeIsolated { body(bundleID) }
            })
        }
        on(NSWorkspace.didMountNotification) { [weak self] _ in self?.fire(.volume, after: 0.5) }
        on(NSWorkspace.didUnmountNotification) { [weak self] _ in self?.fire(.volume, after: 0.5) }
        on(NSWorkspace.didLaunchApplicationNotification) { [weak self] bundleID in
            if bundleID == FinderReader.finderBundleID { self?.fire(.finderLaunched, after: 1) }
        }
        on(NSWorkspace.didActivateApplicationNotification) { [weak self] _ in self?.schedulePoll() }
        on(NSWorkspace.willSleepNotification) { [weak self] _ in self?.setAsleep(true) }
        on(NSWorkspace.screensDidSleepNotification) { [weak self] _ in self?.setAsleep(true) }
        on(NSWorkspace.didWakeNotification) { [weak self] _ in
            self?.setAsleep(false)
            self?.fire(.wake, after: 0)
        }
        on(NSWorkspace.screensDidWakeNotification) { [weak self] _ in
            self?.setAsleep(false)
            self?.fire(.wake, after: 0)
        }

        let dnc = DistributedNotificationCenter.default()
        distributedObservers.append(dnc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isLocked = true
                self?.setAsleep(true)
            }
        })
        distributedObservers.append(dnc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isLocked = false
                self?.setAsleep(false)
                self?.fire(.unlock, after: 0)
            }
        })

        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onScreensChanged?()
                self?.fire(.screens, after: 0.2)
            }
        })
    }

    private func setAsleep(_ asleep: Bool) {
        let value = asleep || isLocked
        guard value != isAsleep else { return }
        isAsleep = value
        onAsleepChanged?(value)
        schedulePoll()
    }

    // MARK: - Safety poll

    /// Clean Up, Sort By and icon size changes send no signal at all.
    private func schedulePoll() {
        pollTimer?.invalidate()
        pollTimer = nil
        guard !isAsleep else { return }
        let interval: TimeInterval = (!mouseMonitorAvailable && Self.finderIsFrontmost) ? 3 : 10
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isAsleep else { return }
                self.fire(.poll, after: 0)
            }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    func fire(_ trigger: Trigger, after delay: TimeInterval) {
        guard !isAsleep || trigger == .manual else { return }
        onTrigger?(trigger, delay)
    }
}
