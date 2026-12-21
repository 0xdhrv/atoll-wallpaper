import CoreGraphics
import Foundation

// Scene files written by agents over MCP: the schema they're shown, and the
// checks that turn mistakes into messages an agent can act on.

public enum SceneAuthoring {
    public static let paletteSlots: [(key: String, doc: String)] = [
        ("plate", "Under the filename labels: dry sand, cloud body, clearing grass. Must reach 4.5:1 contrast against white."),
        ("edge", "Edge of the field around icons: wet sand, cloud rim, clearing edge."),
        ("line", "The coast line: foam, cloud highlight, canopy edge shadow."),
        ("near", "Just outside the field: shallows, near ground, canopy near the edge."),
        ("far", "Open space: deep water, open ground, deep canopy. Most of the screen."),
        ("accent", "Sparkles, mottling, blossoms, stars."),
        ("shadow", "Cloud shadows, canopy shadow, ink."),
    ]

    static var paletteSchema: JSONValue {
        var props: [String: JSONValue] = [:]
        for slot in paletteSlots {
            props[slot.key] = ["type": "string", "pattern": "^#[0-9A-Fa-f]{6}$", "description": .string(slot.doc)]
        }
        return [
            "type": "object",
            "properties": .object(props),
            "required": .array(paletteSlots.map { .string($0.key) }),
            "additionalProperties": false,
        ]
    }

    /// JSON Schema of a theme file, as `create_scene` takes it.
    public static var sceneSchema: JSONValue {
        [
            "type": "object",
            "properties": [
                "id": ["type": "string", "pattern": "^[a-z0-9-]{1,48}$", "description": "File name and identity: lowercase letters, digits and dashes."],
                "name": ["type": "string", "description": "Shown in Settings and the menu."],
                "generator": [
                    "type": "string", "enum": .array(GeneratorKind.allCases.map { .string($0.rawValue) }),
                    "description": "shore: land around icons, water outside, foam on the coast. canopy: cloud puffs over each icon, ground outside, offset cloud shadow. clearing: open ground around icons, tree canopy outside.",
                ],
                "priority": ["type": "string", "enum": ["P0", "P1", "P2"], "description": "List order. P0 and P1 scenes join random rotation. Default P0."],
                "palette": paletteSchema.merging(["description": "Day colours. Dawn, dusk and night are derived from them."]),
                "dusk": paletteSchema.merging(["description": "Optional hand-tuned night palette. Its plate must also reach 4.5:1."]),
                "bands": [
                    "type": "object",
                    "description": "Band edges in points of signed distance from the coast (negative is inside the field).",
                    "properties": [
                        "plate": ["type": "number", "description": "At or below this is the label plate. Default -12."],
                        "line": ["type": "number", "description": "Foam line width outside the coast. Default 8."],
                        "near": ["type": "number", "description": "Where the shallows end. Default 60."],
                    ],
                ],
                "visitor": ["type": "string", "enum": .array(VisitorKind.allCases.map { .string($0.rawValue) }), "description": "Optional small animated visitor."],
                "style": [
                    "type": "string", "enum": .array(ThemeStyle.allCases.map { .string($0.rawValue) }),
                    "description": "painted (default). ink: paper land with hatched water. dunes: clearing generator only, rippled sand instead of tree crowns.",
                ],
                "decorations": [
                    "type": "array", "items": ["type": "string", "enum": .array(DecorationKind.allCases.map { .string($0.rawValue) })],
                    "description": "Still scenery in open space. palm sits on land; reed, coral and lilyPad in the shallows; the rest in open water or ground.",
                ],
            ],
            "required": ["id", "name", "generator", "palette"],
            "additionalProperties": false,
        ]
    }

