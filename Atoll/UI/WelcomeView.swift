import AppKit
import AtollCore
import SwiftUI
import UniformTypeIdentifiers

/// First-run welcome: a few words, the Finder access button, and a strip of
/// sea where land grows around files. Click the water to drop a file and an
/// island rises around it; click a file to sink it. The kayak follows the
/// pointer and spins when clicked.
struct WelcomeView: View {
    /// The content size below the title bar.
    static let size = CGSize(width: 540, height: 420)

    let model: AppModel
    /// The window's full height: the view runs under the transparent title bar.
    let height: CGFloat
    /// Closes the window and opens Settings.
    let finish: () -> Void
    @State private var asking = false
    @State private var denied = false
    @State private var launchAtLogin = true

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                Text("Welcome ashore")
                    .font(.system(size: 26, weight: .semibold))
                Text(denied
                     ? "Finder said no, so Atoll can't see your icons yet. Turn Atoll on under Privacy & Security › Automation › Finder."
                     : "Atoll grows land around your desktop icons. To see where they are, it asks Finder. It never opens your files.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 52)

            HStack(spacing: 10) {
                Button("Later") { done(finished: denied) }
                    .keyboardShortcut(.cancelAction)
                if denied {
                    Button("Open Privacy & Security") { model.openAutomationSettings() }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button(asking ? "Asking Finder…" : "Allow Finder Access") { ask() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(asking)
                }
            }
            .controlSize(.large)
            .padding(.top, 22)

            Toggle("Open Atoll when you log in", isOn: $launchAtLogin)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .foregroundStyle(.secondary)
                .padding(.top, 14)

            Spacer(minLength: 0)
            Text("Click the water to drop a file. Click a file to sink it.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.bottom, 6)
            Shoreline(theme: model.theme("beach"))
                .frame(height: Shore.height)
        }
        .frame(width: Self.size.width, height: height)
        .ignoresSafeArea()
    }

    private func ask() {
        asking = true
        Task { @MainActor in
            let ok = await model.requestFinderAccess()
            asking = false
            if ok { done(finished: true) } else { denied = true }
        }
    }

    /// Setup counts as finished once Finder has answered, yes or no; Later
    /// before asking keeps "Set up Atoll…" in the menu. Either way Settings
    /// opens next, showing anything left to do.
    private func done(finished: Bool) {
        if launchAtLogin, !model.launchAtLogin { model.launchAtLogin = true }
        if finished { model.finishOnboarding() }
        finish()
    }
}

// MARK: - The shoreline

/// The sea, drawn every frame from `Shore`'s simulation: terrain as a small
/// bitmap scaled up without smoothing, so it shares the wallpaper's pixel
/// art; file icons, labels and the kayak on top.
struct Shoreline: View {
    let theme: ThemeDefinition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var shore = Shore()

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            Canvas { ctx, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                shore.step(to: t, size: size, still: reduceMotion)
                let palette = theme.palette(for: scheme == .dark ? .night : .day)
                if let image = shore.terrain(palette: palette, time: reduceMotion ? 0 : t) {
                    ctx.draw(Image(decorative: image, scale: 1).interpolation(.none), in: CGRect(origin: .zero, size: size))
                }
                shore.drawFiles(&ctx)
            }
        }
        .contentShape(Rectangle())
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case .active(let p): shore.pointer = p
            case .ended: shore.pointer = nil
            }
        }
        .onTapGesture(coordinateSpace: .local) { p in
            shore.tap(at: p, animate: !reduceMotion)
        }
        .accessibilityElement()
        .accessibilityLabel("A strip of sea with islands around files. Click the water to add a file; click a file to sink it.")
        .accessibilityAddTraits(.isImage)
    }
}

/// Where everything is and how it moves.
@Observable
final class Shore {
    static let height: CGFloat = 172
    /// One terrain pixel, in points.
    static let cell: CGFloat = 4

    struct Isle {
        let name: String
        let type: UTType
        let center: CGPoint
        let born: Double
        var sinking: Double?
    }

    struct Ring {
        let center: CGPoint
        let born: Double
        let speed: CGFloat
        let life: Double
        let strength: Double
    }

    private static let files: [(String, UTType)] = [
        ("Notes.txt", .plainText), ("Photos", .folder), ("Plans.pdf", .pdf), ("Ideas.md", .plainText),
        ("Trip", .folder), ("Sketch.png", .png), ("Invoice.pdf", .pdf), ("Drafts", .folder),
    ]
    /// Half the icon-plus-label box an island grows around.
    private static let half = CGSize(width: 34, height: 28)
    private static let margin: Double = 11

