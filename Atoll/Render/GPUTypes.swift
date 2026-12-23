import AtollCore
import Metal
import simd

// Layouts must match Shaders/Terrain.msl.

struct ShapeGPU {
    var center: SIMD2<Float>
    var halfSize: SIMD2<Float>
    var t: Float
    var pad: Float = 0
}

struct BakeUniforms {
    var count: UInt32
    var scale: Float
    var distance: Float
    var amp: Float
    var k: Float
    var corner: Float
    var texelPixels: Float
    var pad: Float = 0
}

struct DetailUniforms {
    var scale: Float
    var amp: Float
    var seedOffset: SIMD2<Float>
    var generator: UInt32
    var texelPixels: Float
    var detailPixels: Float
    var pad: Float = 0
}

struct IsoBakeUniforms {
    var count: UInt32
    var tile: Float
    var origin: SIMD2<Float>
    var distance: Float
    var amp: Float
    var k: Float
    var corner: Float
    var seedOffset: SIMD2<Float>
    var generator: UInt32
    var pad: Float = 0
}

struct CompositeUniforms {
    var plate: SIMD4<Float>
    var edge: SIMD4<Float>
    var line: SIMD4<Float>
    var near: SIMD4<Float>
    var far: SIMD4<Float>
    var accent: SIMD4<Float>
    var shadow: SIMD4<Float>
    var time: Float
    var scale: Float
    var brightness: Float
    var generator: UInt32
    var style: UInt32
    var bandPlate: Float
    var bandLine: Float
    var bandNear: Float
    var shallowsExtra: Float
    var cloudCover: Float
    var seedOffset: SIMD2<Float>
    var size: SIMD2<Float>
    var hasOverlay: UInt32
    var animate: UInt32
    var pixelCell: Float
    var rippleCount: UInt32
    var nightness: Float
    var golden: Float
    var cursor: SIMD2<Float>
    var cursorActive: Float
    var iso: UInt32 = 0
    var tile: Float = 16
    var top: Float = 0
    var beach: Float = 0
    var slab: Float = 0
    var maxH: Float = 0
    var isoPad: Float = 0
    var origin: SIMD2<Float> = .zero
    var tileN: SIMD2<Float> = .zero
    /// Whitecaps and taller waves on a crowded desktop, 0...1.
    var swell: Float = 0
    var mossCount: UInt32 = 0
}

/// One old item's island for the moss on its sand.
struct MossGPU {
    var center: SIMD2<Float>
    var halfSize: SIMD2<Float>
    var amount: Float
    var reach: Float
}

struct RippleGPU {
    var center: SIMD2<Float>
    var age: Float
    var sign: Float
    var base: Float
    var speed: Float
    var life: Float
    var strength: Float
}

struct VisitorUniforms {
    var viewport: SIMD2<Float>
    var cellPx: Float
    var nightness: Float
    var iso: UInt32 = 0
    var pad: Float = 0
}

struct VisitorGPU {
    var center: SIMD2<Float>
    var heading: Float
    var phase: Float
    var size: Float
    var kind: UInt32
    var scale: Float
    var alpha: Float
    var zTop: Float = 0
    var modelScale: Float = 1
}

struct UpscaleUniforms {
    var cellPx: Float
    var brightness: Float
    var hasOverlay: UInt32
    var pad: Float = 0
}

struct PresentUniforms {
    var fade: Float
    var cellPx: Float
    var pad: SIMD2<Float> = .zero
}

struct OutlineGPU {
    var rect: SIMD4<Float>
}

extension RGB {
    var simd: SIMD4<Float> { SIMD4(Float(r), Float(g), Float(b), 1) }
}

extension GeneratorKind {
    var gpuIndex: UInt32 {
        switch self {
        case .shore: return 0
        case .canopy: return 1
        case .clearing: return 2
        }
    }
}

extension VisitorKind {
    var gpuIndex: UInt32 {
        switch self {
        case .kayak: return 0
        case .kiteFlier: return 1
        case .duck: return 2
        case .birds: return 3
        case .sailboat: return 4
        case .petals: return 5
        case .seal: return 6
        case .koi: return 7
        case .butterflies: return 8
        case .leaves: return 9
        case .tumbleweed: return 10
        case .turtle: return 11
        case .cat: return 12
        }
    }

