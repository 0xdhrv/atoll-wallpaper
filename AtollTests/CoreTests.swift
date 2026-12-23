import AtollCore
import CoreGraphics
import Foundation
import XCTest

/// Rough system-font measure: 0.55 × text size per character.
let stubMeasure: TextMeasure = { text, size in CGFloat(text.count) * size * 0.55 }

let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

func fixture(_ name: String) throws -> FinderReply {
    let url = repoRoot.appendingPathComponent("AtollTests/Fixtures/\(name).json")
    return try JSONDecoder().decode(FinderReply.self, from: Data(contentsOf: url))
}

func layout(_ name: String, at date: Date = Date(timeIntervalSince1970: 1_000)) throws -> IconLayout {
    parseFinderReply(try fixture(name), readAt: date)
}

let builtIn = ScreenGeometry(
    displayUUID: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
    frame: CGRect(x: 0, y: 0, width: 1512, height: 982), scale: 2
)
let externalLeft = ScreenGeometry(
    displayUUID: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
    frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080), scale: 1
)

func shippedThemes() throws -> [ThemeDefinition] {
    let dir = repoRoot.appendingPathComponent("Atoll/Themes")
    let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "json" }
    return loadThemes(try files.map { try Data(contentsOf: $0) }).themes
}

final class ReadingTests: XCTestCase {
    func testRunningExampleParses() throws {
        let l = try layout("running-example")
        XCTAssertEqual(l.items.count, 9)
        XCTAssertEqual(l.items[0].kind, .disk)
        XCTAssertEqual(l.items[1].kind, .folder)
        XCTAssertEqual(l.items[3].kind, .app)
        XCTAssertEqual(l.items[3].displayName, "Calico")
        XCTAssertEqual(l.options, IconViewOptions(iconSize: 64, textSize: 12, labelPosition: .bottom))
    }

    /// FR-01 example: 64 × 64 image centred on (1440, 620), 2-line 144 × 30 label below.
    func testScreenshotRect() throws {
        let l = try layout("running-example")
        let shot = l.items[8]
        XCTAssertEqual(shot.globalCenter, CGPoint(x: 1440, y: 620))
        let r = iconRectInPoints(item: shot, options: l.options, measure: stubMeasure)
        XCTAssertEqual(r.image, CGRect(x: 1408, y: 588, width: 64, height: 64))
        XCTAssertEqual(r.label.width, 144)
        XCTAssertEqual(r.label.height, 30)
        XCTAssertEqual(r.label.minY, 656)
        XCTAssertEqual(r.label.midX, 1440)
    }

    func testIconRectsArePixels() throws {
        let rects = iconRects(layout: try layout("running-example"), screen: builtIn, measure: stubMeasure)
        XCTAssertEqual(rects.count, 9)
        XCTAssertEqual(rects[8].image, CGRect(x: 2816, y: 1176, width: 128, height: 128))
    }

    func testEmptyAndHiddenDesktop() throws {
        XCTAssertTrue(try layout("empty").items.isEmpty)
        XCTAssertTrue(try layout("desktop-hidden").items.isEmpty)
        let s = syncState(previous: .loading, result: .layout(try layout("desktop-hidden"), placed: 0), now: Date())
        XCTAssertEqual(s, .noInput(at: Date(timeIntervalSince1970: 1_000)))
    }

    func testLongFilenameWrapsToTwoLines() throws {
        let l = try layout("long-filename")
        let r = iconRectInPoints(item: l.items[0], options: l.options, measure: stubMeasure)
        XCTAssertEqual(r.label.width, 144)
        XCTAssertEqual(r.label.height, 30)
    }

    func testLargeIconsLabelRight() throws {
        let l = try layout("large-right")
        XCTAssertEqual(l.options.labelPosition, .right)
        let r = iconRectInPoints(item: l.items[0], options: l.options, measure: stubMeasure)
        XCTAssertEqual(r.image.width, 128)
        XCTAssertEqual(r.label.minX, r.image.maxX + 6)
        XCTAssertEqual(r.label.midY, r.image.midY)
        XCTAssertEqual(r.label.height, 20)
    }

