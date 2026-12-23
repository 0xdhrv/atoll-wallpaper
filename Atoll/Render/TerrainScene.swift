import AppKit
import AtollCore
import Metal
import QuartzCore

/// Everything needed to draw one screen's terrain into a texture: the baked
/// field, the coast detail, visitors and the overlay. Used by host windows,
/// the live preview, thumbnails and exports.
@MainActor
final class TerrainScene {
    private let ctx = MetalContext.shared

    private(set) var screen: ScreenGeometry
    private(set) var theme: ThemeDefinition
    private(set) var palette: ThemePalette
    private(set) var settings: ThemeSettings
    private(set) var params: TerrainParams

    private var animator = TerrainAnimator()
    private(set) var rects: [IconRect] = []
    private var items: [String: DesktopItem] = [:]
    private var itemCount = 0

    private var fieldTex: MTLTexture?
    private var detailTex: MTLTexture?
    /// Pixel art draws here first, one texel per cell.
    private var cellsTex: MTLTexture?
    private var overlayTex: MTLTexture?
    /// Isometric view: coast distance at each world tile's centre.
    private var tilesTex: MTLTexture?
    private var needsBake = true
    private var needsOverlay = true
    private var bakedWhileAnimating = false

    // Foam rings: land rising or sinking, the cursor's wake, clicks.
    struct Ripple {
        var center: CGPoint
        var start: Double
        /// +1 expands, -1 contracts.
        var sign: Float
        /// Start radius in points.
        var base: Float
        var speed: Float = 80
        var life: Double = 1.4
        var strength: Float = 1
    }
    private var ripples: [Ripple] = []
    static let maxRipples = 16

    // Time of day and the cursor.
    var lighting: Lighting = .fullDay
    /// Cursor in screen-local pixels while it is over bare desktop.
    var cursor: CGPoint?

    // Still scenery.
    private(set) var decorations: [Decoration] = []

    // The desktop read into the scene (shore scenes): landmarks by item kind,
    // bridges and ferries between islands, bottles, moss and swell.
    var desktopDetails = true {
        didSet {
            guard oldValue != desktopDetails else { return }
            recomputeParams()
            placeScenery()
        }
    }
    /// The clock the planner judges file age by. Nil is now; renders pin it.
    var clockNow: Date?
    private(set) var features: DesktopFeatures = .none
    private var moss: [MossSource] = []
    private var swell: Double = 0
    /// Steam over land that has just surfaced.
    private var steams: [(center: CGPoint, start: Double)] = []
    /// Screenshots that arrived while running: their bottles drift in.
    private var bottleArrivals: [String: Double] = [:]
    static let steamLife = 2.6
    static let bottleDrift = 8.0

    // Visitors
    private(set) var visitors: [Visitor] = []
    var visitorsAllowed = true
    private var visitorRng = SplitMix64(seed: 1)
    private var visitorFade: Double = 1
    /// Play mode: steering input in -1...1 for the first visitor.
    var steering: SIMD2<Double>?

    // Options
    var namedIslands = false { didSet { if oldValue != namedIslands { needsOverlay = true } } }
    /// Share exports draw neutral squares where icons are, never filenames.
    var drawPlaceholders = false { didSet { if oldValue != drawPlaceholders { needsOverlay = true } } }
    var outlines: [CGRect] = []

    init(screen: ScreenGeometry, theme: ThemeDefinition, palette: ThemePalette, settings: ThemeSettings) {
        self.screen = screen
        self.theme = theme
        self.palette = palette
        self.settings = settings
        self.params = terrainParams(theme: theme, settings: settings, screen: screen, itemCount: 0)
        animator.slideThreshold = 120 * Double(screen.scale)
    }

    var pixelSize: CGSize { screen.pixelSize }

    // MARK: - Inputs

    func setScreen(_ screen: ScreenGeometry) {
        guard screen != self.screen else { return }
        let resized = screen.pixelSize != self.screen.pixelSize
        self.screen = screen
        animator.slideThreshold = 120 * Double(screen.scale)
        recomputeParams()
        if resized { overlayTex = nil }
        needsBake = true
        needsOverlay = true
    }

    func setTheme(_ theme: ThemeDefinition, palette: ThemePalette, settings: ThemeSettings) {
        let themeChanged = theme.id != self.theme.id
        let viewChanged = settings.iso != self.settings.iso || (settings.iso && settings.height != self.settings.height)
        self.theme = theme
        self.palette = palette
        self.settings = settings
        recomputeParams()
        if themeChanged {
            respawnVisitors()
            placeScenery()
        } else if viewChanged {
            // Islands stand somewhere else on screen: move what stands on them.
            placeScenery()
            validateVisitors()
        }
        needsBake = true
        needsOverlay = true
    }

    /// True over open water or ground, clear of every icon and label.
    func isOpen(at p: CGPoint) -> Bool {
        let f = surface(settledShapes())(p) - params.windingAmplitude
        return f > 6 && distanceToRects(p, rects: rects.map(\.bounds), scale: Double(screen.scale)) > VisitorRules.iconClearance
    }

    /// New colours only (time of day): no re-bake, no new visitors.
    func setPalette(_ palette: ThemePalette) {
        self.palette = palette
    }

