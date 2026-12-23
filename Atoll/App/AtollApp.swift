import AppKit
import AtollCore
import SwiftUI

@main
struct AtollApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        // `Atoll --mcp` is a stdio bridge for MCP clients: it never shows UI.
        MCPBridge.runIfRequested()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: delegate.model, windows: delegate.windows)
        } label: {
            MenuBarIcon(badge: delegate.model.displayed.needsBadge)
        }
        .menuBarExtraStyle(.menu)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    lazy var windows = WindowManager(model: model)

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if DebugRender.runIfRequested() || DebugRender.runMCPIfRequested(model: model) { return }
        #endif
        NSApp.setActivationPolicy(.accessory)
        model.start()
        if !model.onboarded { windows.showOnboarding() }
        #if DEBUG
        // Shows the welcome again without resetting setup.
        if CommandLine.arguments.contains("--welcome") { windows.showOnboarding() }
        // Opens Settings at launch, for checking the panes.
        if CommandLine.arguments.contains("--settings") { windows.showSettings() }
        #endif
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == "atoll" { model.openSceneLink(url) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        windows.showSettings()
        return false
    }
}

/// The menu bar symbol, with a "!" badge when Stale or Permission needed.
struct MenuBarIcon: View {
    let badge: Bool

    var body: some View {
        Image(nsImage: Self.image(badge: badge))
    }

    static func image(badge: Bool) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        guard let base = NSImage(systemSymbolName: "water.waves", accessibilityDescription: "Atoll")?
            .withSymbolConfiguration(config) else { return NSImage() }
        guard badge else {
            base.isTemplate = true
            return base
        }
        let size = NSSize(width: base.size.width + 6, height: max(base.size.height, 16))
        let image = NSImage(size: size, flipped: false) { rect in
            base.draw(in: NSRect(x: 0, y: (rect.height - base.size.height) / 2, width: base.size.width, height: base.size.height))
            let bang = NSAttributedString(string: "!", attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .heavy),
                .foregroundColor: NSColor.black,
            ])
            bang.draw(at: NSPoint(x: rect.width - 5, y: rect.height - 13))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Atoll needs attention"
        return image
    }
}

/// Settings and onboarding windows. The Dock icon shows only while the
/// settings window is open (LSUIElement otherwise).
@MainActor
final class WindowManager: NSObject, NSWindowDelegate {
    let model: AppModel
    private var settingsWindow: NSWindow?
    private var tabs: NSTabViewController?
    private var onboardingWindow: NSWindow?
    private var keyMonitor: Any?
    private var heldKeys = Set<UInt16>()
    private var typed = ""

    init(model: AppModel) {
        self.model = model
    }

    /// A native preferences window: toolbar tabs, each pane sized to fit.
    func showSettings() {
        if settingsWindow == nil {
            let tabs = NSTabViewController()
            tabs.tabStyle = .toolbar
            tabs.addTabViewItem(pane("General", symbol: "gearshape", GeneralPane(model: model)))
            tabs.addTabViewItem(pane("Scenes", symbol: "photo.on.rectangle", ScenesPane(model: model)))
            tabs.addTabViewItem(pane("Advanced", symbol: "wrench.and.screwdriver", AdvancedPane(model: model)))
            tabs.addTabViewItem(pane("About", symbol: "info.circle", AboutPane(model: model)))
            tabs.selectedTabViewItemIndex = Self.scenesTab
            let window = NSWindow(contentViewController: tabs)
            // Standard macOS settings window: toolbar tabs, fixed size, no resize.
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.toolbarStyle = .preference
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.delegate = self
            window.setContentSize(SettingsLayout.size)
            window.center()
            window.setFrameAutosaveName("AtollSettings")
            self.tabs = tabs
            settingsWindow = window
        }
        NSApp.setActivationPolicy(.regular)
        model.refreshThumbnails()
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        installKeys()
    }

    private static let scenesTab = 1