    func testTwoDisplaysExternalLeft() throws {
        let a = assignToScreens(try layout("two-displays"), screens: [builtIn, externalLeft], measure: stubMeasure)
        XCTAssertEqual(a.byScreen[externalLeft.displayUUID]?.map(\.itemID), ["file:Left.txt"])
        XCTAssertEqual(a.byScreen[builtIn.displayUUID]?.map(\.itemID), ["file:Main.txt"])
        // Scale 1 on the external: x = -960 - (-1920) - 32.
        XCTAssertEqual(a.byScreen[externalLeft.displayUUID]?.first?.image.minX, 928)
        XCTAssertTrue(a.unplaced.isEmpty)
    }

    func testHalfOffscreenIsPartialNotClamped() throws {
        let l = try layout("half-offscreen")
        let a = assignToScreens(l, screens: [builtIn], measure: stubMeasure)
        XCTAssertEqual(a.unplaced.map(\.name), ["edge.png"])
        XCTAssertEqual(a.placedCount, 1)
        let s = syncState(previous: .loading, result: .layout(l, placed: a.placedCount), now: Date())
        XCTAssertEqual(statusLine(s), "Synced · 1 of 2 icons placed")
    }

    func testLayoutHash() throws {
        let a = try layout("running-example", at: Date(timeIntervalSince1970: 1))
        let b = try layout("running-example", at: Date(timeIntervalSince1970: 99))
        XCTAssertEqual(layoutHash(a), layoutHash(b), "readAt must not affect the hash")
        XCTAssertNotEqual(layoutHash(a), layoutHash(try layout("running-example-moved")))    }

    func testDiff() throws {
        let a = try layout("running-example"), b = try layout("running-example-moved")
        XCTAssertEqual(diffLayouts(old: a, new: b), [
            .move(id: "file:Screenshot 2026-12-01 at 5.10.42 PM.png", from: CGPoint(x: 1440, y: 620), to: CGPoint(x: 756, y: 491)),
        ])
        var c = a
        c.items.removeLast()
        c.items.append(DesktopItem(name: "new.txt", kind: .file, globalCenter: CGPoint(x: 10, y: 10)))
        XCTAssertEqual(diffLayouts(old: a, new: c), [
            .sink(id: "file:Screenshot 2026-12-01 at 5.10.42 PM.png"),
            .grow(id: "file:new.txt"),
        ])
    }

    func testSixHundredItemsAreCapped() throws {
        let l = try layout("600-items")
        let rects = iconRects(layout: l, screen: builtIn, measure: stubMeasure).map(\.bounds)
        XCTAssertEqual(rects.count, 600)
        let capped = capRects(rects, maxCount: 512, cellPixels: 64 * 2)
        XCTAssertLessThanOrEqual(capped.count, 512)
        for r in rects {
            let covered = capped.filter { $0.intersects(r) }.reduce(CGRect.null) { $0.union($1) }
            XCTAssertTrue(covered.contains(r), "rect \(r) lost its land")
        }
        let s = syncState(previous: .loading, result: .layout(l, placed: 600), now: l.readAt)
        XCTAssertEqual(statusLine(s, now: l.readAt), "Synced just now · 600 icons")
    }
}

final class TerrainTests: XCTestCase {
    let beach = ThemeDefinition(
        id: "beach", name: "Beach", generator: .shore,
        palette: ThemePalette(
            plate: RGB(hex: "#8E6F45")!, edge: .white, line: .white, near: .white, far: .white, accent: .white, shadow: .white
        )
    )

    func params(distance: Double = 85, winding: Double = 34, scale: CGFloat = 2) -> TerrainParams {
        var s = ThemeSettings()
        s.distance = distance
        s.winding = winding
        var screen = builtIn
        screen.scale = scale
        return terrainParams(theme: beach, settings: s, screen: screen, itemCount: 2)
    }

    func icon(at p: CGPoint, scale: CGFloat = 2) -> CGRect {
        CGRect(x: (p.x - 32) * scale, y: (p.y - 32) * scale, width: 64 * scale, height: 94 * scale)
    }

    /// Worst-case coast value: field plus maximum noise.
    func worstS(_ p: CGPoint, _ shapes: [TerrainShape], _ prm: TerrainParams) -> Double {
        fieldValue(at: p, shapes: shapes, params: prm) + prm.windingAmplitude
    }