    /// Half extent of the sprite quad, in points.
    var spriteSize: Float {
        switch self {
        case .kayak: return 42
        case .kiteFlier: return 44
        case .duck: return 24
        case .birds: return 26
        case .sailboat: return 38
        case .petals: return 24
        case .seal: return 30
        case .koi: return 22
        case .butterflies: return 26
        case .leaves: return 24
        case .tumbleweed: return 14
        case .turtle: return 18
        case .cat: return 34
        }
    }
}

extension DecorationKind {
    var gpuIndex: UInt32 {
        switch self {
        case .rock: return 16
        case .lilyPad: return 17
        case .iceberg: return 18
        case .coral: return 19
        case .flower: return 20
        case .cactus: return 21
        case .palm: return 22
        case .reed: return 23
        case .yarn: return 24
        case .pawPrints: return 25
        }
    }

    /// Upright scenery keeps its orientation; floating things turn freely.
    var rotates: Bool {
        switch self {
        case .cactus, .palm, .reed: return false
        default: return true
        }
    }
}

extension LandmarkKind {
    var gpuIndex: UInt32 {
        switch self {
        case .lighthouse: return 26
        case .volcano: return 27
        case .stone: return 28
        case .bridge: return 29
        case .ferry: return 30
        case .bottle: return 31
        case .steam: return 32
        }
    }
}

extension ThemeStyle {
    var gpuIndex: UInt32 {
        switch self {
        case .painted: return 0
        case .ink: return 1
        case .dunes: return 2
        }
    }
}

/// Shared device, library and pipelines.
@MainActor
final class MetalContext {
    static let shared = MetalContext()

    let device: MTLDevice
    let queue: MTLCommandQueue
    let bakeField: MTLComputePipelineState
    let bakeDetail: MTLComputePipelineState
    let bakeIso: MTLComputePipelineState
    let composite: MTLRenderPipelineState
    let visitors: MTLRenderPipelineState
    let upscale: MTLRenderPipelineState
    let present: MTLRenderPipelineState
    let outline: MTLRenderPipelineState
    let sceneFormat: MTLPixelFormat = .bgra8Unorm
    let emptyBuffer: MTLBuffer

    private init() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            fatalError("Metal is unavailable")
        }
        let library: MTLLibrary
        if let compiled = device.makeDefaultLibrary(), compiled.functionNames.contains("bakeField") {
            library = compiled
        } else {
            // Shaders ship as source (Terrain.msl) and compile once at launch.
            guard let url = Bundle.main.url(forResource: "Terrain", withExtension: "msl"),
                  let source = try? String(contentsOf: url, encoding: .utf8) else {
                fatalError("Terrain.msl is missing from the bundle")
            }
            do {
                library = try device.makeLibrary(source: source, options: nil)
            } catch {
                fatalError("Shader compile failed: \(error)")
            }
        }
        self.device = device
        self.queue = queue
        func compute(_ name: String) -> MTLComputePipelineState {
            try! device.makeComputePipelineState(function: library.makeFunction(name: name)!)
        }
        func render(_ vertex: String, _ fragment: String, blend: Bool) -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            if blend {
                // Premultiplied alpha.
                d.colorAttachments[0].isBlendingEnabled = true
                d.colorAttachments[0].rgbBlendOperation = .add
                d.colorAttachments[0].alphaBlendOperation = .add
                d.colorAttachments[0].sourceRGBBlendFactor = .one
                d.colorAttachments[0].sourceAlphaBlendFactor = .one
                d.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                d.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try! device.makeRenderPipelineState(descriptor: d)
        }
        bakeField = compute("bakeField")
        bakeDetail = compute("bakeDetail")
        bakeIso = compute("bakeIso")
        composite = render("fullscreenVertex", "compositeFragment", blend: false)
        visitors = render("visitorVertex", "visitorFragment", blend: true)
        upscale = render("fullscreenVertex", "upscaleFragment", blend: false)
        present = render("fullscreenVertex", "presentFragment", blend: false)
        outline = render("fullscreenVertex", "outlineFragment", blend: false)
        emptyBuffer = device.makeBuffer(length: 64, options: .storageModeShared)!
    }
}
