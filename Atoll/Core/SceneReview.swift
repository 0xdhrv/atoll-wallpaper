import Foundation

// Design notes for scenes written by agents. A scene that parses can still
// look flat or garish; these measure the usual causes in OKLab and name a
// colour that fixes each one. The limits come from the scenes Atoll ships,
// all of which pass.

public struct SceneNote: Hashable, Sendable {
    /// The part of the scene file it's about, such as `palette.far`.
    public var field: String
    public var message: String
    /// A colour for `field` that settles the note.
    public var suggestion: RGB?

    public init(_ field: String, _ message: String, suggestion: RGB? = nil) {
        self.field = field
        self.message = message
        self.suggestion = suggestion
    }

    public var json: JSONValue {
        var o: [String: JSONValue] = ["field": .string(field), "note": .string(message)]
        if let suggestion { o["try"] = .string(suggestion.hexString) }
        return .object(o)
    }
}

extension SceneAuthoring {
    /// What would make this scene look better, most visible first. `others`
    /// are the scenes already installed, to catch near copies.
    public static func review(_ theme: ThemeDefinition, among others: [ThemeDefinition] = []) -> [SceneNote] {
        var notes = reviewColours(theme.palette, "palette", theme)
        if let dusk = theme.dusk {
            notes += reviewColours(dusk, "dusk", theme)
            if theme.style != .ink, dusk.far.oklab.L > theme.palette.far.oklab.L - 0.04 {
                notes.append(SceneNote("dusk.far", "Night is no darker than day.", suggestion: relit(dusk.far, L: max(theme.palette.far.oklab.L - 0.16, 0.25))))
            }
        }
        notes += reviewLife(theme)
        if let twin = others.first(where: { $0.id != theme.id && $0.generator == theme.generator && $0.style == theme.style && resembles($0.palette, theme.palette) }) {
            notes.append(SceneNote("palette", "Almost the same colours as \(twin.name). Move far and plate to other hues so the scene has its own look."))
        }
        return notes
    }

    private static func reviewColours(_ p: ThemePalette, _ name: String, _ theme: ThemeDefinition) -> [SceneNote] {
        var notes: [SceneNote] = []
        func note(_ slot: String, _ message: String, _ suggestion: RGB? = nil) {
            notes.append(SceneNote("\(name).\(slot)", message, suggestion: suggestion))
        }
        let plate = p.plate.oklab, edge = p.edge.oklab, line = p.line.oklab
        let near = p.near.oklab, far = p.far.oklab, accent = p.accent.oklab, shadow = p.shadow.oklab

        for (slot, c, limit) in [("far", far, 0.17), ("near", near, 0.17), ("plate", plate, 0.13)] where c.chroma > limit {
            note(slot, "Too saturated for a colour that fills this much of the screen.",
                 RGB(oklab: OKLab(L: c.L, chroma: limit - 0.03, hue: c.hue)))
        }
        // Where far ends up, so the colour offered for near still works after both changes.
        var farL = far.L
        if max(distance(plate, far), distance(edge, far)) < 0.085 {
            farL = far.L < plate.L + 0.02 ? plate.L - 0.13 : plate.L + 0.13
            note("far", "The ground around icons blends into the open space. Separate them by lightness, or by warm against cool.",
                 relit(p.far, L: farL))
        }
        if theme.style != .ink, near.L < far.L + 0.02 || distance(near, far) < 0.055 {
            note("near", "Too close to far, or darker than it, so open space looks flat. Make it lighter and turn the hue toward the light.",
                 relit(p.near, L: min(farL + 0.12, 0.95)))
        }
        if edge.L < plate.L + 0.04 {
            note("edge", "Should be plate in the light: same hue, 5 to 25 lighter.", relit(p.plate, L: plate.L + 0.1))
        }
        switch (theme.generator, theme.style) {
        case (_, .ink):
            if line.L > 0.45 { note("line", "The pen line is too pale to draw the coast.", relit(p.line, L: 0.28)) }
        case (.shore, _), (.canopy, _):
            let least = name == "dusk" ? 0.74 : theme.generator == .shore ? 0.78 : 0.85
            if line.L < least || distance(line, near) < 0.12 {
                note("line", theme.generator == .shore ? "Foam needs to be much lighter than the shallows." : "The lit top of the cloud needs to be nearly white.",
                     RGB(oklab: OKLab(L: name == "dusk" ? 0.8 : 0.95, chroma: min(line.chroma, 0.03), hue: near.hue)))
            }
        case (.clearing, _):
            if line.L > near.L - 0.1 {
                note("line", "This is the shadow under the first trees, so it must be darker than near.", relit(p.line, L: max(near.L - 0.2, 0.18)))
            }
        }
        if shadow.L > far.L - 0.06 {
            note("shadow", "Too light to shade far.", relit(p.shadow, L: max(far.L - 0.18, 0.12)))
        }
        if distance(accent, far) < 0.08 {
            note("accent", "Can't be seen against far.", relit(p.accent, L: min(far.L + 0.25, 0.97)))
        }
        return notes
    }

    private static func reviewLife(_ theme: ThemeDefinition) -> [SceneNote] {
        var notes: [SceneNote] = []
        let water = theme.generator == .shore
        if let v = theme.visitor, let afloat = v.needsWater, afloat != water {
            notes.append(SceneNote("visitor", "\(v.rawValue) belongs \(afloat ? "on water, and this generator has none" : "on land, and here it would cross water")."))
        }
        if theme.generator == .clearing, theme.style != .dunes, !theme.decorations.isEmpty {
            notes.append(SceneNote("decorations", "They stand in open space, which is treetops in a painted clearing. Leave them out."))
        } else {
            for d in theme.decorations where d.needsWater.map({ $0 != water }) ?? false {
                notes.append(SceneNote("decorations", "\(d.rawValue) looks out of place \(water ? "in water" : "without water")."))
            }
        }
        if theme.decorations.count > 3 {
            notes.append(SceneNote("decorations", "More than three kinds looks cluttered."))
        }
        return notes
    }

    private static func distance(_ a: OKLab, _ b: OKLab) -> Double {
        let ab = (a.a - b.a) * (a.a - b.a) + (a.b - b.b) * (a.b - b.b)
        return ((a.L - b.L) * (a.L - b.L) + ab).squareRoot()
    }

    private static func relit(_ c: RGB, L: Double) -> RGB {
        let c = c.oklab
        return RGB(oklab: OKLab(L: L, a: c.a, b: c.b))
    }

    private static func resembles(_ a: ThemePalette, _ b: ThemePalette) -> Bool {
        let slots: [KeyPath<ThemePalette, RGB>] = [\.plate, \.near, \.far]
        return slots.allSatisfy { distance(a[keyPath: $0].oklab, b[keyPath: $0].oklab) < 0.035 }
    }
}

extension VisitorKind {
    /// True when it swims or sails, false when it needs ground, nil when either will do.
    var needsWater: Bool? {
        switch self {
        case .kayak, .duck, .sailboat, .seal, .koi, .turtle: return true
        case .kiteFlier, .tumbleweed, .cat: return false
        case .birds, .petals, .butterflies, .leaves: return nil
        }
    }
}

extension DecorationKind {
    var needsWater: Bool? {
        switch self {
        case .lilyPad, .iceberg, .coral, .palm, .reed: return true
        case .flower, .cactus, .yarn, .pawPrints: return false
        case .rock: return nil
        }
    }
}