    func testIconsThirtyApartShareAnIsland() {
        let prm = params()
        let a = icon(at: CGPoint(x: 400, y: 400)), b = icon(at: CGPoint(x: 494, y: 400)) // 30 pt gap
        let shapes = [TerrainShape(rect: a), TerrainShape(rect: b)]
        let mid = CGPoint(x: (a.maxX + b.minX) / 2, y: a.midY)
        XCTAssertLessThan(worstS(mid, shapes, prm), 0)
    }

    func testIconsFourHundredApartAreTwoIslands() {
        let prm = params(winding: 0)
        let a = icon(at: CGPoint(x: 300, y: 400)), b = icon(at: CGPoint(x: 764, y: 400)) // 400 pt gap
        let shapes = [TerrainShape(rect: a), TerrainShape(rect: b)]
        let mid = CGPoint(x: (a.maxX + b.minX) / 2, y: a.midY)
        XCTAssertGreaterThan(fieldValue(at: mid, shapes: shapes, params: prm), 0)
    }

    /// At the slider minimum (and maximum winding, with or without pixel art),
    /// every point within 12 pt of a label stays on dry sand, even after
    /// pixel snapping moves the sample by up to half a cell's diagonal.
    func testPlateClampAtMinimumDistance() {
        for winding in [0.0, 34, 100] {
            for pixel in [false, true] {
                var s = ThemeSettings()
                s.distance = SettingKey.distance.range.lowerBound
                s.winding = winding
                s.pixelArt = pixel
                s.pixelSize = 8
                let prm = terrainParams(theme: beach, settings: s, screen: builtIn, itemCount: 2)
                let r = icon(at: CGPoint(x: 600, y: 500))
                let shapes = [TerrainShape(rect: r)]
                let reach = (12 + s.pixelCell * 2.0.squareRoot() / 2) * 2 // pixels at scale 2
                for i in 0..<360 {
                    let a = Double(i) * .pi / 180
                    // Point at Euclidean distance `reach` from the rect.
                    let cx = cos(a) > 0 ? Double(r.maxX) : Double(r.minX)
                    let cy = sin(a) > 0 ? Double(r.maxY) : Double(r.minY)
                    let edge = CGPoint(x: abs(cos(a)) < 0.7 ? Double(r.midX) + cos(a) * Double(r.width) / 2 : cx,
                                       y: abs(sin(a)) < 0.7 ? Double(r.midY) + sin(a) * Double(r.height) / 2 : cy)
                    let p = CGPoint(x: Double(edge.x) + cos(a) * reach, y: Double(edge.y) + sin(a) * reach)
                    XCTAssertLessThanOrEqual(worstS(p, shapes, prm), prm.bands.plate - 2.9,
                                             "winding \(winding) pixel \(pixel) angle \(i)")
                }
            }
        }
    }

    func testSeedIsStable() {
        let u = builtIn.displayUUID
        XCTAssertEqual(terrainSeed(themeID: "beach", displayUUID: u), terrainSeed(themeID: "beach", displayUUID: u))
        XCTAssertNotEqual(terrainSeed(themeID: "beach", displayUUID: u), terrainSeed(themeID: "meadow", displayUUID: u))
    }

    func testGrowingStartsAtZero() {
        let prm = params(winding: 100)
        let r = icon(at: CGPoint(x: 756, y: 491))
        let shape = TerrainShape(rect: r, t: 0.0001)
        XCTAssertGreaterThan(worstS(CGPoint(x: r.midX, y: r.midY), [shape], prm) - 2 * prm.windingAmplitude, 0)
    }

    func testIsletSize() {
        // A lone 64 pt icon (no label) gets an islet roughly 64 + 2 × 85 = 234 pt across.
        let prm = params(winding: 0, scale: 1)
        let r = CGRect(x: 724, y: 459, width: 64, height: 64)
        let shapes = [TerrainShape(rect: r)]
        var x = Double(r.maxX)
        while fieldValue(at: CGPoint(x: x, y: Double(r.midY)), shapes: shapes, params: prm) < 0 { x += 1 }
        XCTAssertEqual((x - Double(r.midX)) * 2, 234, accuracy: 4)
    }

    func testClutterTide() {
        XCTAssertEqual(clutterTide(itemCount: 9), 0)
        XCTAssertEqual(clutterTide(itemCount: 30), 20)
        XCTAssertEqual(clutterTide(itemCount: 31), 40)
    }

