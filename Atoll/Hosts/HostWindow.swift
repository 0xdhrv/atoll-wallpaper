import AppKit
import AtollCore
import MetalKit

/// Borderless window at desktop level, under Finder's icons, on every Space.
/// It never takes the mouse, so every click still reaches Finder.
final class HostWindow: NSWindow {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        // Never at or above kCGDesktopIconWindowLevel: the terrain would cover
        // the icons and swallow every click on the desktop.
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        assert(level.rawValue < Int(CGWindowLevelForKey(.desktopIconWindow)))
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        ignoresMouseEvents = true
        hasShadow = false
        isOpaque = true
        backgroundColor = .black
        isReleasedWhenClosed = false
        animationBehavior = .none
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
    }

    /// Stable across launches and display rearrangement, unlike the index.
    var displayUUID: UUID? {
        guard let id = displayID, let cf = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        let b = CFUUIDGetUUIDBytes(cf)
        return UUID(uuid: (b.byte0, b.byte1, b.byte2, b.byte3, b.byte4, b.byte5, b.byte6, b.byte7,
                           b.byte8, b.byte9, b.byte10, b.byte11, b.byte12, b.byte13, b.byte14, b.byte15))
    }

    /// This screen in Finder's global space (top-left of the main display, y down).
    var geometry: ScreenGeometry? {
        guard let uuid = displayUUID else { return nil }
        let mainHeight = NSScreen.screens.first?.frame.height ?? frame.height
        return ScreenGeometry(
            displayUUID: uuid,
            frame: ScreenGeometry.flipped(appKitFrame: frame, mainScreenHeight: mainHeight),
            scale: backingScaleFactor
        )
    }
}
