import AtollCore
import CoreGraphics
import Foundation
import XCTest

/// The desktop-details fixture: a disk, two apps, an alias beside its original,
/// old files and a fresh screenshot, judged at this moment.
private let fixtureNow = Date(timeIntervalSince1970: 1_797_500_000)

private func detailItems() throws -> (items: [LandmarkItem], params: TerrainParams) {
    let l = try layout("desktop-details")
    let rects = iconRects(layout: l, screen: builtIn, measure: stubMeasure)
    let byID = Dictionary(uniqueKeysWithValues: l.items.map { ($0.id, $0) })
    let items = rects.map { r in
        let item = byID[r.itemID]!
        return LandmarkItem(id: item.id, kind: item.kind, name: item.name, modified: item.modified, bounds: r.bounds)
    }
    let theme = try shippedThemes().first { $0.id == "beach" }!
    let params = terrainParams(theme: theme, settings: .defaults, screen: builtIn, itemCount: items.count)
    return (items, params)
}

private func plan(_ items: [LandmarkItem], _ params: TerrainParams) -> DesktopFeatures {
    let shapes = items.map { TerrainShape(rect: $0.bounds) }
    let size = builtIn.pixelSize
    return planDesktopFeatures(
        items: items, bounds: CGRect(origin: .zero, size: size), scale: 2, distance: params.distance,
        amplitude: params.windingAmplitude, field: { fieldValue(at: $0, shapes: shapes, params: params) }, now: fixtureNow
    )
}

final class LandmarkTests: XCTestCase {
    func testFixtureReadsModificationDates() throws {
        let l = try layout("desktop-details")
        XCTAssertEqual(l.items.count, 11)
        XCTAssertNotNil(l.items[0].modified)
        XCTAssertEqual(l.items[0].kind, .disk)
    }

    func testEachKindGetsItsLandmark() throws {
        let (items, params) = try detailItems()
        let f = plan(items, params)
        let kinds = Dictionary(grouping: f.landmarks, by: \.kind).mapValues(\.count)
        XCTAssertEqual(kinds[.lighthouse], 2, "one lighthouse per app")
        XCTAssertEqual(kinds[.volcano], 1, "one volcano per disk")
        XCTAssertEqual(kinds[.bottle], 1, "the fresh screenshot gets a bottle")
        XCTAssertGreaterThan(kinds[.stone] ?? 0, 0, "the alias gets stepping stones")
    }

    func testLandmarksStayInWaterAndClearOfLabels() throws {
        let (items, params) = try detailItems()
        let shapes = items.map { TerrainShape(rect: $0.bounds) }
        let rects = items.map(\.bounds)
        for l in plan(items, params).landmarks where l.kind != .bridge {
            let f = fieldValue(at: l.position, shapes: shapes, params: params) - params.windingAmplitude
            XCTAssertGreaterThan(f, 0, "\(l.kind) sits in water whatever the coast noise draws")
            XCTAssertGreaterThan(distanceToRects(l.position, rects: rects, scale: 2), l.kind.size + VisitorRules.iconClearance)
        }
    }

    func testBridgesNeverTouchALabel() throws {
        let (items, params) = try detailItems()
        let rects = items.map(\.bounds)
        for l in plan(items, params).landmarks where l.kind == .bridge {
            XCTAssertGreaterThan(distanceToRects(l.position, rects: rects, scale: 2), LandmarkKind.bridge.size)
        }
    }

    func testPlanIsDeterministic() throws {
        let (items, params) = try detailItems()
        XCTAssertEqual(plan(items, params), plan(items, params))
    }

    func testCloseIslandsGetABridgeAndFarOnesAFerry() throws {
        let screen = ScreenGeometry(displayUUID: builtIn.displayUUID, frame: CGRect(x: 0, y: 0, width: 1400, height: 900), scale: 1)
        let theme = try shippedThemes().first { $0.id == "beach" }!
        let params = terrainParams(theme: theme, settings: .defaults, screen: screen, itemCount: 3)
        let a = LandmarkItem(id: "a", kind: .folder, name: "A", bounds: CGRect(x: 100, y: 400, width: 80, height: 90))
        let near = LandmarkItem(id: "b", kind: .folder, name: "B", bounds: CGRect(x: 380, y: 400, width: 80, height: 90))
        let far = LandmarkItem(id: "c", kind: .folder, name: "C", bounds: CGRect(x: 1100, y: 400, width: 80, height: 90))
        let items = [a, near, far]
        let shapes = items.map { TerrainShape(rect: $0.bounds) }
        let f = planDesktopFeatures(
            items: items, bounds: CGRect(x: 0, y: 0, width: 1400, height: 900), scale: 1, distance: params.distance,
            amplitude: params.windingAmplitude,
            field: { fieldValue(at: $0, shapes: shapes, params: params) }, now: fixtureNow
        )
        XCTAssertFalse(f.landmarks.filter { $0.kind == LandmarkKind.bridge }.isEmpty)
        XCTAssertEqual(f.ferries.count, 1)
    }