    func testIslandGroupsAndNames() {
        let rects = [CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: 20, y: 0, width: 10, height: 10), CGRect(x: 900, y: 0, width: 10, height: 10)]
        XCTAssertEqual(islandGroups(rects: rects, joinDistance: 170), [[0, 1], [2]])
        let folder = DesktopItem(name: "Projects", kind: .folder, globalCenter: .zero)
        let file = DesktopItem(name: "a.txt", kind: .file, globalCenter: .zero)
        XCTAssertEqual(islandName(items: [folder, file]), "Projects")
        XCTAssertNil(islandName(items: [folder, folder]))
        XCTAssertNil(islandName(items: [file]))
    }
}

final class AnimatorTests: XCTestCase {
    let r = CGRect(x: 100, y: 100, width: 128, height: 188)

    func testGrowAndSink() {
        var a = TerrainAnimator()
        a.setTarget([(id: "x", rect: r)], now: 0, animate: true)
        XCTAssertTrue(a.isAnimating(at: 0.3))
        XCTAssertEqual(a.shapes(at: 0.6).first?.t ?? 0, 1, accuracy: 1e-9)
        XCTAssertFalse(a.isAnimating(at: 0.61))
        a.setTarget([], now: 1, animate: true)
        XCTAssertEqual(a.shapes(at: 1.0).first?.t ?? 0, 1, accuracy: 1e-9)
        XCTAssertTrue(a.shapes(at: 1.6).isEmpty)
        a.prune(now: 2)
        XCTAssertTrue(a.settledRects.isEmpty)
    }

    func testLongMoveSinksAndRegrows() {
        var a = TerrainAnimator()
        a.setTarget([(id: "x", rect: r)], now: 0, animate: false)
        let far = r.offsetBy(dx: 1200, dy: 0)
        a.setTarget([(id: "x", rect: far)], now: 1, animate: true)
        let mid = a.shapes(at: 1.3)
        XCTAssertEqual(mid.count, 2)
        XCTAssertEqual(a.settledRects, [far])
    }

    func testShortMoveSlides() {
        var a = TerrainAnimator()
        a.setTarget([(id: "x", rect: r)], now: 0, animate: false)
        a.setTarget([(id: "x", rect: r.offsetBy(dx: 100, dy: 0))], now: 1, animate: true)
        XCTAssertEqual(a.shapes(at: 1.3).count, 1)
        XCTAssertEqual(Double(a.shapes(at: 1.3)[0].center.x), Double(r.midX) + 50, accuracy: 1)
    }

    func testFinishAllJumpsToEnd() {
        var a = TerrainAnimator()
        a.setTarget([(id: "x", rect: r)], now: 0, animate: true)
        a.finishAll(now: 0.1)
        XCTAssertFalse(a.isAnimating(at: 0.1))
        XCTAssertEqual(a.shapes(at: 0.1).first?.t, 1)
    }
}

