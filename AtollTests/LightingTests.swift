import AtollCore
import Foundation
import XCTest

final class LightingTests: XCTestCase {
    func testOKLabRoundTrip() {
        for hex in ["#8E6F45", "#1FA2B5", "#FFFFFF", "#000000", "#627189", "#D98BB0"] {
            let c = RGB(hex: hex)!
            let back = RGB(oklab: c.oklab)
            XCTAssertEqual(back.r, c.r, accuracy: 0.002, hex)
            XCTAssertEqual(back.g, c.g, accuracy: 0.002, hex)
            XCTAssertEqual(back.b, c.b, accuracy: 0.002, hex)
        }
    }

    func testOutOfGamutKeepsLightness() {
        let wild = OKLab(L: 0.7, chroma: 0.4, hue: 150)
        let rgb = RGB(oklab: wild)
        XCTAssertEqual(rgb.oklab.L, 0.7, accuracy: 0.01)
        XCTAssertLessThan(rgb.oklab.chroma, 0.4)
    }

    func testPhasesAcrossTheDay() {
        let june = 172
        XCTAssertEqual(lighting(minutes: 12 * 60, dayOfYear: june).day, 1, accuracy: 1e-9)
        XCTAssertEqual(lighting(minutes: 1 * 60, dayOfYear: june).night, 1, accuracy: 1e-9)
        let (rise, set) = sunTimes(dayOfYear: june)
        XCTAssertEqual(lighting(minutes: rise, dayOfYear: june).dominant, .dawn)
        XCTAssertEqual(lighting(minutes: set, dayOfYear: june).dominant, .dusk)
        // December days are shorter than June days.
        let dec = sunTimes(dayOfYear: 355)
        XCTAssertLessThan(dec.sunset - dec.sunrise, set - rise)
    }

    func testWeightsSumToOneAndChangeSmoothly() {
        var previous = lighting(minutes: 0, dayOfYear: 100)
        for m in stride(from: 1.0, through: 1440, by: 1) {
            let l = lighting(minutes: m, dayOfYear: 100)
            XCTAssertEqual(l.dawn + l.day + l.dusk + l.night, 1, accuracy: 1e-9)
            let jump = abs(l.day - previous.day) + abs(l.night - previous.night) + abs(l.dawn - previous.dawn) + abs(l.dusk - previous.dusk)
            XCTAssertLessThan(jump, 0.1, "jump at minute \(m)")
            previous = l
        }
    }

    /// The filename plate passes 4.5:1 against white at every moment, in every season, for every theme.
    func testEveryThemeIsLegibleAllDay() throws {
        for theme in try shippedThemes() {
            for doy in [1, 80, 172, 266, 355] {
                for m in stride(from: 0.0, to: 1440, by: 10) {
                    let p = theme.palette(for: lighting(minutes: m, dayOfYear: doy))
                    XCTAssertGreaterThanOrEqual(contrastRatio(p.plate, .white), 4.5, "\(theme.id) day \(doy) minute \(m)")
                }
            }
        }
    }

    func testLightTintsWithoutPassingThroughGreen() throws {
        let themes = try shippedThemes()
        let beach = try XCTUnwrap(themes.first { $0.id == "beach" })
        for phase in [LightPhase.dawn, .dusk] {
            let sea = beach.palette(for: phase).far.oklab
            XCTAssertTrue((190...300).contains(sea.hue), "\(phase) sea hue \(sea.hue)")
            XCTAssertGreaterThan(sea.chroma, 0.05)
        }
        // Wheat stays gold or turns brown at night, and its clouds take no sea glow.
        let wheat = ThemeDefinition(id: "wheat", name: "Wheat", generator: .canopy, palette: ThemePalette(
            plate: RGB(hex: "#6A6880")!, edge: RGB(hex: "#9390A8")!, line: RGB(hex: "#F4EEF2")!, near: RGB(hex: "#DDB45A")!,
            far: RGB(hex: "#B98A3C")!, accent: RGB(hex: "#F2D78A")!, shadow: RGB(hex: "#5A3A34")!))
        let night = wheat.palette(for: .night)
        XCTAssertTrue((40...100).contains(night.far.oklab.hue), "\(night.far.oklab.hue)")
        XCTAssertLessThan(night.line.oklab.chroma, 0.05)
    }

    func testNightIsDarkerThanDay() throws {
        for theme in try shippedThemes() {
            let day = theme.palette(for: .day), night = theme.palette(for: .night)
            XCTAssertLessThan(night.far.oklab.L, day.far.oklab.L, theme.id)
        }
    }
}

final class DecorationTests: XCTestCase {
    func testDecorationsKeepClearOfIcons() throws {
        let l = try layout("running-example-moved")
        let rects = iconRects(layout: l, screen: builtIn, measure: stubMeasure).map(\.bounds)
        for theme in try shippedThemes() where !theme.decorations.isEmpty {
            let prm = terrainParams(theme: theme, settings: .defaults, screen: builtIn, itemCount: rects.count)
            let shapes = rects.map { TerrainShape(rect: $0) }
            let decor = placeDecorations(
                kinds: theme.decorations, count: 24, bounds: CGRect(origin: .zero, size: builtIn.pixelSize),
                rects: rects, scale: 2, field: { fieldValue(at: $0, shapes: shapes, params: prm) },
                amplitude: prm.windingAmplitude, seed: UInt64(prm.seed)
            )
            XCTAssertFalse(decor.isEmpty, theme.id)
            for d in decor {
                XCTAssertGreaterThan(distanceToRects(d.position, rects: rects, scale: 2), d.kind.size + VisitorRules.iconClearance, theme.id)
            }
        }
    }
}
