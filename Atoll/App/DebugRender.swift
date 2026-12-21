#if DEBUG
import AppKit
import AtollCore
import SwiftUI

/// Developer tool: renders a recorded Finder reply without touching Finder or
/// the desktop, for checking shaders and themes.
///
///     Atoll.app/Contents/MacOS/Atoll --render <fixture.json> <out-dir> [theme-id ...] [--outlines] [--named] [--smooth] [--iso] [--time HH:MM] [--now seconds]
///
/// Uses the running example's display: 1512 × 982 pt at 2×.
@MainActor
enum DebugRender {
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
}
#endif