final class ThemeTests: XCTestCase {
    func testShippedThemesAllLegible() throws {
        let dir = repoRoot.appendingPathComponent("Atoll/Themes")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }
        let (themes, rejected) = loadThemes(try files.map { try Data(contentsOf: $0) })
        XCTAssertEqual(rejected, [])
        XCTAssertEqual(themes.count, 16)
        XCTAssertEqual(themes.prefix(2).map(\.id), ["beach", "meadow"])
    }

    func testLowContrastThemeIsRefused() throws {
        let json = """
        {"id":"bad","name":"Bad","generator":"shore","palette":{"plate":"#F5EBD7","edge":"#FFFFFF","line":"#FFFFFF","near":"#FFFFFF","far":"#FFFFFF","accent":"#FFFFFF","shadow":"#FFFFFF"}}
        """
        let (themes, rejected) = loadThemes([Data(json.utf8)])
        XCTAssertTrue(themes.isEmpty)
        XCTAssertEqual(rejected, ["bad"])
    }

    func testFirstFileWithAnIDWins() throws {
        let dir = repoRoot.appendingPathComponent("Atoll/Themes")
        let shipped = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.map { try Data(contentsOf: $0) }
        let mine = """
        {"id":"beach","name":"Zz My Beach","generator":"shore","priority":"P2","palette":{"plate":"#7A4E3A","edge":"#E0A878","line":"#FFF3E6","near":"#F2B880","far":"#C8566B","accent":"#FFFFFF","shadow":"#5A2338"}}
        """
        let themes = loadThemes([Data(mine.utf8)] + shipped).themes
        XCTAssertEqual(themes.count, 16)
        XCTAssertEqual(themes.filter { $0.id == "beach" }.map(\.name), ["Zz My Beach"])
    }

    func testSettingsSchema() throws {
        let themes = try shippedThemes()
        let beach = themes.first { $0.id == "beach" }!
        let meadow = themes.first { $0.id == "meadow" }!
        XCTAssertEqual(beach.settingsSchema, [.brightness, .visitors, .pixelArt, .pixelSize, .height, .distance, .winding])
        XCTAssertEqual(meadow.settingsSchema, [.brightness, .visitors, .pixelArt, .pixelSize, .height, .cloudSize, .cloudCover])
        XCTAssertEqual(SettingKey.distance.format(85), "85 pt")
        XCTAssertEqual(SettingKey.winding.format(34), "34")
        XCTAssertEqual(SettingKey.cloudCover.format(30), "30%")
    }

    func testOldSavedSettingsKeepTheirValues() throws {
        let old = Data(#"{"brightness":80,"distance":100,"winding":50,"cloudSize":72,"cloudCover":30,"visitors":false}"#.utf8)
        let s = try JSONDecoder().decode(ThemeSettings.self, from: old)
        XCTAssertEqual(s.distance, 100)
        XCTAssertFalse(s.visitors)
        XCTAssertTrue(s.pixelArt)
        XCTAssertEqual(s.pixelSize, 3)
    }

    func testSettingsClamp() {
        var s = ThemeSettings()
        s[.distance] = 500
        XCTAssertEqual(s.distance, 160)
        s[.brightness] = 0
        XCTAssertEqual(s.brightness, 40)
    }
}

final class SyncTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 10_000)

    func testStaleAfterSuccess() throws {
        let l = try layout("running-example", at: t0)
        var s = syncState(previous: .firstRun, result: .started, now: t0)
        XCTAssertEqual(s, .loading)
        s = syncState(previous: s, result: .layout(l, placed: 9), now: t0)
        XCTAssertEqual(statusLine(s, now: t0), "Synced just now · 9 icons")
        s = syncState(previous: s, result: .failed(.timeout), now: t0 + 120)
        XCTAssertEqual(s, .stale(since: t0))
        XCTAssertEqual(statusLine(s, now: t0 + 120), "Last synced 2 min ago")
        XCTAssertTrue(s.needsBadge)
        s = syncState(previous: s, result: .failed(.timeout), now: t0 + 240)
        XCTAssertEqual(s, .stale(since: t0), "freshness comes from the last good read")
    }

    func testPermission() {
        var s = syncState(previous: .loading, result: .failed(.permissionDenied), now: t0)
        XCTAssertEqual(statusLine(s), "Finder access needed")
        XCTAssertEqual(panelMessage(s, generator: .shore),
                       "Atoll can't see where your icons are. Allow Atoll under Privacy & Security → Automation → Finder.")
        s = syncState(previous: s, result: .failed(.timeout), now: t0)
        XCTAssertEqual(s, .permissionNeeded)
    }

    func testPausedAndOff() {
        let s = SyncState.complete(count: 9, at: t0)
        XCTAssertEqual(statusLine(displayState(sync: s, isOff: false, pause: .lowPower)), "Paused · Low Power Mode")
        XCTAssertEqual(statusLine(displayState(sync: s, isOff: false, pause: .battery)), "Paused · On battery")
        XCTAssertEqual(statusLine(displayState(sync: s, isOff: false, pause: .user)), "Paused · By you")
        XCTAssertEqual(statusLine(displayState(sync: s, isOff: true, pause: .user)), "Wallpaper off")
        XCTAssertEqual(statusLine(.firstRun), "Set up Atoll…")
        XCTAssertEqual(statusLine(.loading), "Reading your desktop…")
    }

    func testNoInputCopy() {
        let s = SyncState.noInput(at: t0)
        XCTAssertEqual(statusLine(s), "No icons on the desktop")
        XCTAssertEqual(panelMessage(s, generator: .shore),
                       "Your desktop is empty, so the whole screen is open water. Drop a file on the desktop to raise an island.")
        XCTAssertEqual(panelMessage(s, generator: .canopy),
                       "Your desktop is empty, so the whole screen is open meadow. Drop a file on the desktop to gather a cloud.")
        XCTAssertEqual(panelMessage(.partial(placed: 9, total: 11, at: t0), generator: .shore),
                       "2 items are off-screen, so they don't get land.")
    }
}