    /// Every pane is the same size, so switching tabs never resizes the window.
    private func pane<V: View>(_ label: String, symbol: String, _ view: V) -> NSTabViewItem {
        let host = NSHostingController(rootView: view.frame(width: SettingsLayout.size.width, height: SettingsLayout.size.height))
        host.sizingOptions = []
        host.preferredContentSize = SettingsLayout.size
        // The tab controller titles the window from the selected pane ("Untitled" without one).
        host.title = label
        let item = NSTabViewItem(viewController: host)
        item.label = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        return item
    }

    /// First-run welcome. Either button closes it and opens Settings.
    func showOnboarding() {
        if onboardingWindow == nil {
            // A full-size content view under a transparent title bar, at a
            // fixed size: the hosting view fills it and never resizes it.
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: WelcomeView.size),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered, defer: false
            )
            // The window's own content view spans the whole frame, title bar
            // included; the hosting view sits in it at that size and never
            // feeds a size back to the window.
            guard let container = window.contentView else { return }
            let view = WelcomeView(model: model, height: container.bounds.height) { [weak self] in
                self?.onboardingWindow?.close()
                self?.showSettings()
            }
            let host = NSHostingView(rootView: view)
            host.sizingOptions = []
            host.safeAreaRegions = []
            host.frame = container.bounds
            host.autoresizingMask = [.width, .height]
            container.addSubview(host)
            window.title = "Welcome to Atoll"
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.center()
            window.delegate = self
            onboardingWindow = window
        }
        // An accessory app launched from Finder isn't always made active,
        // so bring the window up even if activation is refused.
        NSApp.activate(ignoringOtherApps: true)
        onboardingWindow?.makeKeyAndOrderFront(nil)
        onboardingWindow?.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === settingsWindow {
            NSApp.setActivationPolicy(.accessory)
            model.playMode = false
            typed = ""
        }
        if window === onboardingWindow, !model.onboarded {
            // Closing early still finishes setup; the menu shows "Set up Atoll…" until access is granted.
            onboardingWindow = nil
        }
    }

    /// Keys while Settings is in front:
    /// - Play mode (FR-18): arrows steer the visitor, Esc stops.
    /// - Scenes: 1–9 apply the scene with that number, as in a menu.
    /// - Typing "meow" anywhere brings a cat ashore.
    private func installKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            let keyCode = event.keyCode
            let isDown = event.type == .keyDown
            let isRepeat = isDown && event.isARepeat
            let windowNumber = event.window?.windowNumber
            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
            let plain = event.modifierFlags.intersection([.command, .control, .option]).isEmpty
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self, let window = self.settingsWindow, windowNumber == window.windowNumber else { return false }
                if self.model.playMode, self.steer(keyCode: keyCode, isDown: isDown) { return true }
                guard isDown, !isRepeat, plain, !(window.firstResponder is NSText) else { return false }
                return self.shortcut(chars, sheetOpen: window.attachedSheet != nil)
            }
            return consumed ? nil : event
        }
    }

    private func steer(keyCode: UInt16, isDown: Bool) -> Bool {
        if keyCode == 53, isDown { // Esc ends Play mode
            model.playMode = false
            heldKeys.removeAll()
            return true
        }
        let arrows: Set<UInt16> = [123, 124, 125, 126]
        guard arrows.contains(keyCode) else { return false }
        if isDown { heldKeys.insert(keyCode) } else { heldKeys.remove(keyCode) }
        var v = SIMD2<Double>(0, 0)
        if heldKeys.contains(123) { v.x -= 1 }
        if heldKeys.contains(124) { v.x += 1 }
        if heldKeys.contains(126) { v.y -= 1 }
        if heldKeys.contains(125) { v.y += 1 }
        model.setSteering(v)
        return true
    }

    private func shortcut(_ chars: String, sheetOpen: Bool) -> Bool {
        guard chars.count == 1, let c = chars.first else { return false }
        if c.isLetter {
            typed = String((typed + chars).suffix(4))
            if typed == "meow" {
                typed = ""
                model.meow()
            }
            return false
        }
        typed = ""
        guard !sheetOpen, tabs?.selectedTabViewItemIndex == Self.scenesTab, let n = c.wholeNumberValue, (1...9).contains(n) else { return false }
        let order = model.sceneOrder
        guard n <= order.count else { return false }
        model.selectTheme(order[n - 1].id)
        return true
    }
}
