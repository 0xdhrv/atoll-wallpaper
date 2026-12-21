import AtollCore
import CoreGraphics
import XCTest

final class VisitorMotionTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 1200, height: 800)

    func testVisitorsEscapeCornersWithoutSnapping() {
        for fps in [10.0, 30, 60, 120] {
            var rng = SplitMix64(seed: 17)
            let dt = 1 / fps
            // Point out of a corner with a cursor pushing the visitor toward it.
            var v = Visitor(kind: .birds, position: CGPoint(x: 0.2, y: 0.2), heading: -3 * .pi / 4)
            for _ in 0..<Int(4 * fps) {
                let previous = v
                v = stepVisitor(v, dt: dt, bounds: bounds, rects: [], scale: 2,
                                field: { _ in 500 }, rng: &rng, cursor: CGPoint(x: 60, y: 60))
                XCTAssertTrue(bounds.contains(v.position))
                XCTAssertLessThanOrEqual(abs(v.heading - previous.heading), 3.5 * dt + 1e-9)
                let distance = hypot(v.position.x - previous.position.x, v.position.y - previous.position.y)
                XCTAssertLessThanOrEqual(distance, 2 * v.speed * dt + 1e-9)
            }
            XCTAssertGreaterThan(hypot(v.position.x, v.position.y), 100)
        }
    }

    func testEscapeBetweenCoastAndScreenEdge() {
        var rng = SplitMix64(seed: 17)
        var v = Visitor(kind: .birds, position: CGPoint(x: 4.8, y: 0.2), heading: -.pi / 4)
        let field: FieldSampler = { 45 - $0.x }
        for _ in 0..<120 {
            v = stepVisitor(v, dt: 1.0 / 30, bounds: bounds, rects: [], scale: 1,
                            field: field, rng: &rng, cursor: CGPoint(x: 0, y: 12))
            XCTAssertTrue(bounds.contains(v.position))
            XCTAssertGreaterThan(field(v.position), VisitorRules.openWater)
        }
        XCTAssertGreaterThan(v.position.y, 50)
    }

    func testCatCatchesCornerCursorAndStaysSettledThroughJitter() {
        var rng = SplitMix64(seed: 10)
        var v = Visitor(kind: .cat, position: CGPoint(x: 150, y: 150), heading: 0)
        func advance(_ cursor: CGPoint?) {
            v = stepVisitor(v, dt: 1.0 / 30, bounds: bounds, rects: [], scale: 2,
                            field: { _ in 500 }, rng: &rng, cursor: cursor)
        }
        for _ in 0..<360 { advance(.zero) }
        XCTAssertLessThanOrEqual(hypot(v.position.x, v.position.y), 60)
        let caught = v
        advance(caught.position)
        advance(CGPoint(x: caught.position.x + 66, y: caught.position.y))
        XCTAssertEqual(v.position, caught.position)
        XCTAssertEqual(v.heading, caught.heading)
        XCTAssertGreaterThan(v.phase, caught.phase)
        advance(nil)
        XCTAssertNotEqual(v.position, caught.position)
    }

    func testVisitorCanLeaveCoastalBufferAfterPlay() {
        var rng = SplitMix64(seed: 4)
        var v = Visitor(kind: .kayak, position: CGPoint(x: 120, y: 200), heading: .pi)
        for _ in 0..<120 {
            v = stepVisitor(v, dt: 1.0 / 30, bounds: bounds, rects: [], scale: 1,
                            field: { $0.x - 100 }, rng: &rng)
            XCTAssertGreaterThanOrEqual(v.position.x, 120)
        }
        XCTAssertGreaterThan(v.position.x, 140)
    }
}