final class VisitorTests: XCTestCase {
    func testVisitorsKeepClearOfIcons() throws {
        let screen = builtIn
        let rects = iconRects(layout: try layout("running-example-moved"), screen: screen, measure: stubMeasure).map(\.bounds)
        var s = ThemeSettings()
        s.winding = 100
        let theme = ThemeDefinition(id: "beach", name: "Beach", generator: .shore,
                                    palette: ThemePalette(plate: RGB(hex: "#8E6F45")!, edge: .white, line: .white, near: .white, far: .white, accent: .white, shadow: .white))
        let prm = terrainParams(theme: theme, settings: s, screen: screen, itemCount: rects.count)
        let shapes = rects.map { TerrainShape(rect: $0) }
        let field: FieldSampler = { fieldValue(at: $0, shapes: shapes, params: prm) - prm.windingAmplitude }
        let bounds = CGRect(origin: .zero, size: screen.pixelSize)
        var visitors = spawnVisitors(kind: .kayak, count: 2, bounds: bounds, rects: rects, scale: 2, field: field, seed: 7)
        XCTAssertEqual(visitors.count, 2)
        var rng = SplitMix64(seed: 1)
        for _ in 0..<600 {
            visitors = visitors.map { stepVisitor($0, dt: 1.0 / 30, bounds: bounds, rects: rects, scale: 2, field: field, rng: &rng) }
            for v in visitors {
                XCTAssertGreaterThan(distanceToRects(v.position, rects: rects, scale: 2), VisitorRules.iconClearance)
                XCTAssertGreaterThan(field(v.position), VisitorRules.openWater)
            }
        }
    }
}

final class IsoTests: XCTestCase {
    func testProjectionRoundTrips() {
        let p = CGPoint(x: 120, y: -45)
        let back = isoToScreen(isoToWorld(p))
        XCTAssertEqual(back.x, p.x, accuracy: 1e-9)
        XCTAssertEqual(back.y, p.y, accuracy: 1e-9)
        XCTAssertEqual(isoWorldHeading(0), -.pi / 4, accuracy: 1e-9)
    }

    /// Every label corner sits on the flat plate of its island top, for any coast the noise can draw.
    func testLabelsSitOnIslandTops() throws {
        let screen = builtIn
        let rects = iconRects(layout: try layout("running-example-moved"), screen: screen, measure: stubMeasure).map(\.bounds)
        for generator in [GeneratorKind.shore, .canopy] {
            let theme = ThemeDefinition(id: "t", name: "T", generator: generator,
                                        palette: ThemePalette(plate: RGB(hex: "#8E6F45")!, edge: .white, line: .white, near: .white, far: .white, accent: .white, shadow: .white))
            for pixelArt in [true, false] {
                var s = ThemeSettings()
                s.pixelArt = pixelArt
                s.winding = 100
                let prm = terrainParams(theme: theme, settings: s, screen: screen, itemCount: rects.count)
                let scale = Double(screen.scale)
                let grid = IsoGrid(size: CGSize(width: screen.frame.width, height: screen.frame.height), cell: prm.pixelCell, height: s.height, generator: generator)
                let world = rects.map { isoShape(TerrainShape(rect: $0), scale: scale, top: grid.heights.top, generator: generator) }
                let wp = isoParams(prm, tile: grid.tile)
                for r in rects {
                    for c in [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)] {
                        let top = CGPoint(x: c.x, y: c.y + grid.heights.top * scale)
                        let f = isoGround(top, scale: scale, world: world, params: wp)
                        XCTAssertLessThanOrEqual(f + prm.windingAmplitude + grid.tile * 0.5.squareRoot(), theme.bands.plate, "\(generator) pixelArt=\(pixelArt)")
                    }
                }
            }
        }
    }

    func testHashMatchesShader() {
        // Same bits as hash21() in Terrain.msl and the web shader.
        XCTAssertEqual(isoHash21(0, 0), 0)
        XCTAssertNotEqual(isoHash21(57, 3), isoHash21(58, 3))
        XCTAssertEqual(isoHash21(-1.5, 2.2), isoHash21(-2, 2))
    }
}