    @ObservationIgnored var pointer: CGPoint?
    @ObservationIgnored private var isles: [Isle] = []
    @ObservationIgnored private var rings: [Ring] = []
    @ObservationIgnored private var nextFile = 2
    @ObservationIgnored private var now: Double = 0
    @ObservationIgnored private var size: CGSize = .zero
    @ObservationIgnored private var lastRing: (CGPoint, Double)?
    @ObservationIgnored private var icons: [String: NSImage] = [:]
    // The kayak.
    @ObservationIgnored private var boat = CGPoint(x: 270, y: 120)
    @ObservationIgnored private var velocity = CGVector(dx: 0, dy: 0)
    @ObservationIgnored private var heading: Double = 0
    @ObservationIgnored private var paddle: Double = 0
    @ObservationIgnored private var spin: Double?
    @ObservationIgnored private var mooring = CGPoint(x: 270, y: 120)
    @ObservationIgnored private var last: Double?

    private func place(_ size: CGSize) {
        self.size = size
        isles = [
            Isle(name: "Projects", type: .folder, center: CGPoint(x: size.width * 0.24, y: 92), born: -10),
            Isle(name: "Notes.txt", type: .plainText, center: CGPoint(x: size.width * 0.74, y: 100), born: -10),
        ]
        boat = CGPoint(x: size.width * 0.5, y: 124)
        mooring = boat
    }

    // MARK: Interaction

    func tap(at p: CGPoint, animate: Bool) {
        let t = last ?? 0
        // The kayak spins and splashes.
        if hypot(p.x - boat.x, p.y - boat.y) < 20 {
            if animate { spin = t }
            rings.append(Ring(center: boat, born: t, speed: 70, life: 1.2, strength: 1))
            NSSound(named: "Pop")?.play()
            return
        }
        // A file sinks.
        if let i = isles.lastIndex(where: { $0.sinking == nil && Self.hit($0, p) }) {
            isles[i].sinking = animate ? t : t - 10
            rings.append(Ring(center: isles[i].center, born: t, speed: 60, life: 1.4, strength: 0.8))
            return
        }
        // Anywhere else: a new file lands and land rises around it.
        guard field(at: p) > 0 else { return }
        let (name, type) = Self.files[nextFile % Self.files.count]
        nextFile += 1
        let c = CGPoint(x: min(max(p.x, 44), size.width - 44), y: min(max(p.y, 50), size.height - 34))
        let alive = isles.filter { $0.sinking == nil }
        if alive.count >= 6, let oldest = isles.firstIndex(where: { $0.sinking == nil }) {
            isles[oldest].sinking = t
        }
        isles.append(Isle(name: name, type: type, center: c, born: animate ? t : t - 10))
        rings.append(Ring(center: c, born: t, speed: 90, life: 1.5, strength: 1))
        mooring = CGPoint(x: c.x < size.width / 2 ? c.x + 110 : c.x - 110, y: min(max(c.y + 30, 60), size.height - 20))
    }

    private static func hit(_ isle: Isle, _ p: CGPoint) -> Bool {
        abs(p.x - isle.center.x) < 34 && p.y > isle.center.y - 26 && p.y < isle.center.y + 30
    }

    // MARK: Simulation

    /// Island size, 0…~1.1: grows with a little overshoot, sinks faster.
    private func grow(_ isle: Isle) -> Double {
        if let s = isle.sinking {
            let k = min(1, max(0, (now - s) / 0.5))
            return 1 - k * k
        }
        let k = min(1, max(0, (now - isle.born) / 0.6))
        return Easing.easeOutBack.apply(k)
    }

    /// Signed distance to the coast in points: negative on land.
    private func field(at p: CGPoint) -> Double {
        var d = 1e9
        for isle in isles {
            let g = grow(isle)
            guard g > 0.01 else { continue }
            let q = CGPoint(x: p.x - isle.center.x, y: p.y - isle.center.y - 2)
            let box = sdRoundBox(q, CGSize(width: Self.half.width * g, height: Self.half.height * g), 9 * g) - Self.margin * g
            d = smoothMin(d, box, 22)
        }
        return d
    }

