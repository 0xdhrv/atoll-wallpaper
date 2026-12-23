import AtollCore
import MetalKit
import QuartzCore

/// How often a host draws (FR-10).
enum FramePolicy: Equatable {
    /// 30 fps settled, 60 fps during a transition.
    case live
    /// 0 fps: one static frame, redrawn only on change, with no transition.
    case still
    /// Nothing at all: occluded, locked, display asleep, or off.
    case stopped
}

/// Drives one MTKView: draws the scene into an offscreen texture, then
/// presents it with an optional crossfade from the previous frame.
@MainActor
final class HostRenderer: NSObject, MTKViewDelegate {
    private let ctx = MetalContext.shared
    let scene: TerrainScene
    weak var view: MTKView?

    private var current: MTLTexture?
    private var previous: MTLTexture?
    private var fadeStart: Double = 0
    private var fadeDuration: Double = 0
    private var lastFrame: Double = 0
    private var pendingWhileStopped = false
    /// The pixel-art step on screen; nil when the next frame must draw.
    private var shownBeat: Double?

    private(set) var policy: FramePolicy = .live
    var showsVisitors = true
    /// Called after a settled frame was drawn (mirroring waits on this).
    var onSettledFrame: (() -> Void)?

    init(scene: TerrainScene) {
        self.scene = scene
        super.init()
    }

    func attach(to view: MTKView) {
        self.view = view
        view.device = ctx.device
        view.delegate = self
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.autoResizeDrawable = false
        view.drawableSize = scene.pixelSize
        view.preferredFramesPerSecond = 30
        view.layer?.isOpaque = true
        allocate()
        apply(policy: policy)
    }

    private func allocate() {
        let size = scene.pixelSize
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(size.width), height: Int(size.height), mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        current = ctx.device.makeTexture(descriptor: d)
        previous = ctx.device.makeTexture(descriptor: d)
        view?.drawableSize = size
        shownBeat = nil
    }

    func screenChanged() {
        if let current, current.width != Int(scene.pixelSize.width) || current.height != Int(scene.pixelSize.height) {
            allocate()
        }
        requestFrame()
    }

    // MARK: - Policy

    func apply(policy: FramePolicy) {
        let old = self.policy
        self.policy = policy
        shownBeat = nil
        guard let view else { return }
        switch policy {
        case .live:
            view.enableSetNeedsDisplay = false
            view.isPaused = false
            lastFrame = CACurrentMediaTime()
            if old != .live { scene.respawnVisitorsIfNeeded(show: showsVisitors) }
        case .still:
            view.isPaused = true
            view.enableSetNeedsDisplay = true
            scene.finishTransitions(now: CACurrentMediaTime())
            view.needsDisplay = true
        case .stopped:
            view.isPaused = true
            view.enableSetNeedsDisplay = true
        }
        if old == .stopped, policy != .stopped, pendingWhileStopped {
            pendingWhileStopped = false
            view.needsDisplay = true
        }
    }

    /// Something changed. Live hosts pick it up on their next frame.
    func requestFrame() {
        shownBeat = nil
        switch policy {
        case .live:
            if let view, view.isPaused == false { return }
            view?.needsDisplay = true
        case .still:
            view?.needsDisplay = true
        case .stopped:
            pendingWhileStopped = true
        }
    }

    /// Crossfades from what is on screen now (theme change 1.2 s, Reduce
    /// Motion 150 ms). The previous frame stays frozen during the fade.
    func crossfade(duration: Double) {
        guard let current, let previous, let cb = ctx.queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() else { return }
        blit.copy(from: current, to: previous)
        blit.endEncoding()
        cb.commit()
        fadeStart = CACurrentMediaTime()
        fadeDuration = policy == .live ? duration : 0
        requestFrame()
    }

    var isBusy: Bool {
        let now = CACurrentMediaTime()
        return scene.isAnimating(at: now) || now - fadeStart < fadeDuration
    }

    // MARK: - MTKViewDelegate

    nonisolated func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    nonisolated func draw(in view: MTKView) {
        MainActor.assumeIsolated { self.render(in: view) }
    }

    private func render(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = min(0.1, now - lastFrame)
        lastFrame = now
        let live = policy == .live

        // 60 fps only while land is moving.
        let busy = isBusy
        if live { view.preferredFramesPerSecond = scene.isAnimating(at: now) ? 60 : 30 }
        if live, showsVisitors { scene.stepVisitors(dt: dt) }

        // Pixel art moves in steps: most frames repeat the one on screen.
        let beat = live && !busy && fadeDuration == 0 ? scene.heldBeat(at: now) : nil
        if let beat, beat == shownBeat {
            onSettledFrame?()
            return
        }

        guard let current, let previous, let drawable = view.currentDrawable,
              let cb = ctx.queue.makeCommandBuffer() else { return }
        scene.encode(into: current, commandBuffer: cb, time: now, animateWater: live)
        shownBeat = beat

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        if let enc = cb.makeRenderCommandEncoder(descriptor: pass) {
            var u = PresentUniforms(
                fade: fadeDuration > 0 ? Float(min(1, (now - fadeStart) / fadeDuration)) : 1,
                cellPx: scene.pixelCellPixels
            )
            enc.setRenderPipelineState(ctx.present)
            enc.setFragmentTexture(current, index: 0)
            enc.setFragmentTexture(previous, index: 1)
            enc.setFragmentBytes(&u, length: MemoryLayout<PresentUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }
        cb.present(drawable)
        cb.commit()

        if !busy {
            fadeDuration = 0
            onSettledFrame?()
        } else if !live {
            // Still frames finish their fade without a display link.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 30) { [weak self] in self?.view?.needsDisplay = true }
        }
    }
}

extension TerrainScene {
    func respawnVisitorsIfNeeded(show: Bool) {
        setVisitorsAllowed(show)
    }
}