    /// New rects for this screen. With `animate`, land grows, sinks and slides
    /// over 600 ms; otherwise it jumps.
    func setRects(_ newRects: [IconRect], items: [DesktopItem], now: Double, animate: Bool) {
        if animate {
            addRipples(old: rects, new: newRects, now: now)
            addArrivals(old: rects, new: newRects, items: items, now: now)
        }
        rects = newRects
        self.items = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        itemCount = items.count
        recomputeParams()

        var targets: [(id: String, rect: CGRect)]
        if newRects.count > 512 {
            let cells = capRects(newRects.map(\.bounds), maxCount: 512, cellPixels: 64 * screen.scale)
            targets = cells.map { (id: "cell:\(Int($0.minX)),\(Int($0.minY)),\(Int($0.width))", rect: $0) }
        } else {
            targets = newRects.map { (id: $0.itemID, rect: $0.bounds) }
        }
        animator.setTarget(targets, now: now, animate: animate)
        needsBake = true
        needsOverlay = true
        validateVisitors()
        placeScenery()
    }

    /// Scatters the theme's decorations over the settled layout.
    func placeScenery() {
        planFeatures()
        guard !theme.decorations.isEmpty else {
            decorations = []
            return
        }
        let shapes = settledShapes()
        let params = params
        let area = Double(pixelSize.width * pixelSize.height) / Double(screen.scale * screen.scale)
        let count = max(4, min(28, Int(area / 90_000)))
        var h = StableHasher()
        h.combine(theme.id)
        for r in animator.settledRects { h.combine(Int64(r.midX)); h.combine(Int64(r.midY)) }
        decorations = placeDecorations(
            kinds: theme.decorations, count: count, bounds: CGRect(origin: .zero, size: pixelSize),
            rects: rects.map(\.bounds), scale: Double(screen.scale),
            field: surface(shapes),
            amplitude: params.windingAmplitude, seed: h.value
        )
        let scale = Double(screen.scale)
        let landmarks = features.landmarks
        decorations.removeAll { d in
            landmarks.contains { hypot(Double($0.position.x - d.position.x), Double($0.position.y - d.position.y)) < (d.kind.size + $0.kind.size + 4) * scale }
        }
    }

    private var showsDesktopDetails: Bool { desktopDetails && theme.generator == .shore }

    private func landmarkItems() -> [LandmarkItem] {
        rects.compactMap { r in
            guard let item = items[r.itemID] else { return nil }
            return LandmarkItem(id: item.id, kind: item.kind, name: item.name, modified: item.modified, bounds: r.bounds)
        }
    }

    /// Lighthouses, volcanoes, stones, bridges, ferries, bottles and moss for the settled layout.
    private func planFeatures() {
        guard showsDesktopDetails, !rects.isEmpty else {
            features = .none
            moss = []
            return
        }
        let list = landmarkItems()
        let now = clockNow ?? Date()
        features = planDesktopFeatures(
            items: list, bounds: CGRect(origin: .zero, size: pixelSize), scale: Double(screen.scale),
            distance: params.distance, amplitude: params.windingAmplitude, field: surface(settledShapes()), now: now
        )
        // In the isometric view the plate sits on raised tiles: moss stays flat-only.
        moss = iso ? [] : mossSources(items: list, now: now)
    }

    /// New land surfaces with steam; a new screenshot's bottle drifts in from open water.
    private func addArrivals(old: [IconRect], new: [IconRect], items: [DesktopItem], now: Double) {
        guard showsDesktopDetails else { return }
        let had = Set(old.map(\.itemID))
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for r in new where !had.contains(r.itemID) {
            steams.append((CGPoint(x: r.bounds.midX, y: r.image.minY), now))
            if let item = byID[r.itemID], isScreenshot(name: item.name) { bottleArrivals[r.itemID] = now }
        }
        steams = Array(steams.filter { now - $0.start < Self.steamLife }.suffix(8))
        bottleArrivals = bottleArrivals.filter { now - $0.value < Self.bottleDrift }
    }

    private func addRipples(old: [IconRect], new: [IconRect], now: Double) {
        let oldByID = Dictionary(old.map { ($0.itemID, $0.bounds) }, uniquingKeysWith: { a, _ in a })
        let newByID = Dictionary(new.map { ($0.itemID, $0.bounds) }, uniquingKeysWith: { a, _ in a })
        func center(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }
        func base(_ r: CGRect) -> Float { Float(Double(max(r.width, r.height)) / 2 / Double(screen.scale) + params.distance) }
        for (id, r) in newByID {
            if let was = oldByID[id] {
                if hypot(Double(was.midX - r.midX), Double(was.midY - r.midY)) >= animator.slideThreshold {
                    ripples.append(Ripple(center: center(was), start: now, sign: -1, base: base(was)))
                    ripples.append(Ripple(center: center(r), start: now, sign: 1, base: base(r)))
                }
            } else {
                ripples.append(Ripple(center: center(r), start: now, sign: 1, base: base(r)))
            }
        }
        for (id, r) in oldByID where newByID[id] == nil {
            ripples.append(Ripple(center: center(r), start: now, sign: -1, base: base(r)))
        }
        ripples = Array(ripples.filter { now - $0.start < $0.life }.suffix(Self.maxRipples))
    }