    func step(to t: Double, size: CGSize, still: Bool) {
        if self.size != size { place(size) }
        now = t
        defer { last = t }
        isles.removeAll { $0.sinking.map { t - $0 > 0.6 } ?? false }
        rings.removeAll { t - $0.born > $0.life }
        guard let last, !still else { return }
        let dt = min(t - last, 1.0 / 30)
        guard dt > 0 else { return }

        // A ring trails the pointer across open water.
        if let p = pointer, field(at: p) > 6 {
            let far = lastRing.map { hypot($0.0.x - p.x, $0.0.y - p.y) > 26 } ?? true
            let rested = lastRing.map { t - $0.1 > 0.09 } ?? true
            if far, rested {
                rings.append(Ring(center: p, born: t, speed: 34, life: 0.9, strength: 0.5))
                lastRing = (p, t)
            }
        }

        // The kayak: a spring toward the pointer (or its mooring), with a
        // top speed. Land is solid: it slides along the coast instead.
        let target = pointer.map { CGPoint(x: $0.x, y: min(max($0.y, 16), size.height - 12)) } ?? mooring
        var ax = (target.x - boat.x) * 3.2 - velocity.dx * 2.6
        var ay = (target.y - boat.y) * 3.2 - velocity.dy * 2.6
        if hypot(target.x - boat.x, target.y - boat.y) < 22 { ax -= velocity.dx * 4; ay -= velocity.dy * 4 }
        velocity.dx += ax * dt
        velocity.dy += ay * dt
        let speed = hypot(velocity.dx, velocity.dy)
        if speed > 110 { velocity.dx *= 110 / speed; velocity.dy *= 110 / speed }
        var next = CGPoint(x: boat.x + velocity.dx * dt, y: boat.y + velocity.dy * dt)
        if field(at: next) < 7 {
            let e = 2.0
            let gx = field(at: CGPoint(x: next.x + e, y: next.y)) - field(at: CGPoint(x: next.x - e, y: next.y))
            let gy = field(at: CGPoint(x: next.x, y: next.y + e)) - field(at: CGPoint(x: next.x, y: next.y - e))
            let len = max(hypot(gx, gy), 1e-6)
            let nx = gx / len, ny = gy / len
            let into = velocity.dx * nx + velocity.dy * ny
            if into < 0 { velocity.dx -= into * nx; velocity.dy -= into * ny }
            next = CGPoint(x: boat.x + velocity.dx * dt + nx * 0.8, y: boat.y + velocity.dy * dt + ny * 0.8)
        }
        boat = CGPoint(x: min(max(next.x, 12), size.width - 12), y: min(max(next.y, 16), size.height - 10))
        if speed > 8 {
            let goal = atan2(velocity.dy, velocity.dx)
            var delta = (goal - heading).truncatingRemainder(dividingBy: 2 * .pi)
            if delta > .pi { delta -= 2 * .pi }
            if delta < -.pi { delta += 2 * .pi }
            heading += delta * min(1, 6 * dt)
        }
        paddle += dt * (1.5 + Double(speed) / 25)
        if let s = spin, t - s > 0.7 { spin = nil }
    }

    // MARK: Drawing

