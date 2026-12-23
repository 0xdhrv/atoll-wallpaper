import AtollCore
import Foundation
import XCTest

final class SceneReviewTests: XCTestCase {
    private func theme(_ generator: GeneratorKind, _ colours: [String], visitor: VisitorKind? = nil, decorations: [DecorationKind] = []) -> ThemeDefinition {
        let c = colours.map { RGB(hex: $0)! }
        return ThemeDefinition(
            id: "draft", name: "Draft", generator: generator,
            palette: ThemePalette(plate: c[0], edge: c[1], line: c[2], near: c[3], far: c[4], accent: c[5], shadow: c[6]),
            visitor: visitor, decorations: decorations
        )
    }

    private let beach = ["#8E6F45", "#C2A77A", "#F6FAF8", "#7ED8D2", "#1FA2B5", "#FFFFFF", "#0F6170"]

    func testShippedScenesPass() throws {
        let all = try shippedThemes()
        for t in all { XCTAssertEqual(SceneAuthoring.review(t, among: all).map { "\($0.field): \($0.message)" }, [], t.id) }
    }

    func testFollowingTheNotesSettlesThem() {
        // Flat grey-blue on grey-blue, and a neon scene.
        let drafts = [
            theme(.shore, ["#5A6B7A", "#5A6B7A", "#6A7B8A", "#50708A", "#50708A", "#50708A", "#50708A"]),
            theme(.clearing, ["#5A6B3A", "#5A6B3A", "#A0F0A0", "#00FF40", "#00F040", "#00F040", "#00F040"]),
            theme(.canopy, ["#5A4B9A", "#4A3B8A", "#5A4B9A", "#FF00C8", "#FF10D0", "#FF10D0", "#FFFFFF"]),
        ]
        for draft in drafts {
            var t = draft
            XCTAssertGreaterThan(SceneAuthoring.review(t).count, 3)
            for _ in 0..<6 {
                for n in SceneAuthoring.review(t) {
                    guard let c = n.suggestion else { continue }
                    switch n.field {
                    case "palette.plate": t.palette.plate = c
                    case "palette.edge": t.palette.edge = c
                    case "palette.line": t.palette.line = c
                    case "palette.near": t.palette.near = c
                    case "palette.far": t.palette.far = c
                    case "palette.accent": t.palette.accent = c
                    case "palette.shadow": t.palette.shadow = c
                    default: XCTFail(n.field)
                    }
                }
            }
            XCTAssertEqual(SceneAuthoring.review(t).map { "\($0.field): \($0.message)" }, [], draft.generator.rawValue)
        }
    }

    func testMisplacedLifeAndNearCopies() throws {
        let fields = SceneAuthoring.review(theme(.shore, beach, visitor: .cat, decorations: [.cactus]), among: try shippedThemes()).map(\.field)
        XCTAssertEqual(fields, ["visitor", "decorations", "palette"])
        let trees = SceneAuthoring.review(theme(.clearing, ["#4E7B36", "#5E8A42", "#1D3316", "#2F5A27", "#1F4420", "#4A7A38", "#0F2210"], decorations: [.rock]))
        XCTAssertEqual(trees.map(\.field), ["decorations"])
    }

    func testBrightNightIsNoted() {
        var t = theme(.shore, beach)
        t.dusk = t.palette
        XCTAssertEqual(SceneAuthoring.review(t).map(\.field), ["dusk.far"])
    }

    func testDesignGuideIsAValidSkillAndItsExamplePasses() throws {
        let folder = repoRoot.appendingPathComponent("Atoll/Skills/design-atoll-scene")
        let skill = try XCTUnwrap(MCPSkill(markdown: String(contentsOf: folder.appendingPathComponent("SKILL.md"), encoding: .utf8)))
        XCTAssertEqual(skill.name, folder.lastPathComponent)
        XCTAssertTrue(skill.body.hasPrefix("# Design an Atoll scene"))
        let start = try XCTUnwrap(skill.body.range(of: "```json\n")), rest = skill.body[start.upperBound...]
        let example = try JSONDecoder().decode(JSONValue.self, from: Data(rest[..<XCTUnwrap(rest.range(of: "\n```")).lowerBound].utf8))
        let scene = try SceneAuthoring.parse(example).get()
        XCTAssertEqual(SceneAuthoring.review(scene, among: try shippedThemes()).map(\.message), [])
        for word in VisitorKind.allCases.map(\.rawValue) + DecorationKind.allCases.map(\.rawValue) + GeneratorKind.allCases.map(\.rawValue) {
            XCTAssertTrue(skill.body.contains(word), "the guide never mentions \(word)")
        }
    }
}
