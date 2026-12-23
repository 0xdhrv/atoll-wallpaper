#if DEBUG
import AppKit
import AtollCore
import Metal
import SwiftUI

/// Developer tool: renders a recorded Finder reply without touching Finder or
/// the desktop, for checking shaders and themes.
///
///     Atoll.app/Contents/MacOS/Atoll --render <fixture.json> <out-dir> [theme-id ...] [--outlines] [--named] [--smooth] [--iso] [--time HH:MM] [--now seconds] [--bench]
///
/// Uses the running example's display: 1512 × 982 pt at 2×.
@MainActor
enum DebugRender {
    /// `--mcp-local` answers MCP lines on stdin in this process, with no wallpaper, windows or
    /// endpoint. Read-only tools only: the others would change the real preferences and scenes.
    static func runMCPIfRequested(model: AppModel) -> Bool {
        guard CommandLine.arguments.contains("--mcp-local") else { return false }
        var dispatcher = makeMCPDispatcher(model: model)
        dispatcher.tools.removeAll { !$0.readOnly }
        Task { @MainActor in
            while let line = readLine() {
                if let reply = await dispatcher.handle(body: Data(line.utf8)) {
                    FileHandle.standardOutput.write(reply + Data("\n".utf8))
                }
            }
            exit(0)
        }
        return true
    }

    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--render"), args.count > i + 2 else { return false }
        let fixture = URL(fileURLWithPath: args[i + 1])
        let outDir = URL(fileURLWithPath: args[i + 2])
        let flags = Set(args.filter { $0.hasPrefix("--") })
        let requested = args.dropFirst(i + 3).filter { !$0.hasPrefix("--") && !$0.contains(":") && Double($0) == nil }
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        guard let data = try? Data(contentsOf: fixture),
              let reply = try? JSONDecoder().decode(FinderReply.self, from: data) else {
            FileHandle.standardError.write(Data("Cannot read fixture \(fixture.path)\n".utf8))
            exit(1)
        }
        let layout = parseFinderReply(reply, readAt: Date())
        let screen = ScreenGeometry(
            displayUUID: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982), scale: 2
        )
        let rects = iconRects(layout: layout, screen: screen, measure: AppModel.measure)
        let themes = ThemeStore.load().filter { requested.isEmpty || requested.contains($0.id) }
        // --time HH:MM renders at that time of day (June); default is noon.
        var minutes = 12.0 * 60
        if let t = args.firstIndex(of: "--time"), args.count > t + 1 {
            let parts = args[t + 1].split(separator: ":").compactMap { Double($0) }
            if parts.count == 2 { minutes = parts[0] * 60 + parts[1] }
        }
        let light = lighting(minutes: minutes, dayOfYear: 172)
        // --now <seconds since 1970> judges file age (moss, bottles) at that moment.
        var clock: Date?
        if let n = args.firstIndex(of: "--now"), args.count > n + 1, let v = Double(args[n + 1]) { clock = Date(timeIntervalSince1970: v) }
        for theme in themes {
            do {
                var settings = ThemeSettings.defaults
                settings.pixelArt = !flags.contains("--smooth")
                settings.iso = flags.contains("--iso")
                let scene = TerrainScene(screen: screen, theme: theme, palette: theme.palette(for: light), settings: settings)
                scene.lighting = light
                scene.namedIslands = flags.contains("--named")
                scene.drawPlaceholders = true
                scene.clockNow = clock
                var renderTime = 12.0
                if flags.contains("--ripple") {
                    // The last item has just landed: render 0.35 s into its transition.
                    scene.setRects(Array(rects.dropLast()), items: layout.items, now: 0, animate: false)
                    scene.setRects(rects, items: layout.items, now: 12, animate: true)
                    renderTime = 12.35
                } else {
                    scene.setRects(rects, items: layout.items, now: 0, animate: false)
                }
                if flags.contains("--outlines") { scene.outlines = rects.flatMap { [$0.image, $0.label] } }
                for _ in 0..<90 { scene.stepVisitors(dt: 1.0 / 30) }
                if flags.contains("--bench") {
                    let (ms, drawn) = benchmark(scene)
                    print("\(theme.id) \(String(format: "%.3f", ms)) ms GPU per frame, \(drawn) of 120 frames drawn over 4 s")
                    continue
                }
                let start = Date()
                guard let image = scene.renderImage(time: renderTime, animateWater: true) else { continue }
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                let name = "\(theme.id)-\(Int(minutes / 60))h\(flags.contains("--ripple") ? "-ripple" : "")\(flags.contains("--smooth") ? "-smooth" : "")\(flags.contains("--iso") ? "-iso" : "").png"
                let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                try? png?.write(to: outDir.appendingPathComponent(name))
                print("\(name) \(image.width)x\(image.height) \(ms) ms, visitors: \(scene.visitors.count)")
            }
        }
        exit(0)
    }

    /// Median GPU milliseconds of a live frame over four seconds at 30 fps,
    /// and how many of those frames a host would draw.
    private static func benchmark(_ scene: TerrainScene) -> (ms: Double, drawn: Int) {
        let ctx = MetalContext.shared
        let d = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: ctx.sceneFormat, width: Int(scene.pixelSize.width), height: Int(scene.pixelSize.height), mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        guard let target = ctx.device.makeTexture(descriptor: d) else { return (0, 0) }
        var times: [Double] = []
        var shown: Double?
        var drawn = 0
        for i in 0..<120 {
            let time = 12 + Double(i) / 30
            scene.stepVisitors(dt: 1.0 / 30)
            let beat = scene.heldBeat(at: time)
            if beat == nil || beat != shown { drawn += 1 }
            shown = beat
            guard let cb = ctx.queue.makeCommandBuffer() else { continue }
            scene.encode(into: target, commandBuffer: cb, time: time, animateWater: true)
            cb.commit()
            cb.waitUntilCompleted()
            times.append((cb.gpuEndTime - cb.gpuStartTime) * 1000)
        }
        return (times.sorted()[times.count / 2], drawn)
    }
}
#endif
