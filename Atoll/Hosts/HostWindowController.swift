import AppKit
import AtollCore
import MetalKit

/// One host window per display, keyed by display UUID (never by index).
@MainActor
final class HostWindowController {
    @MainActor
    final class Host {
        let uuid: UUID
        let window: HostWindow
        let view: MTKView
        let renderer: HostRenderer
        var geometry: ScreenGeometry
        var occlusionObserver: NSObjectProtocol?

        init(uuid: UUID, window: HostWindow, view: MTKView, renderer: HostRenderer, geometry: ScreenGeometry) {
            self.uuid = uuid
            self.window = window
            self.view = view
            self.renderer = renderer
            self.geometry = geometry
        }

        var isVisible: Bool { window.occlusionState.contains(.visible) }
    }

    private(set) var hosts: [UUID: Host] = [:]
    /// Builds a scene for a newly attached display.
    var makeScene: ((ScreenGeometry) -> TerrainScene)?
    /// Fires when any host's occlusion changes.
    var onOcclusionChanged: (() -> Void)?

    var geometries: [ScreenGeometry] { NSScreen.screens.compactMap(\.geometry) }

    var anyVisible: Bool { hosts.values.contains { $0.isVisible } }

    /// Creates, moves or closes hosts to match the current display set.
    func rebuild() {
        var seen = Set<UUID>()
        for screen in NSScreen.screens {
            guard let geometry = screen.geometry else { continue }
            seen.insert(geometry.displayUUID)
            if let host = hosts[geometry.displayUUID] {
                host.window.setFrame(screen.frame, display: true)
                host.geometry = geometry
                host.renderer.scene.setScreen(geometry)
                host.renderer.screenChanged()
                continue
            }
            guard let scene = makeScene?(geometry) else { continue }
            let window = HostWindow(screen: screen)
            let view = MTKView(frame: NSRect(origin: .zero, size: screen.frame.size), device: MetalContext.shared.device)
            view.autoresizingMask = [.width, .height]
            window.contentView = view
            let renderer = HostRenderer(scene: scene)
            renderer.attach(to: view)
            let host = Host(uuid: geometry.displayUUID, window: window, view: view, renderer: renderer, geometry: geometry)
            host.occlusionObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.onOcclusionChanged?() }
            }
            window.orderBack(nil)
            hosts[geometry.displayUUID] = host
        }
        for (uuid, host) in hosts where !seen.contains(uuid) {
            close(host)
            hosts[uuid] = nil
        }
    }

    func closeAll() {
        hosts.values.forEach(close)
        hosts.removeAll()
    }

    private func close(_ host: Host) {
        if let o = host.occlusionObserver { NotificationCenter.default.removeObserver(o) }
        host.renderer.apply(policy: .stopped)
        host.view.delegate = nil
        host.window.orderOut(nil)
        host.window.close()
    }

    func forEach(_ body: (Host) -> Void) { hosts.values.forEach(body) }

    /// The host on the screen that currently has the menu bar's focus.
    var activeHost: Host? {
        if let uuid = NSScreen.main?.displayUUID, let host = hosts[uuid] { return host }
        return hosts.values.first
    }
}