    private static let bayer: [Double] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5].map { ($0 + 0.5) / 16 }

    /// The terrain as one pixel per cell.
    func terrain(palette: ThemePalette, time: Double) -> CGImage? {
        let cols = Int((size.width / Self.cell).rounded(.up)), rows = Int((size.height / Self.cell).rounded(.up))
        guard cols > 0, rows > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: cols * rows * 4)
        func rgb(_ c: RGB) -> (UInt8, UInt8, UInt8) { (UInt8(c.r * 255), UInt8(c.g * 255), UInt8(c.b * 255)) }
        let plate = rgb(palette.plate), edge = rgb(palette.edge), foam = rgb(palette.line)
        let near = rgb(palette.near), far = rgb(palette.far), accent = rgb(palette.accent)
        let fade = 5 // rows that dissolve into the window at the top
        let kayak = kayakSprite(time: time)
        for y in 0..<rows {
            for x in 0..<cols {
                let b = Self.bayer[(y % 4) * 4 + x % 4]
                if y < fade, b > Double(y) / Double(fade) { continue }
                let p = CGPoint(x: (CGFloat(x) + 0.5) * Self.cell, y: (CGFloat(y) + 0.5) * Self.cell)
                let s = field(at: p)
                var c: (UInt8, UInt8, UInt8)
                if s < -7 {
                    c = plate
                } else if s < 0 {
                    c = edge
                } else if s < 3.5 {
                    c = b < 0.75 ? foam : near
                } else {
                    let depth = min(1, (s - 6) / 34)
                    c = b < 1 - depth ? near : far
                    // Glints drift across open water.
                    let h = hash(x, y, Int(time * 2))
                    if s > 14, h > 0.997 { c = accent }
                    for ring in rings {
                        let age = time - ring.born
                        guard age >= 0 else { continue }
                        let radius = 3 + age * Double(ring.speed)
                        let d = hypot(Double(p.x - ring.center.x), Double(p.y - ring.center.y))
                        let fadeOut = 1 - age / ring.life
                        if abs(d - radius) < 2.2, b < fadeOut * fadeOut * ring.strength { c = foam }
                    }
                }
                if let k = kayak?(p) { c = k }
                let i = (y * cols + x) * 4
                pixels[i] = c.0; pixels[i + 1] = c.1; pixels[i + 2] = c.2; pixels[i + 3] = 255
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: cols, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: cols * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private func hash(_ x: Int, _ y: Int, _ t: Int) -> Double {
        var h = UInt32(truncatingIfNeeded: x &* 374_761_393 &+ y &* 668_265_263 &+ t &* 2_147_483_647)
        h = (h ^ (h >> 13)) &* 1_274_126_177
        return Double(h ^ (h >> 16)) / Double(UInt32.max)
    }

    /// Real Finder icons on the islands, with their names on the plate.
    func drawFiles(_ ctx: inout GraphicsContext) {
        for isle in isles {
            let g = grow(isle)
            guard g > 0.05 else { continue }
            let opacity = min(1, g * 1.4)
            let side = 32 * min(g, 1)
            let icon = self.icon(for: isle.type)
            var c = ctx
            c.opacity = opacity
            c.draw(Image(nsImage: icon), in: CGRect(x: isle.center.x - side / 2, y: isle.center.y - 14 - side / 2, width: side, height: side))
            if g > 0.6 {
                c.opacity = min(1, (g - 0.6) / 0.3)
                c.draw(Text(isle.name).font(.system(size: 11, weight: .medium)).foregroundColor(.white),
                       at: CGPoint(x: isle.center.x, y: isle.center.y + 8), anchor: .top)
            }
        }
    }

    private func icon(for type: UTType) -> NSImage {
        if let cached = icons[type.identifier] { return cached }
        let image = NSWorkspace.shared.icon(for: type)
        icons[type.identifier] = image
        return image
    }

    /// Top-down kayak drawn into the terrain itself, so it shares the
    /// 4 pt pixels: heading snapped to eight directions and the paddle to
    /// stepped frames, like the wallpaper's sprites. Returns the colour a
    /// cell takes, or nil where the kayak isn't.
    private func kayakSprite(time: Double) -> ((CGPoint) -> (UInt8, UInt8, UInt8)?)? {
        var angle = heading
        if let s = spin { angle += Easing.easeInOut.apply((now - s) / 0.7) * 2 * .pi }
        angle = (angle / (.pi / 4)).rounded() * (.pi / 4)
        let stroke = sin((paddle * 8).rounded(.down) / 8 * 3.2) * 0.9
        let center = boat, ca = cos(-angle), sa = sin(-angle)
        let hull: (UInt8, UInt8, UInt8) = (242, 97, 51)
        let paddler: (UInt8, UInt8, UInt8) = (36, 46, 71)
        let blade: (UInt8, UInt8, UInt8) = (250, 219, 97)
        let dir = CGPoint(x: sin(stroke) * 15, y: cos(stroke) * 15)
        return { p in
            let dx = Double(p.x - center.x), dy = Double(p.y - center.y)
            guard abs(dx) < 24, abs(dy) < 24 else { return nil }
            // Into the kayak's frame: +x is the bow.
            let lx = dx * ca - dy * sa, ly = dx * sa + dy * ca
            if lx * lx + ly * ly < 3.6 * 3.6 { return paddler }
            if (lx / 17) * (lx / 17) + (ly / 6.4) * (ly / 6.4) < 1 { return hull }
            // The paddle: a segment through the paddler, blades at its ends.
            let t = max(-1, min(1, (lx * Double(dir.x) + ly * Double(dir.y)) / Double(dir.x * dir.x + dir.y * dir.y)))
            let px = lx - t * Double(dir.x), py = ly - t * Double(dir.y)
            if px * px + py * py < 2.6 * 2.6, abs(t) > 0.6 { return blade }
            return nil
        }
    }
}