    /// Interaction: a small ring trailing the cursor, or a splash on click.
    func addRipple(at p: CGPoint, now: Double, splash: Bool) {
        let r = splash
            ? Ripple(center: p, start: now, sign: 1, base: 4, speed: 110, life: 1.6, strength: 1)
            : Ripple(center: p, start: now, sign: 1, base: 2, speed: 36, life: 0.9, strength: 0.55)
        ripples = Array((ripples.filter { now - $0.start < $0.life } + [r]).suffix(Self.maxRipples))
    }

    func finishTransitions(now: Double) {
        ripples.removeAll()
        steams.removeAll()
        bottleArrivals.removeAll()
        animator.finishAll(now: now)
        needsBake = true
    }

    func isAnimating(at now: Double) -> Bool {
        animator.isAnimating(at: now) || ripples.contains { now - $0.start < $0.life }
            || steams.contains { now - $0.start < Self.steamLife }
    }

    private func recomputeParams() {
        params = terrainParams(theme: theme, settings: settings, screen: screen, itemCount: itemCount)
        swell = showsDesktopDetails ? clutterSwell(itemCount: itemCount) : 0
    }

    // MARK: - Textures

    /// Pixels per texel of the coast and, in pixel art, of the picture: one
    /// texel per cell, since every pixel of a cell looks the same.
    private var texelPixels: Double { pixelCellPixels > 0 ? Double(pixelCellPixels) : 1 }
    /// Pixels per texel of the coarse coast field.
    private var fieldTexelPixels: Double { max(4, texelPixels) }

    /// Makes the textures the screen size and pixel size call for.
    private func prepareTextures() {
        func fit(_ texture: inout MTLTexture?, texel: Double, format: MTLPixelFormat, usage: MTLTextureUsage) -> Bool {
            let w = max(1, Int((Double(pixelSize.width) / texel).rounded(.up)))
            let h = max(1, Int((Double(pixelSize.height) / texel).rounded(.up)))
            if let texture, texture.width == w, texture.height == h { return false }
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
            d.usage = usage
            d.storageMode = .private
            texture = ctx.device.makeTexture(descriptor: d)
            return true
        }
        let field = fit(&fieldTex, texel: fieldTexelPixels, format: .r16Float, usage: [.shaderRead, .shaderWrite])
        let detail = fit(&detailTex, texel: texelPixels, format: .r16Float, usage: [.shaderRead, .shaderWrite])
        if field || detail { needsBake = true }
        if texelPixels > 1 {
            _ = fit(&cellsTex, texel: texelPixels, format: ctx.sceneFormat, usage: [.renderTarget, .shaderRead])
        } else {
            cellsTex = nil
        }
    }

    // MARK: - Encoding

    /// The 8 fps step a pixel-art scene is on: every frame within one step
    /// looks the same, so it need not be drawn again. Nil while something
    /// has to move on every frame.
    func heldBeat(at time: Double) -> Double? {
        guard texelPixels > 1, steering == nil, !needsBake, !needsOverlay, !bakedWhileAnimating, !isAnimating(at: time) else { return nil }
        return Self.beat(time)
    }

    private static func beat(_ time: Double) -> Double { (time * 8).rounded(.down) / 8 }

