import AppKit
import AtollCore
import IOKit.ps
import Observation
import OSLog
import ServiceManagement

let log = Logger(subsystem: "app.atoll.Atoll", category: "sync")

/// Coordinates reading, state, themes, energy and the host windows.
/// A failed read stops at FinderReader; everything downstream keeps drawing
/// the last good layout.
@MainActor
@Observable
final class AppModel {
    // MARK: Observed state

    private(set) var themes: [ThemeDefinition]
    /// Scenes that came from the user's folder rather than the app.
    private(set) var userThemeIDs: Set<String> = []
    private(set) var activeThemeID: String
    /// Theme shown in the settings side panel (Preview changes only this).
    var panelThemeID: String
    private(set) var sync: SyncState = .firstRun
    private(set) var isOff: Bool
    private(set) var layout: IconLayout?
    private(set) var unplacedCount = 0
    private(set) var themeSettings: [String: ThemeSettings] = [:]
    private(set) var thumbnails: [String: NSImage] = [:]
    private(set) var pauseReason: PauseReason?
    private(set) var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    private(set) var isDark = false
    private(set) var lighting: Lighting = .fullDay
    var lightingMode: LightingMode {
        didSet {
            UserDefaults.standard.set(lightingMode.rawValue, forKey: "lightingMode")
            updateLighting(force: true)
        }
    }
    /// Minutes after midnight shown in the live preview, or nil for now.
    var previewMinutes: Double?
    /// The cursor leaves ripples, splashes on click, and wakes visitors and fireflies.
    var interactive: Bool {
        didSet {
            store.set(interactive, "interactive")
            interactive ? cursor.start() : cursor.stop()
        }
    }
    private(set) var onboarded: Bool
    /// Ticks so relative times ("2 min ago") stay current.
    private(set) var clock = Date()
    private(set) var layoutVersion = 0