    func testFerryWaitsThenCrosses() {
        let route = FerryRoute(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 140, y: 0))
        XCTAssertEqual(route.position(at: 1, scale: 1).point, CGPoint(x: 0, y: 0))
        let crossing = FerryRoute.dwell + 140 / FerryRoute.speed
        XCTAssertEqual(Double(route.position(at: crossing + 1, scale: 1).point.x), 140, accuracy: 0.001)
        XCTAssertEqual(route.position(at: crossing + 1, scale: 1).heading, .pi, accuracy: 0.001)
        let mid = Double(route.position(at: FerryRoute.dwell + crossing / 2 - FerryRoute.dwell / 2, scale: 1).point.x)
        XCTAssertGreaterThan(mid, 0)
        XCTAssertLessThan(mid, 140)
    }

    func testMossAndSwell() {
        XCTAssertEqual(mossAmount(modified: fixtureNow.addingTimeInterval(-10 * 86_400), now: fixtureNow), 0)
        XCTAssertEqual(mossAmount(modified: fixtureNow.addingTimeInterval(-400 * 86_400), now: fixtureNow), 1)
        XCTAssertEqual(mossAmount(modified: nil, now: fixtureNow), 0)
        XCTAssertEqual(clutterSwell(itemCount: 8), 0)
        XCTAssertEqual(clutterSwell(itemCount: 35), 0.5)
        XCTAssertEqual(clutterSwell(itemCount: 200), 1)
    }

    func testNames() {
        XCTAssertTrue(isScreenshot(name: "Screenshot 2026-12-18 at 09.41.12.png"))
        XCTAssertTrue(isScreenshot(name: "CleanShot 2026-12-18.png"))
        XCTAssertFalse(isScreenshot(name: "notes.md"))
        XCTAssertEqual(aliasOriginalName("Projects alias"), "Projects")
        XCTAssertNil(aliasOriginalName("alias"))
    }
}

final class SceneLinkTests: XCTestCase {
    func testRoundTrip() throws {
        let theme = try shippedThemes().first { $0.id == "beach" }!
        let url = try XCTUnwrap(encodeSceneLink(theme))
        XCTAssertEqual(url.scheme, "atoll")
        let payload = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value)
        XCTAssertFalse(payload.contains("=") || payload.contains("+") || payload.contains("/"), "base64url without padding")
        XCTAssertEqual(try decodeSceneLink(url).get(), theme)
    }

    /// The Scene Lab writes compact JSON with defaults left out; the app fills them in.
    func testDecodesTheLabsCompactForm() throws {
        let json = ##"{"id":"lab-sea","name":"Lab Sea","generator":"shore","priority":"P1","palette":{"plate":"#8E6F45","edge":"#C2A77A","line":"#F6FAF8","near":"#7ED8D2","far":"#1FA2B5","accent":"#FFFFFF","shadow":"#0F6170"}}"##
        let url = URL(string: "atoll://scene?c=\(base64URLEncode(Data(json.utf8)))")!
        let theme = try decodeSceneLink(url).get()
        XCTAssertEqual(theme.id, "lab-sea")
        XCTAssertEqual(theme.bands, .standard)
        XCTAssertEqual(theme.style, .painted)
        XCTAssertEqual(theme.decorations, [])
    }

    func testRefusesIllegiblePlatesAndBadIDs() throws {
        var theme = try shippedThemes().first { $0.id == "beach" }!
        theme.palette.plate = RGB(hex: "#EEEEEE")!
        guard case .failure(.illegible) = decodeSceneLink(encodeSceneLink(theme)!) else { return XCTFail("illegible accepted") }
        var bad = try shippedThemes().first { $0.id == "beach" }!
        bad.id = "../evil"
        XCTAssertEqual(decodeSceneLink(encodeSceneLink(bad)!), .failure(.badID))
        XCTAssertEqual(decodeSceneLink(URL(string: "https://example.com")!), .failure(.notASceneLink))
    }
}