    /// Draws the scene into `target` (same pixel size as the screen).
    func encode(into target: MTLTexture, commandBuffer: MTLCommandBuffer, time: Double, animateWater: Bool) {
        let animating = animator.isAnimating(at: time)
        ripples.removeAll { time - $0.start >= $0.life }
        prepareTextures()
        if needsBake || animating || bakedWhileAnimating {
            bake(commandBuffer: commandBuffer, time: time)
            bakedWhileAnimating = animating
            needsBake = false
            if !animating { animator.prune(now: time) }
        }
        if needsOverlay && !animating {
            rebuildOverlay(time: time)
            needsOverlay = false
        }

        func pass(_ texture: MTLTexture) -> MTLRenderCommandEncoder? {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = texture
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            return commandBuffer.makeRenderCommandEncoder(descriptor: pass)
        }
        guard let detailTex, var enc = pass(cellsTex ?? target) else { return }

        var u = compositeUniforms(time: time, animate: animateWater)
        // Pixel art gets the overlay while it is blown up, so text stays sharp.
        if cellsTex != nil { u.hasOverlay = 0 }
        enc.setRenderPipelineState(ctx.composite)
        enc.setFragmentTexture(detailTex, index: 0)
        enc.setFragmentTexture(overlayTex ?? detailTex, index: 1)
        enc.setFragmentTexture(iso ? (tilesTex ?? detailTex) : detailTex, index: 2)
        enc.setFragmentBytes(&u, length: MemoryLayout<CompositeUniforms>.stride, index: 0)
        var gpuRipples = ripples.map {
            RippleGPU(center: SIMD2(Float($0.center.x), Float($0.center.y)), age: Float(max(0, time - $0.start)),
                      sign: $0.sign, base: $0.base, speed: $0.speed, life: Float($0.life), strength: $0.strength)
        }
        if gpuRipples.isEmpty { gpuRipples = [RippleGPU(center: .zero, age: 99, sign: 1, base: 0, speed: 0, life: 1, strength: 0)] }
        enc.setFragmentBytes(&gpuRipples, length: MemoryLayout<RippleGPU>.stride * gpuRipples.count, index: 1)
        let scale = Double(screen.scale)
        var gpuMoss = moss.map {
            MossGPU(center: SIMD2(Float($0.center.x), Float($0.center.y)),
                    halfSize: SIMD2(Float($0.halfSize.width), Float($0.halfSize.height)),
                    amount: Float($0.amount), reach: Float(params.distance * scale))
        }
        if gpuMoss.isEmpty { gpuMoss = [MossGPU(center: .zero, halfSize: .zero, amount: 0, reach: 0)] }
        enc.setFragmentBytes(&gpuMoss, length: MemoryLayout<MossGPU>.stride * gpuMoss.count, index: 2)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        encodeSprites(enc, spriteInstances(time: time))

        if let cellsTex {
            enc.endEncoding()
            guard let full = pass(target) else { return }
            enc = full
            var up = UpscaleUniforms(cellPx: pixelCellPixels, brightness: u.brightness, hasOverlay: overlayTex == nil ? 0 : 1)
            enc.setRenderPipelineState(ctx.upscale)
            enc.setFragmentTexture(cellsTex, index: 0)
            enc.setFragmentTexture(overlayTex ?? cellsTex, index: 1)
            enc.setFragmentBytes(&up, length: MemoryLayout<UpscaleUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }

        if !outlines.isEmpty {
            var gpu = outlines.map { OutlineGPU(rect: SIMD4(Float($0.minX), Float($0.minY), Float($0.width), Float($0.height))) }
            var count = UInt32(gpu.count)
            let buf = ctx.device.makeBuffer(bytes: &gpu, length: MemoryLayout<OutlineGPU>.stride * gpu.count, options: .storageModeShared)
            enc.setRenderPipelineState(ctx.outline)
            enc.setFragmentBuffer(buf, offset: 0, index: 0)
            enc.setFragmentBytes(&count, length: 4, index: 1)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        enc.endEncoding()
    }

    private func seedOffset() -> SIMD2<Float> {
        SIMD2(Float(params.seed & 0xffff) * 0.37, Float(params.seed >> 16) * 0.53)
    }

    private func compositeUniforms(time: Double, animate: Bool) -> CompositeUniforms {
        var u = CompositeUniforms(
            plate: palette.plate.simd, edge: palette.edge.simd, line: palette.line.simd,
            near: palette.near.simd, far: palette.far.simd, accent: palette.accent.simd, shadow: palette.shadow.simd,
            time: Float(time.truncatingRemainder(dividingBy: 3600)),
            scale: Float(screen.scale),
            brightness: Float(settings.brightness / 100),
            generator: theme.generator.gpuIndex,
            style: theme.style.gpuIndex,
            bandPlate: Float(params.bands.plate),
            bandLine: Float(params.bands.line),
            bandNear: Float(params.bands.near),
            shallowsExtra: Float(params.shallowsExtra),
            cloudCover: Float(settings.cloudCover / 100),
            seedOffset: seedOffset(),
            size: SIMD2(Float(pixelSize.width), Float(pixelSize.height)),
            hasOverlay: overlayTex == nil ? 0 : 1,
            animate: animate ? 1 : 0,
            pixelCell: Float(pixelCellPoints),
            rippleCount: UInt32(ripples.count),
            nightness: Float(lighting.nightness),
            golden: Float(lighting.golden),
            cursor: SIMD2(Float(cursor?.x ?? -9999), Float(cursor?.y ?? -9999)),
            cursorActive: cursor == nil ? 0 : 1
        )
        u.swell = Float(swell)
        u.mossCount = UInt32(moss.count)
        if iso, let tilesTex {
            let grid = isoGrid()
            u.iso = 1
            u.tile = Float(grid.tile)
            u.top = Float(grid.heights.top)
            u.beach = Float(grid.heights.beach)
            u.slab = Float(grid.heights.slab)
            u.maxH = Float(grid.heights.maxH)
            u.origin = SIMD2(Float(grid.origin.x), Float(grid.origin.y))
            u.tileN = SIMD2(Float(tilesTex.width), Float(tilesTex.height))
        }
        return u
    }

    private func bake(commandBuffer: MTLCommandBuffer, time: Double) {
        if iso {
            bakeIso(commandBuffer: commandBuffer, time: time)
            return
        }
        guard let fieldTex, let detailTex, let enc = commandBuffer.makeComputeCommandEncoder() else { return }
        let shapes = animator.shapes(at: time)
        var gpu = shapes.map {
            ShapeGPU(center: SIMD2(Float($0.center.x), Float($0.center.y)),
                     halfSize: SIMD2(Float($0.halfSize.width), Float($0.halfSize.height)),
                     t: Float($0.t))
        }
        // A fresh buffer per bake, so a frame in flight never sees the next frame's shapes.
        let shapeBuffer = gpu.isEmpty
            ? ctx.emptyBuffer
            : ctx.device.makeBuffer(bytes: &gpu, length: MemoryLayout<ShapeGPU>.stride * gpu.count, options: .storageModeShared)
        var bu = BakeUniforms(
            count: UInt32(gpu.count), scale: Float(screen.scale), distance: Float(params.distance),
            amp: Float(params.windingAmplitude), k: Float(params.smoothingK), corner: Float(params.cornerRadius),
            texelPixels: Float(fieldTexelPixels)
        )
        enc.setComputePipelineState(ctx.bakeField)
        enc.setTexture(fieldTex, index: 0)
        enc.setBytes(&bu, length: MemoryLayout<BakeUniforms>.stride, index: 0)
        enc.setBuffer(shapeBuffer, offset: 0, index: 1)
        dispatch(enc, ctx.bakeField, width: fieldTex.width, height: fieldTex.height)

        var du = DetailUniforms(
            scale: Float(screen.scale), amp: Float(params.windingAmplitude), seedOffset: seedOffset(),
            generator: theme.generator.gpuIndex, texelPixels: Float(fieldTexelPixels), detailPixels: Float(texelPixels)
        )
        enc.setComputePipelineState(ctx.bakeDetail)
        enc.setTexture(fieldTex, index: 0)
        enc.setTexture(detailTex, index: 1)
        enc.setBytes(&du, length: MemoryLayout<DetailUniforms>.stride, index: 0)
        dispatch(enc, ctx.bakeDetail, width: detailTex.width, height: detailTex.height)
        enc.endEncoding()
    }

    private func bakeIso(commandBuffer: MTLCommandBuffer, time: Double) {
        let grid = isoGrid()
        if tilesTex?.width != grid.count {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: grid.count, height: grid.count, mipmapped: false)
            d.usage = [.shaderRead, .shaderWrite]
            d.storageMode = .private
            tilesTex = ctx.device.makeTexture(descriptor: d)
        }
        guard let tilesTex, let enc = commandBuffer.makeComputeCommandEncoder() else { return }
        let scale = Double(screen.scale)
        var gpu = animator.shapes(at: time).map {
            let w = isoShape($0, scale: scale, top: grid.heights.top, generator: theme.generator)
            return ShapeGPU(center: SIMD2(Float(w.center.x), Float(w.center.y)),
                            halfSize: SIMD2(Float(w.halfSize.width), Float(w.halfSize.height)), t: Float(w.t))
        }
        let shapeBuffer = gpu.isEmpty
            ? ctx.emptyBuffer
            : ctx.device.makeBuffer(bytes: &gpu, length: MemoryLayout<ShapeGPU>.stride * gpu.count, options: .storageModeShared)
        let wp = isoParams(params, tile: grid.tile)
        var u = IsoBakeUniforms(
            count: UInt32(gpu.count), tile: Float(grid.tile), origin: SIMD2(Float(grid.origin.x), Float(grid.origin.y)),
            distance: Float(wp.distance), amp: Float(wp.windingAmplitude), k: Float(wp.smoothingK), corner: Float(wp.cornerRadius),
            seedOffset: seedOffset(), generator: theme.generator.gpuIndex
        )
        enc.setComputePipelineState(ctx.bakeIso)
        enc.setTexture(tilesTex, index: 0)
        enc.setBytes(&u, length: MemoryLayout<IsoBakeUniforms>.stride, index: 0)
        enc.setBuffer(shapeBuffer, offset: 0, index: 1)
        dispatch(enc, ctx.bakeIso, width: grid.count, height: grid.count)
        enc.endEncoding()
    }

    private func dispatch(_ enc: MTLComputeCommandEncoder, _ pso: MTLComputePipelineState, width: Int, height: Int) {
        let w = pso.threadExecutionWidth
        let h = max(1, pso.maxTotalThreadsPerThreadgroup / w)
        let groups = MTLSize(width: (width + w - 1) / w, height: (height + h - 1) / h, depth: 1)
        enc.dispatchThreadgroups(groups, threadsPerThreadgroup: MTLSize(width: w, height: h, depth: 1))
    }

    // MARK: - Overlay (named islands, share placeholders)

    private func rebuildOverlay(time: Double) {
        let labels = namedIslands ? islandLabels() : []
        guard !labels.isEmpty || drawPlaceholders else {
            overlayTex = nil
            return
        }
        let w = Int(pixelSize.width), h = Int(pixelSize.height)
        guard let cg = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }
        // Flip to y-down to match screen-local pixels.
        cg.translateBy(x: 0, y: CGFloat(h))
        cg.scaleBy(x: 1, y: -1)

        if drawPlaceholders {
            cg.setFillColor(CGColor(gray: 1, alpha: 0.4))
            for r in rects {
                let path = CGPath(roundedRect: r.image, cornerWidth: 8 * screen.scale, cornerHeight: 8 * screen.scale, transform: nil)
                cg.addPath(path)
                cg.fillPath()
            }
        }
        if !labels.isEmpty {
            let font = NSFontManager.shared.convert(.systemFont(ofSize: 13 * screen.scale), toHaveTrait: .italicFontMask)
            let ink = NSColor(srgbRed: palette.shadow.r, green: palette.shadow.g, blue: palette.shadow.b, alpha: 0.8)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
            for (text, point) in labels {
                let attr = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: ink, .kern: 0.6 * screen.scale])
                attr.draw(at: point)
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        guard let image = cg.makeImage(), let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        d.usage = .shaderRead
        guard let tex = ctx.device.makeTexture(descriptor: d) else { return }
        // CGImage rows are stored top-first after the flip above.
        tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: image.bytesPerRow)
        overlayTex = tex
    }

    /// FR-19: islands holding exactly one folder get its name in the water beside them.
    private func islandLabels() -> [(String, CGPoint)] {
        guard theme.generator == .shore, !rects.isEmpty, rects.count <= 512 else { return [] }
        let bounds = rects.map(\.bounds)
        let groups = islandGroups(rects: bounds, joinDistance: 2 * params.distance * Double(screen.scale))
        let sample = surface(bounds.map { TerrainShape(rect: $0) })
        let font = NSFontManager.shared.convert(.systemFont(ofSize: 13 * screen.scale), toHaveTrait: .italicFontMask)
        var result: [(String, CGPoint)] = []
        for group in groups {
            let groupItems = group.compactMap { items[rects[$0].itemID] }
            guard let name = islandName(items: groupItems) else { continue }
            let box = group.map { bounds[$0] }.reduce(CGRect.null) { $0.union($1) }
            let size = (name as NSString).size(withAttributes: [.font: font])
            let gap = (params.distance + 30) * Double(screen.scale)
            let candidates = [
                CGPoint(x: box.midX - size.width / 2, y: box.maxY + gap),
                CGPoint(x: box.maxX + gap, y: box.midY - size.height / 2),
                CGPoint(x: box.minX - gap - size.width, y: box.midY - size.height / 2),
                CGPoint(x: box.midX - size.width / 2, y: box.minY - gap - size.height),
            ]
            let canvas = CGRect(origin: .zero, size: pixelSize).insetBy(dx: 8, dy: 8)
            for c in candidates {
                let r = CGRect(origin: c, size: size)
                guard canvas.contains(r) else { continue }
                let corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
                let clear = corners.allSatisfy { sample($0) - params.windingAmplitude > 16 }
                if clear {
                    result.append((name, c))
                    break
                }
            }
        }
        return result
    }

    // MARK: - Visitors

    private var visitorKind: VisitorKind? {
        guard visitorsAllowed, settings.visitors else { return nil }
        return theme.visitor
    }

    private func settledShapes() -> [TerrainShape] {
        animator.settledRects.map { TerrainShape(rect: $0) }
    }

    // MARK: - Isometric view

    private var iso: Bool { settings.iso }

    private func isoGrid() -> IsoGrid {
        let scale = Double(screen.scale)
        return IsoGrid(size: CGSize(width: Double(pixelSize.width) / scale, height: Double(pixelSize.height) / scale),
                       cell: pixelCellPoints, height: settings.height, generator: theme.generator)
    }

    /// Coast distance in points before noise at a screen pixel. In the
    /// isometric view, negative on an island top and otherwise the distance to
    /// the nearest cliff.
    private func surface(_ shapes: [TerrainShape]) -> FieldSampler {
        let params = params
        guard iso else { return { fieldValue(at: $0, shapes: shapes, params: params) } }
        let grid = isoGrid()
        let scale = Double(screen.scale)
        let generator = theme.generator
        let world = shapes.map { isoShape($0, scale: scale, top: grid.heights.top, generator: generator) }
        let wp = isoParams(params, tile: grid.tile)
        return { isoSurface($0, scale: scale, world: world, params: wp, top: grid.heights.top, generator: generator) }
    }

    /// How far up the screen, in points, a model stands: on the trees or dunes
    /// around a clearing, and above the treetops for things carried by the wind.
    private func spriteLift() -> (CGPoint, Double, Bool) -> Double {
        guard iso, theme.generator == .clearing else { return { _, _, _ in 0 } }
        let grid = isoGrid()
        let scale = Double(screen.scale)
        let world = settledShapes().map { isoShape($0, scale: scale, top: grid.heights.top, generator: .clearing) }
        let wp = isoParams(params, tile: grid.tile)
        let dunes = theme.style == .dunes
        return { p, _, floats in
            if floats { return grid.heights.top }
            let f = isoGround(p, scale: scale, world: world, params: wp)
            return isoClearingHeight(p, scale: scale, field: f, grid: grid, dunes: dunes)
        }
    }

    private func fieldSampler() -> FieldSampler {
        let f = surface(settledShapes())
        let amp = params.windingAmplitude
        return { f($0) - amp }
    }

    func respawnVisitors() {
        guard let kind = visitorKind else {
            visitors = []
            return
        }
        visitors = spawnVisitors(
            kind: kind, count: 2, bounds: CGRect(origin: .zero, size: pixelSize),
            rects: rects.map(\.bounds), scale: Double(screen.scale),
            field: fieldSampler(), seed: UInt64(params.seed)
        )
        visitorFade = 0
    }

    private func validateVisitors() {
        guard visitorKind != nil else {
            visitors = []
            return
        }
        let field = fieldSampler()
        let bounds = rects.map(\.bounds)
        let ok = !visitors.isEmpty && visitors.allSatisfy {
            field($0.position) > VisitorRules.openWater
                && distanceToRects($0.position, rects: bounds, scale: Double(screen.scale)) > VisitorRules.iconClearance
        }
        if !ok { respawnVisitors() }
    }

    private var guestUntil: Double = 0

    /// A visitor drops in for a while, arriving with a splash. False when the
    /// scene shows no visitors or has no open space to put one.
    func welcomeGuest(_ kind: VisitorKind, now: Double, stay: Double) -> Bool {
        guard visitorsAllowed, settings.visitors else { return false }
        visitors.removeAll { $0.isGuest }
        guard var guest = spawnVisitors(
            kind: kind, count: 1, bounds: CGRect(origin: .zero, size: pixelSize),
            rects: rects.map(\.bounds), scale: Double(screen.scale),
            field: fieldSampler(), seed: UInt64.random(in: 0...UInt64.max)
        ).first else { return false }
        guest.isGuest = true
        visitors.append(guest)
        guestUntil = now + stay
        visitorFade = max(visitorFade, 0.5)
        addRipple(at: guest.position, now: now, splash: true)
        return true
    }

    func setVisitorsAllowed(_ allowed: Bool) {
        guard allowed != visitorsAllowed else { return }
        visitorsAllowed = allowed
        if allowed { respawnVisitors() } else { visitors = [] }
    }

    func syncVisitorSetting() {
        if visitorKind == nil { visitors = [] } else if visitors.isEmpty { respawnVisitors() }
    }

    func stepVisitors(dt: Double) {
        guard !visitors.isEmpty, dt > 0 else { return }
        visitorFade = min(1, visitorFade + dt / 0.8)
        if CACurrentMediaTime() > guestUntil { visitors.removeAll { $0.isGuest } }
        guard !visitors.isEmpty else { return }
        let field = fieldSampler()
        let bounds = CGRect(origin: .zero, size: pixelSize)
        let rectBounds = rects.map(\.bounds)
        let scale = Double(screen.scale)
        for i in visitors.indices {
            if i == 0, let steer = steering {
                visitors[i] = steerVisitor(visitors[i], steer: steer, dt: dt, bounds: bounds, rects: rectBounds, field: field)
            } else {
                visitors[i] = stepVisitor(visitors[i], dt: dt, bounds: bounds, rects: rectBounds, scale: scale,
                                          field: field, rng: &visitorRng, cursor: cursor)
            }
        }
    }

    /// Play mode: arrow keys steer; land is solid.
    private func steerVisitor(_ v: Visitor, steer: SIMD2<Double>, dt: Double, bounds: CGRect, rects: [CGRect], field: FieldSampler) -> Visitor {
        var v = v
        v.phase += dt
        v.resting = false
        guard steer != .zero else { return v }
        v.heading = atan2(steer.y, steer.x)
        let step = v.speed * 3 * Double(screen.scale) * dt
        let next = CGPoint(x: v.position.x + cos(v.heading) * step, y: v.position.y + sin(v.heading) * step)
        if bounds.contains(next), field(next) > 0,
           distanceToRects(next, rects: rects, scale: Double(screen.scale)) > VisitorRules.iconClearance {
            v.position = next
        }
        return v
    }

    /// Pixel-art cell in whole pixels, so every cell is the same size at any scale; 0 when drawing smooth.
    var pixelCellPixels: Float {
        let cell = (settings.pixelCell * Double(screen.scale)).rounded()
        return cell > 1 ? Float(cell) : 0
    }

    /// That cell in points.
    private var pixelCellPoints: Double { Double(pixelCellPixels) / Double(screen.scale) }

    /// Scenery, landmarks, boats, steam and visitors, in drawing order.
    private func spriteInstances(time: Double) -> [VisitorGPU] {
        steams.removeAll { time - $0.start >= Self.steamLife }
        guard !visitors.isEmpty || !decorations.isEmpty || !features.landmarks.isEmpty || !features.ferries.isEmpty || !steams.isEmpty
        else { return [] }
        let cell = Double(pixelCellPixels)
        let pixel = cell >= 1.5
        let scale = Double(screen.scale)
        let iso = iso
        let lift = spriteLift()
        // Pixel art steps everything on the same beat, so the frames in between can be skipped.
        let sway = pixel ? (time * 4).rounded(.down) / 4 : time
        let beat = pixel ? Self.beat(time) : time
        // Models need more pixel-art cells than flat sprites to read as 3D.
        let modelBase = pixel ? 1.9 : 1.3
        func snap(_ p: CGPoint) -> CGPoint {
            pixel ? CGPoint(x: (Double(p.x) / cell).rounded() * cell, y: (Double(p.y) / cell).rounded() * cell) : p
        }
        /// A sprite, or in the isometric view a model `z` points tall lifted onto what it stands on.
        func sprite(at p: CGPoint, heading: Double, phase: Double, half: Double, kind: UInt32,
                    z: Double, floats: Bool, size: Double, alpha: Double) -> VisitorGPU {
            guard iso else {
                let c = snap(p)
                return VisitorGPU(center: SIMD2(Float(c.x), Float(c.y)), heading: Float(heading), phase: Float(phase),
                                  size: Float(half), kind: kind, scale: Float(scale), alpha: Float(alpha))
            }
            let modelScale = modelBase * size
            let up = lift(p, z, floats) * scale
            let c = snap(CGPoint(x: p.x, y: p.y - up))
            // Flat sprites (bridges, steam) keep their screen heading; models turn in the world.
            return VisitorGPU(center: SIMD2(Float(c.x), Float(c.y)), heading: Float(z > 0 ? isoWorldHeading(heading) : heading), phase: Float(phase),
                              size: Float((half + z) * modelScale), kind: kind, scale: Float(scale), alpha: Float(alpha),
                              zTop: Float(z), modelScale: Float(modelScale))
        }
        // Scenery first, so visitors pass over it; in the isometric view, back to front.
        var sprites: [(y: Double, gpu: VisitorGPU)] = decorations.map { d in
            // The phase seeds each piece's shape and colour; only palms and reeds sway over time.
            let phase = d.kind == .palm || d.kind == .reed
                ? sway + d.phase
                : d.phase
            let gpu = sprite(at: d.position, heading: d.kind.rotates ? d.rotation : 0, phase: phase,
                             half: d.kind.size * d.scale * 1.5 * (pixel ? 1.4 : 1), kind: d.kind.gpuIndex,
                             z: d.kind.isoHeight, floats: false, size: d.scale, alpha: 1)
            return (Double(d.position.y), gpu)
        }
        // Landmarks: scenery that belongs to an item, then the boats and steam that move.
        let night = lighting.nightness
        let beam = !iso && night > 0.15
        for l in features.landmarks {
            var p = l.position
            if l.kind == .bottle, let id = l.itemID, let arrived = bottleArrivals[id] {
                let k = 1 - Easing.easeOut.apply((time - arrived) / Self.bottleDrift)
                p = CGPoint(x: Double(p.x) + cos(l.heading) * 140 * scale * k, y: Double(p.y) + sin(l.heading) * 140 * scale * k)
            }
            let phase: Double
            switch l.kind {
            case .lighthouse, .volcano, .bottle: phase = sway + l.phase
            default: phase = l.phase
            }
            // Bridges and stones keep the line they were laid on; the rest stand upright.
            let heading = l.kind == .bridge || l.kind == .stone ? l.heading : 0
            // At night the quad grows to hold the beam's sweep.
            // The side-view lighthouse roof and the volcano's smoke reach past 1.5 × size.
            let reach: Double = switch l.kind {
            case .lighthouse: 28
            case .volcano: 36
            default: l.kind.size * 1.5
            }
            let half = l.kind == .lighthouse && beam ? 96 : reach * (pixel ? 1.4 : 1)
            let gpu = sprite(at: p, heading: heading, phase: phase, half: half, kind: l.kind.gpuIndex,
                             z: l.kind.isoHeight, floats: false, size: 1, alpha: 1)
            sprites.append((Double(p.y), gpu))
        }
        for route in features.ferries {
            let (p, h) = route.position(at: beat, scale: scale)
            let heading = pixel ? (h / (.pi / 4)).rounded() * (.pi / 4) : h
            let gpu = sprite(at: p, heading: heading, phase: beat,
                             half: LandmarkKind.ferry.size * (pixel ? 1.4 : 1), kind: LandmarkKind.ferry.gpuIndex,
                             z: LandmarkKind.ferry.isoHeight, floats: false, size: 1, alpha: 1)
            sprites.append((Double(p.y), gpu))
        }
        for steam in steams {
            let age = time - steam.start
            let gpu = sprite(at: steam.center, heading: 0, phase: pixel ? (age * 8).rounded(.down) / 8 : age,
                             half: LandmarkKind.steam.size * (pixel ? 1.4 : 1), kind: LandmarkKind.steam.gpuIndex,
                             z: 0, floats: false, size: 1, alpha: 1 - age / Self.steamLife)
            sprites.append((.infinity, gpu))
        }
        for v in visitors {
            // Snap to eight headings, like a sprite.
            let heading = pixel ? (v.heading / (.pi / 4)).rounded() * (.pi / 4) : v.heading
            let gpu = sprite(at: v.position, heading: heading, phase: pixel ? (v.phase * 8).rounded(.down) / 8 : v.phase,
                             half: Double(v.kind.spriteSize) * (pixel ? 1.4 : 1), kind: v.kind.gpuIndex,
                             z: v.kind.isoHeight, floats: v.kind.floatsOverTrees, size: 1,
                             alpha: pixel ? (visitorFade >= 0.5 ? 1 : 0) : visitorFade)
            sprites.append((iso ? Double(v.position.y) : .infinity, gpu))
        }
        if iso { sprites.sort { $0.y < $1.y } }
        return sprites.map(\.gpu)
    }

    private func encodeSprites(_ enc: MTLRenderCommandEncoder, _ sprites: [VisitorGPU]) {
        guard !sprites.isEmpty else { return }
        // Whole cells can reach a little past the edge of the screen.
        let viewport = cellsTex.map { SIMD2(Float($0.width), Float($0.height)) * pixelCellPixels }
            ?? SIMD2(Float(pixelSize.width), Float(pixelSize.height))
        var vu = VisitorUniforms(viewport: viewport, cellPx: pixelCellPixels,
                                 nightness: Float(lighting.nightness), iso: iso ? 1 : 0)
        enc.setRenderPipelineState(ctx.visitors)
        // The lighthouse beam lights water only, never a label's plate.
        if let detailTex { enc.setFragmentTexture(detailTex, index: 0) }
        enc.setVertexBytes(sprites, length: MemoryLayout<VisitorGPU>.stride * sprites.count, index: 0)
        enc.setVertexBytes(&vu, length: MemoryLayout<VisitorUniforms>.stride, index: 1)
        enc.setFragmentBytes(&vu, length: MemoryLayout<VisitorUniforms>.stride, index: 1)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: sprites.count)
    }

    // MARK: - Offscreen

    /// Renders one settled frame to a CGImage (thumbnails, share, mirroring).
    func renderImage(time: Double, animateWater: Bool = false) -> CGImage? {
        let w = Int(pixelSize.width), h = Int(pixelSize.height)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .shared
        guard let tex = ctx.device.makeTexture(descriptor: d), let cb = ctx.queue.makeCommandBuffer() else { return nil }
        encode(into: tex, commandBuffer: cb, time: time, animateWater: animateWater)
        cb.commit()
        cb.waitUntilCompleted()
        return Self.image(from: tex)
    }

    static func image(from tex: MTLTexture) -> CGImage? {
        let w = tex.width, h = tex.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        tex.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(
            width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }
}