    var pausedByUser = false { didSet { updatePolicy() } }
    var pauseOnBattery: Bool { didSet { store.set(pauseOnBattery, "pauseOnBattery"); updatePolicy() } }
    var visitorsEnabled: Bool { didSet { store.set(visitorsEnabled, "visitors"); updatePolicy() } }
    var mirrorEnabled: Bool { didSet { store.set(mirrorEnabled, "mirror"); mirrorChanged(oldValue) } }
    var namedIslands: Bool { didSet { store.set(namedIslands, "namedIslands"); applyOptions() } }
    /// Shore scenes read the desktop: landmarks by kind, bridges, ferries, bottles, moss and swell.
    var desktopDetails: Bool {
        didSet {
            guard desktopDetails != oldValue else { return }
            store.set(desktopDetails, "desktopDetails")
            applyOptions()
            refreshThumbnails()
            scheduleMirror()
        }
    }
    var randomMode: Bool { didSet { store.set(randomMode, "randomMode"); scheduleRandom() } }
    /// Isometric view for every scene: raised islands, clouds and trees, and modelled visitors.
    var isometric: Bool {
        didSet {
            guard isometric != oldValue else { return }
            store.set(isometric, "isometric")
            applySettingsNow()
            refreshThumbnails()
            scheduleMirror()
        }
    }
    var randomInterval: RandomInterval { didSet { store.randomInterval = randomInterval; scheduleRandom() } }
    var playMode = false { didSet { if !playMode { setSteering(nil) } } }
    /// The easter egg's feedback line in Settings, cleared after a few seconds.
    private(set) var eggNote: String?
    @ObservationIgnored private var eggTask: Task<Void, Never>?
    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("Atoll: launch at login failed: \(error)")
            }
            loginVersion += 1
        }
    }
    private(set) var loginVersion = 0
    /// Agents may connect over MCP on 127.0.0.1. Off until the user turns it on.
    var mcpEnabled: Bool {
        didSet {
            guard mcpEnabled != oldValue else { return }
            store.set(mcpEnabled, "mcpEnabled")
            mcpEnabled ? startMCP() : stopMCP()
        }
    }
    private(set) var mcpState: MCPServer.State = .stopped

    // MARK: Internals

    @ObservationIgnored private let store = SettingsStore()
    @ObservationIgnored let wallpaper = WallpaperStore()
    @ObservationIgnored private let reader = FinderReader()
    @ObservationIgnored private let watcher = DesktopWatcher()
    @ObservationIgnored let hosts = HostWindowController()
    @ObservationIgnored private var pendingRead: Task<Void, Never>?
    @ObservationIgnored private var readInFlight = false
    @ObservationIgnored private var rereadAfterFlight = false
    @ObservationIgnored private var lastHash: UInt64?
    @ObservationIgnored private var lastApply = Date.distantPast
    @ObservationIgnored private var pendingApply: Task<Void, Never>?
    @ObservationIgnored private var mirrorTask: Task<Void, Never>?
    @ObservationIgnored private var outlineTask: Task<Void, Never>?
    @ObservationIgnored private var randomTimer: Timer?
    @ObservationIgnored private var clockTimer: Timer?
    @ObservationIgnored private var powerSource: CFRunLoopSource?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var appearanceObservation: NSKeyValueObservation?
    @ObservationIgnored private var thumbnailTask: Task<Void, Never>?
    @ObservationIgnored private(set) lazy var cursor = CursorTracker(model: self)
    @ObservationIgnored private var mcpServer: MCPServer?

    static let measure: TextMeasure = { text, size in
        (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size)]).width
    }

    init() {
        let themes = ThemeStore.load()
        self.themes = themes
        let saved = store.activeThemeID
        let active = themes.first { $0.id == saved }?.id ?? themes.first?.id ?? "beach"
        activeThemeID = active
        panelThemeID = active
        isOff = store.bool("isOff", default: false)
        onboarded = store.bool("onboarded", default: false)
        pauseOnBattery = store.bool("pauseOnBattery", default: false)
        visitorsEnabled = store.bool("visitors", default: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        mirrorEnabled = store.bool("mirror", default: false)
        namedIslands = store.bool("namedIslands", default: false)
        desktopDetails = store.bool("desktopDetails", default: true)
        userThemeIDs = ThemeStore.userIDs()
        randomMode = store.bool("randomMode", default: false)
        isometric = store.bool("isometric", default: false)
        randomInterval = store.randomInterval
        lightingMode = UserDefaults.standard.string(forKey: "lightingMode").flatMap(LightingMode.init) ?? .clock
        interactive = store.bool("interactive", default: true)
        mcpEnabled = store.bool("mcpEnabled", default: false)
        for t in themes { themeSettings[t.id] = store.settings(for: t.id) }
    }

    // MARK: - Lifecycle

    func start() {
        isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        lighting = computeLighting()
        wallpaper.captureOriginals()
        hosts.makeScene = { [weak self] geometry in
            self?.makeScene(for: geometry) ?? TerrainScene(screen: geometry, theme: ThemeDefinition.fallback, palette: ThemeDefinition.fallback.palette, settings: .defaults)
        }
        hosts.onOcclusionChanged = { [weak self] in self?.updatePolicy() }
        watcher.onTrigger = { [weak self] trigger, delay in self?.scheduleRead(after: delay, trigger: trigger) }
        watcher.onScreensChanged = { [weak self] in self?.screensChanged() }
        watcher.onAsleepChanged = { [weak self] _ in self?.updatePolicy() }
        observeSystem()
        scheduleRandom()
        clockTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.clock = Date()
                self?.updateLighting()
            }
        }
        if interactive { cursor.start() }
        if mcpEnabled { startMCP() }

        if !isOff && onboarded {
            turnOnInternal()
        } else if !onboarded {
            sync = .firstRun
        } else {
            sync = .off
        }
    }

    var activeTheme: ThemeDefinition { theme(activeThemeID) }

    func theme(_ id: String) -> ThemeDefinition { themes.first { $0.id == id } ?? themes.first ?? .fallback }

    /// A scene's own settings, seen through the app-wide view.
    func settings(for id: String) -> ThemeSettings {
        var s = themeSettings[id] ?? .defaults
        s.iso = isometric
        return s
    }

    func palette(for theme: ThemeDefinition, lighting: Lighting? = nil) -> ThemePalette {
        theme.palette(for: lighting ?? self.lighting)
    }

    // MARK: - Time of day

    /// The light for the current mode and moment.
    func computeLighting(at date: Date = Date()) -> Lighting {
        switch lightingMode {
        case .clock: return AtollCore.lighting(at: date)
        case .appearance: return isDark ? .fullNight : .fullDay
        case .day: return .fullDay
        }
    }

    /// Light for the live preview: the scrubbed time when set, else now.
    var previewLighting: Lighting {
        guard let m = previewMinutes else { return lighting }
        let doy = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 172
        return AtollCore.lighting(minutes: m, dayOfYear: doy)
    }

    /// Re-lights every host when the light has moved. Colours only: no re-bake.
    func updateLighting(force: Bool = false) {
        let next = computeLighting()
        let moved = abs(next.day - lighting.day) + abs(next.night - lighting.night)
            + abs(next.dawn - lighting.dawn) + abs(next.dusk - lighting.dusk)
        guard force || moved > 0.004 else { return }
        lighting = next
        let theme = activeTheme
        let palette = palette(for: theme)
        hosts.forEach { host in
            host.renderer.scene.lighting = next
            host.renderer.scene.setPalette(palette)
            host.renderer.requestFrame()
        }
        layoutVersion += 1
        if force { refreshThumbnails() }
    }

    var displayed: SyncState { displayState(sync: sync, isOff: isOff, pause: pauseReason) }

    var statusText: String { statusLine(displayed, now: clock) }

    // MARK: - Onboarding

    /// Sends the first Apple Event, which triggers the system prompt.
    func requestFinderAccess() async -> Bool {
        let failure = await reader.requestAccess()
        if failure == .permissionDenied {
            sync = .permissionNeeded
            return false
        }
        return failure == nil
    }

    func finishOnboarding() {
        onboarded = true
        store.set(true, "onboarded")
        if !isOff { turnOnInternal() }
    }

    func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Re-check access when Atoll becomes active again.
    func didBecomeActive() {
        if case .permissionNeeded = sync { scheduleRead(after: 0, trigger: .manual) }
    }

    // MARK: - On / off

    func turnOff() {
        isOff = true
        store.set(true, "isOff")
        watcher.stop()
        pendingRead?.cancel()
        mirrorTask?.cancel()
        hosts.closeAll()
        if mirrorEnabled { wallpaper.restoreOriginals() }
    }

    func turnOn() {
        isOff = false
        store.set(false, "isOff")
        turnOnInternal()
    }

    private func turnOnInternal() {
        // A wallpaper the user picked while Atoll was off becomes the new original.
        wallpaper.captureOriginals()
        lastHash = nil
        if sync == .off || sync == .firstRun { sync = .loading }
        hosts.rebuild()
        if let layout { apply(layout, animate: false, force: true) }
        watcher.start()
        updatePolicy()
        scheduleRead(after: 0, trigger: .manual)
    }

    // MARK: - Reading

    func refresh() { scheduleRead(after: 0, trigger: .manual) }

    /// Debounced: triggers within the window coalesce into one read.
    private func scheduleRead(after delay: TimeInterval, trigger: DesktopWatcher.Trigger) {
        guard onboarded, !isOff else { return }
        pendingRead?.cancel()
        pendingRead = Task { [weak self] in
            let wait = max(delay, 0.25)
            try? await Task.sleep(for: .seconds(trigger == .manual ? delay : wait))
            guard !Task.isCancelled else { return }
            await self?.performRead()
        }
    }

    private func performRead() async {
        // Never read while a drag may be in progress.
        if DesktopWatcher.leftMouseIsDown {
            scheduleRead(after: 0.3, trigger: .mouseUp)
            return
        }
        guard !readInFlight else {
            rereadAfterFlight = true
            return
        }
        readInFlight = true
        sync = syncState(previous: sync, result: .started, now: Date())
        let result = await reader.read()
        readInFlight = false
        guard !isOff else { return }
        switch result {
        case let .success(reply):
            let parsed = parseFinderReply(reply, readAt: Date())
            log.info("Finder read: \(reply.names.count) names, \(parsed.items.count) items, hidden: \(reply.desktopHidden ?? false)")
            apply(parsed, animate: true, force: false)
        case let .failure(failure):
            log.error("Finder read failed: \(String(describing: failure), privacy: .public)")
            // Never invent positions: keep the last good layout, frozen.
            sync = syncState(previous: sync, result: .failed(failure), now: Date())
        }
        if rereadAfterFlight {
            rereadAfterFlight = false
            scheduleRead(after: 0.25, trigger: .poll)
        }
    }

    private func apply(_ newLayout: IconLayout, animate: Bool, force: Bool) {
        let geometries = hosts.hosts.values.map(\.geometry)
        let assignment = assignToScreens(newLayout, screens: geometries, measure: Self.measure)
        let hadLayout = layout != nil && lastHash != nil
        sync = syncState(previous: sync, result: .layout(newLayout, placed: assignment.placedCount), now: Date())
        layout = newLayout
        unplacedCount = assignment.unplaced.count

        let hash = layoutHash(newLayout)
        guard force || hash != lastHash else { return }
        lastHash = hash
        layoutVersion += 1

        let now = CACurrentMediaTime()
        let canAnimate = animate && hadLayout && pauseReason == nil && !reduceMotion
        hosts.forEach { host in
            let rects = assignment.byScreen[host.uuid] ?? []
            if !hadLayout {
                // Land fades in on first arrival.
                host.renderer.crossfade(duration: reduceMotion ? 0.15 : 0.6)
            } else if reduceMotion && animate {
                host.renderer.crossfade(duration: 0.15)
            }
            host.renderer.scene.setRects(rects, items: newLayout.items, now: now, animate: canAnimate)
            host.renderer.requestFrame()
        }
        refreshThumbnails()
        scheduleMirror()
    }

    private func screensChanged() {
        guard !isOff else { return }
        hosts.rebuild()
        if let layout { apply(layout, animate: false, force: true) }
        updatePolicy()
    }

    // MARK: - Scenes

    private func makeScene(for geometry: ScreenGeometry) -> TerrainScene {
        let theme = activeTheme
        let scene = TerrainScene(screen: geometry, theme: theme, palette: palette(for: theme), settings: settings(for: theme.id))
        scene.lighting = lighting
        scene.namedIslands = namedIslands
        scene.desktopDetails = desktopDetails
        return scene
    }

    /// A detached scene with the user's layout, for thumbnails, preview and exports.
    func makeOffscreenScene(themeID: String, width: CGFloat? = nil, placeholders: Bool = false, lighting: Lighting? = nil) -> TerrainScene? {
        makeOffscreenScene(theme: theme(themeID), settings: settings(for: themeID), width: width, placeholders: placeholders, lighting: lighting)
    }

    /// Any scene, saved or not, with the given settings. `sampleWhenEmpty`
    /// stands in a tidy desktop when Atoll has no layout yet.
    func makeOffscreenScene(
        theme: ThemeDefinition, settings: ThemeSettings, width: CGFloat? = nil, placeholders: Bool = false,
        lighting: Lighting? = nil, sampleWhenEmpty: Bool = false
    ) -> TerrainScene? {
        guard var geometry = hosts.activeHost?.geometry ?? NSScreen.main?.geometry else { return nil }
        if let width { geometry.scale = width / geometry.frame.width }
        let light = lighting ?? self.lighting
        let scene = TerrainScene(screen: geometry, theme: theme, palette: palette(for: theme, lighting: light), settings: settings)
        scene.lighting = light
        scene.drawPlaceholders = placeholders
        scene.namedIslands = namedIslands && !placeholders
        scene.desktopDetails = desktopDetails
        let source = sampleWhenEmpty && (layout?.items.isEmpty ?? true) ? SceneAuthoring.sampleLayout(screen: geometry) : layout
        if let source {
            let rects = iconRects(layout: source, screen: geometry, measure: Self.measure)
            // Offscreen frames are drawn at small times, so the layout must settle before them.
            scene.setRects(rects, items: source.items, now: 0, animate: false)
        }
        return scene
    }

    // MARK: - Themes

    func selectTheme(_ id: String) {
        guard id != activeThemeID || panelThemeID != id else { return }
        panelThemeID = id
        guard id != activeThemeID else { return }
        activeThemeID = id
        store.activeThemeID = id
        applyTheme(crossfade: reduceMotion ? 0.15 : 1.2)
        scheduleMirror()
    }

    func previewTheme(_ id: String) { panelThemeID = id }

    /// Scenes grouped by generator: the order of the Settings list and of
    /// its 1–9 shortcuts.
    var sceneOrder: [ThemeDefinition] {
        [GeneratorKind.shore, .canopy, .clearing].flatMap { g in themes.filter { $0.generator == g } }
    }

    /// Easter egg: typing "meow" in Settings, or tapping the About icon five
    /// times, brings a cat ashore.
    func meow() {
        let note: String
        if isOff {
            note = "The cat waits for the wallpaper to come back on."
        } else if !visitorsEnabled || !settings(for: activeThemeID).visitors {
            note = "A cat wanted to visit, but visitors are off."
        } else if welcomeCat() {
            note = "A cat came ashore. It'll stay for two minutes."
        } else {
            note = "A cat looked for open space and couldn't find any."
        }
        eggNote = note
        eggTask?.cancel()
        eggTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.eggNote = nil
        }
    }

    @discardableResult
    func welcomeCat() -> Bool {
        let now = CACurrentMediaTime()
        var arrived = false
        hosts.forEach { host in
            if host.renderer.scene.welcomeGuest(.cat, now: now, stay: 120) {
                arrived = true
                host.renderer.requestFrame()
            }
        }
        return arrived
    }

    private func applyTheme(crossfade: Double) {
        let theme = activeTheme
        hosts.forEach { host in
            host.renderer.crossfade(duration: crossfade)
            host.renderer.scene.setTheme(theme, palette: palette(for: theme), settings: settings(for: theme.id))
            host.renderer.scene.syncVisitorSetting()
            host.renderer.requestFrame()
        }
        updatePolicy()
    }

    /// Saves immediately; reaches the desktop at most 10 times a second while dragging.
    func update(_ key: SettingKey, to value: Double, themeID: String) {
        var s = settings(for: themeID)
        s[key] = value
        themeSettings[themeID] = s
        store.set(s, for: themeID)
        guard themeID == activeThemeID else { return }
        pendingApply?.cancel()
        let elapsed = Date().timeIntervalSince(lastApply)
        if elapsed >= 0.1 {
            applySettingsNow()
        } else {
            pendingApply = Task { [weak self] in
                try? await Task.sleep(for: .seconds(0.1 - elapsed))
                guard !Task.isCancelled else { return }
                self?.applySettingsNow()
            }
        }
    }

    /// Called once more on slider release.
    func commitSettings(themeID: String) {
        if themeID == activeThemeID { applySettingsNow() }
        refreshThumbnails(only: themeID)
        scheduleMirror()
    }

    private func applySettingsNow() {
        lastApply = Date()
        let theme = activeTheme
        hosts.forEach { host in
            host.renderer.scene.setTheme(theme, palette: palette(for: theme), settings: settings(for: theme.id))
            host.renderer.scene.syncVisitorSetting()
            host.renderer.requestFrame()
        }
    }

    private func applyOptions() {
        hosts.forEach { host in
            host.renderer.scene.namedIslands = namedIslands
            host.renderer.scene.desktopDetails = desktopDetails
            host.renderer.requestFrame()
        }
    }

    // MARK: - Thumbnails

    func refreshThumbnails(only id: String? = nil) {
        thumbnailTask?.cancel()
        thumbnailTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard let self, !Task.isCancelled else { return }
            for theme in self.themes where id == nil || theme.id == id {
                guard let scene = self.makeOffscreenScene(themeID: theme.id, width: 360),
                      let image = scene.renderImage(time: 12) else { continue }
                self.thumbnails[theme.id] = NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2))
                await Task.yield()
                if Task.isCancelled { return }
            }
        }
    }

    // MARK: - Outlines (FR-08)

    /// Draws each IconRect in red on the desktop for 10 s.
    func showOutlines() {
        guard let layout else { return }
        hosts.forEach { host in
            let rects = iconRects(layout: layout, screen: host.geometry, measure: Self.measure)
            host.renderer.scene.outlines = rects.flatMap { [$0.image, $0.label] }
            host.renderer.requestFrame()
        }
        outlineTask?.cancel()
        outlineTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            self?.hosts.forEach { host in
                host.renderer.scene.outlines = []
                host.renderer.requestFrame()
            }
        }
    }

    // MARK: - Energy (FR-10)

    private func observeSystem() {
        let nc = NotificationCenter.default
        func on(_ name: Notification.Name, _ body: @escaping @MainActor () -> Void) {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { body() }
            })
        }
        on(.NSProcessInfoPowerStateDidChange) { [weak self] in self?.updatePolicy() }
        on(ProcessInfo.thermalStateDidChangeNotification) { [weak self] in self?.updatePolicy() }
        on(NSApplication.didBecomeActiveNotification) { [weak self] in self?.didBecomeActive() }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                self?.updatePolicy()
            }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.randomMode, self.randomInterval == .onWake else { return }
                self.pickRandomTheme()
            }
        })
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor in
                let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                guard let self, dark != self.isDark else { return }
                self.isDark = dark
                if self.lightingMode == .appearance { self.updateLighting(force: true) }
            }
        }
        // Power source changes.
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let model = Unmanaged<AppModel>.fromOpaque(ctx).takeUnretainedValue()
            MainActor.assumeIsolated { model.updatePolicy() }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            powerSource = source
        }
    }

    private static var isOnBattery: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return (type as String) == kIOPMBatteryPowerKey
    }

    func updatePolicy() {
        let thermal = ProcessInfo.processInfo.thermalState
        let reason: PauseReason?
        if pausedByUser {
            reason = .user
        } else if ProcessInfo.processInfo.isLowPowerModeEnabled {
            reason = .lowPower
        } else if thermal == .serious || thermal == .critical {
            reason = .thermal
        } else if pauseOnBattery && Self.isOnBattery {
            reason = .battery
        } else {
            reason = nil
        }
        pauseReason = reason
        let asleep = watcher.isAsleep
        hosts.forEach { host in
            let policy: FramePolicy
            if isOff || asleep || !host.isVisible {
                policy = .stopped
            } else if reason != nil {
                policy = .still
            } else {
                policy = .live
            }
            // Visitors hide in every 0 fps condition.
            let show = visitorsEnabled && policy == .live
            host.renderer.showsVisitors = show
            host.renderer.scene.setVisitorsAllowed(show)
            host.renderer.apply(policy: policy)
        }
    }

    // MARK: - Mirror (FR-13)

    private func mirrorChanged(_ was: Bool) {
        if mirrorEnabled { scheduleMirror() } else if was { wallpaper.restoreOriginals() }
    }

    /// After the layout settles for 5 s, write each screen's frame and set it as the wallpaper.
    private func scheduleMirror() {
        guard mirrorEnabled, !isOff else { return }
        mirrorTask?.cancel()
        mirrorTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, !Task.isCancelled, self.mirrorEnabled, !self.isOff, let layout = self.layout else { return }
            let hash = layoutHash(layout) ^ self.settingsHash()
            for host in self.hosts.hosts.values {
                let scene = self.makeSceneForMirror(host.geometry, layout: layout)
                if let image = scene.renderImage(time: 12) {
                    self.wallpaper.mirror(image, displayUUID: host.uuid, layoutHash: hash)
                }
            }
        }
    }

    private func settingsHash() -> UInt64 {
        var h = StableHasher()
        h.combine(activeThemeID)
        h.combine(lighting.dominant.rawValue)
        if let data = try? JSONEncoder().encode(settings(for: activeThemeID)) {
            h.combine(String(decoding: data, as: UTF8.self))
        }
        return h.value
    }

    private func makeSceneForMirror(_ geometry: ScreenGeometry, layout: IconLayout) -> TerrainScene {
        let scene = makeScene(for: geometry)
        scene.setVisitorsAllowed(false)
        scene.setRects(iconRects(layout: layout, screen: geometry, measure: Self.measure), items: layout.items, now: 0, animate: false)
        return scene
    }

    // MARK: - Random mode (FR-14)

    private func scheduleRandom() {
        randomTimer?.invalidate()
        randomTimer = nil
        guard randomMode, let seconds = randomInterval.seconds else { return }
        let timer = Timer(timeInterval: seconds, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pickRandomTheme() }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        randomTimer = timer
    }

    /// A different P0 or P1 theme, never the current one.
    func pickRandomTheme() {
        let pool = themes.filter { ($0.priority == "P0" || $0.priority == "P1") && $0.id != activeThemeID }
        guard let next = pool.randomElement() else { return }
        selectTheme(next.id)
    }

    // MARK: - Shared scenes

    /// Re-reads the bundled and user scenes, keeping the active one when it still exists.
    func reloadThemes(select id: String? = nil) {
        themes = ThemeStore.load()
        userThemeIDs = ThemeStore.userIDs()
        for t in themes where themeSettings[t.id] == nil { themeSettings[t.id] = store.settings(for: t.id) }
        let target = id ?? activeThemeID
        let next = themes.first { $0.id == target }?.id ?? themes.first?.id ?? "beach"
        panelThemeID = next
        if next != activeThemeID {
            activeThemeID = next
            store.activeThemeID = next
        }
        applyTheme(crossfade: reduceMotion ? 0.15 : 0.8)
        refreshThumbnails()
        scheduleMirror()
    }

    func openScenesFolder() {
        try? FileManager.default.createDirectory(at: ThemeStore.userDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(ThemeStore.userDirectory)
    }

    /// Copies an atoll://scene link that adds this scene on another Mac.
    func copyShareLink(themeID: String) {
        guard let url = encodeSceneLink(theme(themeID)) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
    }

    /// atoll://scene?c=… from the Scene Lab or a friend: asks, then saves and shows it.
    func openSceneLink(_ url: URL) {
        NSApp.activate(ignoringOtherApps: true)
        switch decodeSceneLink(url) {
        case let .failure(error):
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "This scene link can't be added"
            switch error {
            case .notASceneLink, .unreadable: alert.informativeText = "The link is incomplete or damaged."
            case .badID: alert.informativeText = "Its id must use lowercase letters, digits and dashes only."
            case let .illegible(contrast):
                alert.informativeText = String(format: "Filenames would be hard to read on it: its sand reaches %.1f:1 against white labels, and Atoll needs 4.5:1.", contrast)
            }
            alert.runModal()
        case let .success(theme):
            let alert = NSAlert()
            alert.messageText = "Add the scene “\(theme.name)”?"
            var info = "It's saved to Application Support › Atoll › Themes, where you can remove it later."
            if themes.contains(where: { $0.id == theme.id }) {
                info = "It replaces the scene with the same id, “\(self.theme(theme.id).name)”. " + info
            }
            alert.informativeText = info
            alert.addButton(withTitle: "Add and Show")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            do {
                try ThemeStore.save(theme)
                reloadThemes(select: theme.id)
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }

    // MARK: - MCP

    /// Port of the MCP endpoint; `defaults write app.atoll.Atoll mcpPort <n>` moves it.
    nonisolated static var mcpPort: UInt16 {
        let saved = UserDefaults.standard.integer(forKey: "mcpPort")
        return (1024...65535).contains(saved) ? UInt16(saved) : 47_823
    }

    nonisolated static var mcpURL: String { "http://127.0.0.1:\(mcpPort)/mcp" }

    private func startMCP() {
        guard mcpServer == nil else { return }
        let server = MCPServer(port: Self.mcpPort, dispatcher: makeMCPDispatcher(model: self))
        server.onStateChange = { [weak self] state in self?.mcpState = state }
        mcpServer = server
        server.start()
    }

    private func stopMCP() {
        mcpServer?.stop()
        mcpServer = nil
        mcpState = .stopped
    }

    // MARK: - Play mode (FR-18)

    func setSteering(_ v: SIMD2<Double>?) {
        hosts.forEach { $0.renderer.scene.steering = v }
    }
}

extension ThemeDefinition {
    static let fallback = ThemeDefinition(
        id: "beach", name: "Beach", generator: .shore,
        palette: ThemePalette(
            plate: RGB(hex: "#8E6F45")!, edge: RGB(hex: "#C2A77A")!, line: RGB(hex: "#F6FAF8")!,
            near: RGB(hex: "#7ED8D2")!, far: RGB(hex: "#1FA2B5")!, accent: .white, shadow: RGB(hex: "#0F6170")!
        ),
        visitor: .kayak
    )
}