    /// Reads a scene an agent sent, with one message per problem.
    public static func parse(_ json: JSONValue) -> Result<ThemeDefinition, SceneProblems> {
        guard let o = json.object else { return .failure(SceneProblems(["The scene must be a JSON object."])) }
        var problems: [String] = []
        let known: Set<String> = ["id", "name", "generator", "priority", "palette", "dusk", "bands", "visitor", "style", "decorations"]
        for key in o.keys.sorted() where !known.contains(key) { problems.append("Unknown field \"\(key)\".") }

        let id = o["id"]?.string ?? ""
        if !isValidThemeID(id) { problems.append("id \"\(id)\" must be 1–48 lowercase letters, digits or dashes.") }
        if (o["name"]?.string ?? "").trimmingCharacters(in: .whitespaces).isEmpty { problems.append("name is required.") }
        enumCheck(o["generator"], "generator", GeneratorKind.allCases.map(\.rawValue), required: true, &problems)
        enumCheck(o["priority"], "priority", ["P0", "P1", "P2"], required: false, &problems)
        enumCheck(o["visitor"], "visitor", VisitorKind.allCases.map(\.rawValue), required: false, &problems)
        enumCheck(o["style"], "style", ThemeStyle.allCases.map(\.rawValue), required: false, &problems)
        if let d = o["decorations"] {
            if let list = d.array {
                let names = DecorationKind.allCases.map(\.rawValue)
                for v in list where !names.contains(v.string ?? "") {
                    problems.append("decoration \(v.text) is not one of \(names.joined(separator: ", ")).")
                }
            } else {
                problems.append("decorations must be an array.")
            }
        }
        paletteCheck(o["palette"], "palette", required: true, &problems)
        paletteCheck(o["dusk"], "dusk", required: false, &problems)
        if let b = o["bands"] {
            if let bo = b.object {
                for (k, v) in bo.sorted(by: { $0.key < $1.key }) {
                    if !["plate", "line", "near"].contains(k) { problems.append("Unknown band \"\(k)\".") } else if v.number == nil { problems.append("bands.\(k) must be a number.") }
                }
            } else {
                problems.append("bands must be an object.")
            }
        }
        if o["style"]?.string == ThemeStyle.dunes.rawValue, let g = o["generator"]?.string, g != GeneratorKind.clearing.rawValue {
            problems.append("style \"dunes\" only works with the clearing generator.")
        }
        guard problems.isEmpty else { return .failure(SceneProblems(problems)) }

        let theme: ThemeDefinition
        do {
            theme = try json.decode(ThemeDefinition.self)
        } catch {
            return .failure(SceneProblems(["The scene could not be read: \(error)"]))
        }
        if contrastRatio(theme.palette.plate, .white) < 4.5 {
            problems.append(plateMessage("palette.plate", theme.palette.plate))
        }
        if let dusk = theme.dusk, contrastRatio(dusk.plate, .white) < 4.5 {
            problems.append(plateMessage("dusk.plate", dusk.plate))
        }
        return problems.isEmpty ? .success(theme) : .failure(SceneProblems(problems))
    }

    /// The nearest plate colour, same hue, darker, that passes 4.5:1.
    public static func legiblePlate(_ plate: RGB) -> RGB {
        ensurePlateContrast(ThemePalette(plate: plate, edge: plate, line: plate, near: plate, far: plate, accent: plate, shadow: plate)).plate
    }

    private static func plateMessage(_ field: String, _ plate: RGB) -> String {
        String(format: "%@ %@ reaches %.2f:1 against white filenames; Atoll needs 4.5:1. %@ keeps the hue and passes.",
               field, plate.hexString, contrastRatio(plate, .white), legiblePlate(plate).hexString)
    }

    private static func enumCheck(_ v: JSONValue?, _ field: String, _ allowed: [String], required: Bool, _ problems: inout [String]) {
        guard let v else {
            if required { problems.append("\(field) is required: one of \(allowed.joined(separator: ", ")).") }
            return
        }
        if !allowed.contains(v.string ?? "") {
            problems.append("\(field) \(v.text) is not one of \(allowed.joined(separator: ", ")).")
        }
    }

    private static func paletteCheck(_ v: JSONValue?, _ field: String, required: Bool, _ problems: inout [String]) {
        guard let v else {
            if required { problems.append("\(field) is required, with \(paletteSlots.map(\.key).joined(separator: ", ")).") }
            return
        }
        guard let o = v.object else {
            problems.append("\(field) must be an object.")
            return
        }
        for slot in paletteSlots {
            guard let c = o[slot.key] else {
                problems.append("\(field).\(slot.key) is missing.")
                continue
            }
            if RGB(hex: c.string ?? "") == nil { problems.append("\(field).\(slot.key) \(c.text) must be a hex colour like #1FA2B5.") }
        }
        for key in o.keys.sorted() where !paletteSlots.contains(where: { $0.key == key }) {
            problems.append("Unknown colour \"\(field).\(key)\".")
        }
    }

    /// A tidy desktop for previews when Atoll has no layout of its own:
    /// a column of icons down the right edge and a small cluster lower left.
    public static func sampleLayout(screen: ScreenGeometry) -> IconLayout {
        let f = screen.frame
        var items: [DesktopItem] = []
        let kinds: [ItemKind] = [.disk, .folder, .folder, .file, .file, .app]
        for (i, kind) in kinds.enumerated() {
            items.append(DesktopItem(
                name: "Item \(i + 1)", kind: kind,
                globalCenter: CGPoint(x: f.maxX - 70, y: f.minY + 70 + CGFloat(i) * 100)
            ))
        }
        for (i, p) in [(0.18, 0.62), (0.26, 0.7), (0.2, 0.78)].enumerated() {
            items.append(DesktopItem(
                name: "Note \(i + 1)", kind: .file,
                globalCenter: CGPoint(x: f.minX + f.width * p.0, y: f.minY + f.height * p.1)
            ))
        }
        return IconLayout(items: items, options: .finderDefault, readAt: Date(timeIntervalSince1970: 0))
    }
}

public struct SceneProblems: Error, Hashable, Sendable {
    public var messages: [String]
    public init(_ messages: [String]) { self.messages = messages }
}

extension JSONValue {
    /// This object with `other`'s keys added or replaced.
    public func merging(_ other: [String: JSONValue]) -> JSONValue {
        guard case var .object(o) = self else { return self }
        for (k, v) in other { o[k] = v }
        return .object(o)
    }
}
