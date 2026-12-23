import AppKit
import AtollCore

// The tools agents see over MCP. Each one goes through AppModel, so a change
// lands exactly as if the user had made it in Settings.

@MainActor
func makeMCPDispatcher(model: AppModel) -> MCPDispatcher {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    return MCPDispatcher(
        info: MCPServerInfo(name: "atoll", title: "Atoll", version: version, instructions: MCPTools.instructions),
        tools: MCPTools.catalog,
        skills: [MCPTools.guide].compactMap { $0 },
        call: { [weak model] name, args in
            guard let model else { return .error("Atoll is quitting.") }
            return await MCPTools(model: model).call(name, args)
        }
    )
}

@MainActor
struct MCPTools {
    let model: AppModel

    static let instructions = """
    Atoll draws a live landscape wallpaper around the user's desktop icons: islands, clouds or clearings \
    that follow where the icons sit. A scene is a small JSON file: one of three generators (shore, canopy, \
    clearing), a seven-colour day palette, and optional night palette, visitor, style and decorations. \
    Each scene also has its own sliders (brightness, distance, pixel art…); app-wide options live in update_app_settings.
    Before designing or restyling a scene, call get_design_guide once and follow it: it explains how to choose \
    the colours, which decides whether a scene looks good. Then preview_scene with an inline `scene` (nothing is \
    saved), look at the sheet, act on its notes, preview again, and only then create_scene. \
    The plate colour sits under white filenames and must reach 4.5:1 contrast; errors name a passing colour.
    Previews show grey squares for icons and never filenames.
    """

    /// How to design a good scene: Skills/design-atoll-scene/SKILL.md in the bundle.
    static let guide: MCPSkill? = Bundle.main.url(forResource: "SKILL", withExtension: "md", subdirectory: "Skills/design-atoll-scene")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        .flatMap(MCPSkill.init(markdown:))

    // MARK: Catalog

    static let catalog: [MCPTool] = [
        MCPTool(
            name: "get_status", title: "Get Atoll status",
            description: "Whether the wallpaper is on, sync status, the active scene, and every app-wide setting.",
            inputSchema: ["type": "object", "properties": [:]], readOnly: true
        ),
        MCPTool(
            name: "get_design_guide", title: "How to design a scene",
            description: "The guide to making a good-looking scene: choosing a generator, building the seven colours, night, visitors and scenery, and what to check in previews. Read it before your first preview_scene or create_scene.",
            inputSchema: ["type": "object", "properties": [:]], readOnly: true
        ),
        MCPTool(
            name: "list_scenes", title: "List scenes",
            description: "Every scene: id, name, generator, style, visitor, whether it's built in or the user's, and which is active.",
            inputSchema: ["type": "object", "properties": [:]], readOnly: true
        ),
        MCPTool(
            name: "get_scene", title: "Get a scene",
            description: "A scene's full definition (the JSON create_scene takes), its current slider values with ranges, and a share link.",
            inputSchema: [
                "type": "object",
                "properties": ["id": ["type": "string", "description": "Scene id. Defaults to the active scene."]],
            ],
            readOnly: true
        ),
        MCPTool(
            name: "select_scene", title: "Show a scene",
            description: "Puts a scene on the desktop. Pass an id, or random: true for a different P0 or P1 scene.",
            inputSchema: [
                "type": "object",
                "properties": [
                    "id": ["type": "string"],
                    "random": ["type": "boolean"],
                ],
            ],
            readOnly: false
        ),
        MCPTool(
            name: "update_scene_settings", title: "Change a scene's sliders",
            description: "Changes one scene's own settings and saves them. Values are clamped to each slider's range; toggles take true or false. get_scene lists the keys a scene offers.",
            inputSchema: [
                "type": "object",
                "properties": [
                    "id": ["type": "string", "description": "Scene id. Defaults to the active scene."],
                    "settings": [
                        "type": "object",
                        "description": .string(settingsDescription),
                        "properties": .object(Dictionary(uniqueKeysWithValues: SettingKey.allCases.filter { $0 != .iso }.map { key in
                            (key.rawValue, key.isToggle ? ["type": "boolean", "description": .string(key.helper)] as JSONValue
                                : ["type": "number", "minimum": .number(key.range.lowerBound), "maximum": .number(key.range.upperBound), "description": .string(key.helper)])
                        })),
                        "additionalProperties": false,
                    ],
                ],
                "required": ["settings"],
            ],
            readOnly: false
        ),
        MCPTool(
            name: "update_app_settings", title: "Change app settings",
            description: "Changes app-wide settings, as in Settings › General. Pass only the ones to change.",
            inputSchema: [
                "type": "object",
                "properties": [
                    "wallpaperOn": ["type": "boolean", "description": "Show the wallpaper."],
                    "paused": ["type": "boolean", "description": "Pause animation."],
                    "pauseOnBattery": ["type": "boolean"],
                    "lightFollows": ["type": "string", "enum": .array(LightingMode.allCases.map { .string($0.rawValue) }), "description": "clock: dawn, day, dusk and night from the Mac's clock. appearance: day in Light Mode, night in Dark Mode. day: always daylight."],
                    "interactive": ["type": "boolean", "description": "Ripples and splashes under the cursor."],
                    "visitors": ["type": "boolean", "description": "Ambient visitors, app-wide."],
                    "namedIslands": ["type": "boolean", "description": "Name islands that hold one folder."],
                    "desktopDetails": ["type": "boolean", "description": "Landmarks, bridges, ferries, moss and bottles from the desktop's contents."],
                    "isometric": ["type": "boolean", "description": "Isometric view for every scene."],
                    "mirrorToWallpaper": ["type": "boolean", "description": "Also set the scene as the system wallpaper."],
                    "randomScenes": ["type": "boolean", "description": "Change scene on a schedule."],
                    "randomInterval": ["type": "string", "enum": .array(RandomInterval.allCases.map { .string($0.rawValue) })],
                    "launchAtLogin": ["type": "boolean"],
                ],
                "additionalProperties": false,
            ],
            readOnly: false
        ),
        MCPTool(
            name: "preview_scene", title: "Preview a scene",
            description: "Renders a scene around the user's icon layout (grey squares, no filenames) and returns a PNG and design notes. Pass a saved scene's id, or an unsaved `scene` definition to try a draft. A draft comes back as one sheet: day, night, isometric and a close-up at real size. Each note names a field and often a colour to try. Changes nothing.",
            inputSchema: [
                "type": "object",
                "properties": [
                    "id": ["type": "string", "description": "A saved scene. Defaults to the active scene."],
                    "scene": SceneAuthoring.sceneSchema.merging(["description": "An unsaved scene to render instead of id."]),
                    "settings": ["type": "object", "description": "Slider values for this render only, as in update_scene_settings. Not saved."],
                    "views": [
                        "type": "array", "items": ["type": "string", "enum": .array(PreviewView.allCases.map { .string($0.rawValue) })],
                        "minItems": 1, "maxItems": 6,
                        "description": "What to draw, tiled two across, left to right, top to bottom. closeup is a piece of the day scene at real size. Defaults to day, night, isometric and closeup for a draft, and to the current light for a saved scene.",
                    ],
                    "time": ["type": "string", "description": "One full image at this time instead of views, as HH:MM, e.g. 06:30 for dawn or 21:00 for night."],
                    "width": ["type": "integer", "minimum": 480, "maximum": 2560, "description": "Image width in pixels. Default 1280; several views take at least 1600."],
                ],
            ],
            readOnly: true
        ),
        MCPTool(
            name: "create_scene", title: "Save a new scene",
            description: "Validates a scene, saves it to Application Support › Atoll › Themes, and by default shows it on the desktop and returns a preview sheet with design notes. Settle the notes in preview_scene first. To edit an existing scene, send its definition back with replace: true; replacing a built-in scene keeps the original underneath, and delete_scene brings it back.",
            inputSchema: [
                "type": "object",
                "properties": [
                    "scene": SceneAuthoring.sceneSchema,
                    "settings": ["type": "object", "description": "Slider values to save with the scene, as in update_scene_settings, e.g. {\"pixelSize\": 4}."],
                    "replace": ["type": "boolean", "description": "Overwrite a scene with the same id. Default false."],
                    "activate": ["type": "boolean", "description": "Show it on the desktop. Default true."],
                    "preview": ["type": "boolean", "description": "Return a preview image. Default true."],
                ],
                "required": ["scene"],
            ],
            readOnly: false
        ),
        MCPTool(
            name: "delete_scene", title: "Delete a scene",
            description: "Moves one of the user's own scenes to the Trash. Built-in scenes can't be deleted.",
            inputSchema: [
                "type": "object",
                "properties": ["id": ["type": "string"]],
                "required": ["id"],
            ],
            readOnly: false
        ),
    ]

    private static var settingsDescription: String {
        SettingKey.allCases.filter { $0 != .iso }.map { key in
            key.isToggle ? "\(key.rawValue) (on/off)" : "\(key.rawValue) \(key.range.lowerBound.clean)–\(key.range.upperBound.clean)"
        }.joined(separator: ", ")
    }

    // MARK: Calls

    func call(_ name: String, _ args: [String: JSONValue]) async -> MCPToolResult {
        switch name {
        case "get_status": return .json(status)
        case "get_design_guide": return Self.guide.map { .text($0.body) } ?? .error("The guide is missing from this copy of Atoll.")
        case "list_scenes": return .json(.array(model.sceneOrder.map(summary)))
        case "get_scene": return getScene(args)
        case "select_scene": return selectScene(args)
        case "update_scene_settings": return updateSceneSettings(args)
        case "update_app_settings": return updateAppSettings(args)
        case "preview_scene": return previewScene(args)
        case "create_scene": return createScene(args)
        case "delete_scene": return deleteScene(args)
        default: return .error("Unknown tool \(name).")
        }
    }

    private var status: JSONValue {
        let active = model.activeTheme
        var s: [String: JSONValue] = [
            "wallpaperOn": .bool(!model.isOff),
            "status": .string(model.statusText),
            "activeScene": ["id": .string(active.id), "name": .string(active.name)],
            "sceneCount": .number(Double(model.themes.count)),
            "desktopIcons": .number(Double(model.layout?.items.count ?? 0)),
            "settings": appSettings,
        ]
        if let reason = model.pauseReason { s["pausedBecause"] = .string(reason.rawValue) }
        return .object(s)
    }

    private var appSettings: JSONValue {
        [
            "wallpaperOn": .bool(!model.isOff),
            "paused": .bool(model.pausedByUser),
            "pauseOnBattery": .bool(model.pauseOnBattery),
            "lightFollows": .string(model.lightingMode.rawValue),
            "interactive": .bool(model.interactive),
            "visitors": .bool(model.visitorsEnabled),
            "namedIslands": .bool(model.namedIslands),
            "desktopDetails": .bool(model.desktopDetails),
            "isometric": .bool(model.isometric),
            "mirrorToWallpaper": .bool(model.mirrorEnabled),
            "randomScenes": .bool(model.randomMode),
            "randomInterval": .string(model.randomInterval.rawValue),
            "launchAtLogin": .bool(model.launchAtLogin),
        ]
    }

    private func summary(_ t: ThemeDefinition) -> JSONValue {
        var s: [String: JSONValue] = [
            "id": .string(t.id), "name": .string(t.name), "generator": .string(t.generator.rawValue),
            "style": .string(t.style.rawValue), "priority": .string(t.priority),
            "source": .string(model.userThemeIDs.contains(t.id) ? "user" : "built-in"),
            "active": .bool(t.id == model.activeThemeID),
        ]
        if let v = t.visitor { s["visitor"] = .string(v.rawValue) }
        return .object(s)
    }

    /// The scene an `id` argument names, or the active one.
    private func scene(_ args: [String: JSONValue]) -> Result<ThemeDefinition, ToolFailure> {
        guard let id = args["id"]?.string else { return .success(model.activeTheme) }
        guard let t = model.themes.first(where: { $0.id == id }) else {
            return .failure(ToolFailure(result: .error("No scene with id \"\(id)\". list_scenes shows them all.")))
        }
        return .success(t)
    }

    private func settingsJSON(_ theme: ThemeDefinition, _ s: ThemeSettings) -> JSONValue {
        .object(Dictionary(uniqueKeysWithValues: theme.settingsSchema.map { key in
            (key.rawValue, key.isToggle ? JSONValue.bool(s[key] >= 0.5) : .number(s[key]))
        }))
    }

    private func getScene(_ args: [String: JSONValue]) -> MCPToolResult {
        let theme: ThemeDefinition
        switch scene(args) {
        case let .success(t): theme = t
        case let .failure(e): return e.result
        }
        let schema: [JSONValue] = theme.settingsSchema.map { key in
            var k: [String: JSONValue] = ["key": .string(key.rawValue), "label": .string(key.label), "helper": .string(key.helper)]
            if key.isToggle {
                k["type"] = "boolean"
            } else {
                k["type"] = "number"
                k["min"] = .number(key.range.lowerBound)
                k["max"] = .number(key.range.upperBound)
            }
            return .object(k)
        }
        var out: [String: JSONValue] = [
            "scene": (try? JSONValue(encoding: theme)) ?? .null,
            "source": .string(model.userThemeIDs.contains(theme.id) ? "user" : "built-in"),
            "active": .bool(theme.id == model.activeThemeID),
            "settings": settingsJSON(theme, model.settings(for: theme.id)),
            "settingsSchema": .array(schema),
            "plateContrast": .number((theme.plateContrast * 100).rounded() / 100),
        ]
        if let link = encodeSceneLink(theme) { out["shareLink"] = .string(link.absoluteString) }
        if let file = ThemeStore.userFile(id: theme.id) { out["file"] = .string(file.path) }
        return .json(.object(out))
    }

    private func selectScene(_ args: [String: JSONValue]) -> MCPToolResult {
        if args["random"]?.bool == true {
            model.pickRandomTheme()
        } else {
            guard args["id"] != nil else { return .error("Pass an id, or random: true.") }
            switch scene(args) {
            case let .success(t): model.selectTheme(t.id)
            case let .failure(e): return e.result
            }
        }
        let note = model.isOff ? " The wallpaper is off; update_app_settings with wallpaperOn: true shows it." : ""
        return .text("Showing \(model.activeTheme.name) (\(model.activeThemeID)).\(note)")
    }

    /// Applies `values` to `settings` for the keys this scene offers.
    private func apply(_ values: [String: JSONValue], to settings: inout ThemeSettings, theme: ThemeDefinition) -> [String] {
        var problems: [String] = []
        let allowed = theme.settingsSchema
        for (name, value) in values.sorted(by: { $0.key < $1.key }) {
            guard let key = SettingKey(rawValue: name), allowed.contains(key) else {
                problems.append("\(theme.name) has no \"\(name)\" setting. It offers \(allowed.map(\.rawValue).joined(separator: ", ")).")
                continue
            }
            guard let v = value.bool.map({ $0 ? 1.0 : 0.0 }) ?? value.number else {
                problems.append("\(name) must be \(key.isToggle ? "true or false" : "a number").")
                continue
            }
            settings[key] = v
        }
        return problems
    }

    private func updateSceneSettings(_ args: [String: JSONValue]) -> MCPToolResult {
        let theme: ThemeDefinition
        switch scene(args) {
        case let .success(t): theme = t
        case let .failure(e): return e.result
        }
        guard let values = args["settings"]?.object, !values.isEmpty else { return .error("Pass settings, e.g. {\"brightness\": 80}.") }
        var draft = model.settings(for: theme.id)
        let problems = apply(values, to: &draft, theme: theme)
        guard problems.isEmpty else { return .error(problems.joined(separator: "\n")) }
        for key in theme.settingsSchema where values[key.rawValue] != nil {
            model.update(key, to: draft[key], themeID: theme.id)
        }
        model.commitSettings(themeID: theme.id)
        return .json(["id": .string(theme.id), "settings": settingsJSON(theme, model.settings(for: theme.id))])
    }

    private func updateAppSettings(_ args: [String: JSONValue]) -> MCPToolResult {
        guard !args.isEmpty else { return .error("Pass at least one setting.") }
        var problems: [String] = []
        let bools: [String: ReferenceWritableKeyPath<AppModel, Bool>] = [
            "paused": \.pausedByUser, "pauseOnBattery": \.pauseOnBattery, "interactive": \.interactive,
            "visitors": \.visitorsEnabled, "namedIslands": \.namedIslands, "desktopDetails": \.desktopDetails,
            "isometric": \.isometric, "mirrorToWallpaper": \.mirrorEnabled, "randomScenes": \.randomMode,
            "launchAtLogin": \.launchAtLogin,
        ]
        // Check everything before changing anything.
        for (name, value) in args {
            if name == "wallpaperOn" || bools[name] != nil {
                if value.bool == nil { problems.append("\(name) must be true or false.") }
            } else if name == "lightFollows" {
                if LightingMode(rawValue: value.string ?? "") == nil {
                    problems.append("lightFollows must be one of \(LightingMode.allCases.map(\.rawValue).joined(separator: ", ")).")
                }
            } else if name == "randomInterval" {
                if RandomInterval(rawValue: value.string ?? "") == nil {
                    problems.append("randomInterval must be one of \(RandomInterval.allCases.map(\.rawValue).joined(separator: ", ")).")
                }
            } else {
                problems.append("Unknown setting \"\(name)\".")
            }
        }
        guard problems.isEmpty else { return .error(problems.sorted().joined(separator: "\n")) }
        for (name, path) in bools {
            if let v = args[name]?.bool, model[keyPath: path] != v { model[keyPath: path] = v }
        }
        if let m = args["lightFollows"]?.string.flatMap(LightingMode.init) { model.lightingMode = m }
        if let r = args["randomInterval"]?.string.flatMap(RandomInterval.init) { model.randomInterval = r }
        if let on = args["wallpaperOn"]?.bool, on == model.isOff { on ? model.turnOn() : model.turnOff() }
        return .json(appSettings)
    }

    private func previewScene(_ args: [String: JSONValue]) -> MCPToolResult {
        var theme: ThemeDefinition
        if let draft = args["scene"] {
            switch SceneAuthoring.parse(draft) {
            case let .success(t): theme = t
            case let .failure(p): return .error("The scene isn't valid:\n- " + p.messages.joined(separator: "\n- "))
            }
        } else {
            switch scene(args) {
            case let .success(t): theme = t
            case let .failure(e): return e.result
            }
        }
        var settings = model.themes.contains(where: { $0.id == theme.id }) ? model.settings(for: theme.id) : {
            var s = ThemeSettings.defaults(reduceMotion: false)
            s.iso = model.isometric
            return s
        }()
        if let values = args["settings"]?.object {
            let problems = apply(values, to: &settings, theme: theme)
            if !problems.isEmpty { return .error(problems.joined(separator: "\n")) }
        }
        var views: [PreviewView] = []
        if let list = args["views"] {
            let names = list.array?.map { $0.string ?? "" } ?? []
            views = names.compactMap(PreviewView.init)
            guard !views.isEmpty, views.count == names.count, views.count <= 6 else {
                return .error("views must list one to six of \(PreviewView.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            if args["time"] != nil { return .error("Pass time or views, not both.") }
        } else if args["scene"] != nil, args["time"] == nil {
            views = PreviewView.sheet
        }
        var light: Lighting?
        if let time = args["time"]?.string {
            let parts = time.split(separator: ":").compactMap { Double($0) }
            guard parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else {
                return .error("time must be HH:MM, e.g. 18:45.")
            }
            let doy = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 172
            light = lighting(minutes: parts[0] * 60 + parts[1], dayOfYear: doy)
        }
        // Smaller tiles would be too coarse for pixel art and draw smooth instead.
        let width = min(max(args["width"]?.number ?? 1280, views.count > 1 ? 1600 : 480), 2560)
        let image = views.isEmpty
            ? render(theme, settings: settings, width: width, lighting: light)
            : sheet(theme, settings: settings, width: width, views: views)
        guard let png = image.flatMap(Self.png) else { return .error("The preview couldn't be drawn.") }

        var info: [String: JSONValue] = [
            "id": .string(theme.id), "generator": .string(theme.generator.rawValue), "notes": notes(theme),
        ]
        if !views.isEmpty { info["views"] = .array(views.map { .string($0.rawValue) }) }
        if let time = args["time"] { info["time"] = time }
        if model.layout?.items.isEmpty ?? true { info["desktop"] = "A sample layout, because Atoll hasn't read this desktop yet." }
        return MCPToolResult([.image(png, mimeType: "image/png"), .text(JSONValue.object(info).text)])
    }

    private func notes(_ theme: ThemeDefinition) -> JSONValue {
        .array(SceneAuthoring.review(theme, among: model.themes).map(\.json))
    }

    private func render(_ theme: ThemeDefinition, settings: ThemeSettings, width: Double, lighting: Lighting?) -> CGImage? {
        offscreen(theme, settings: settings, width: width, lighting: lighting)?.renderImage(time: 12, animateWater: true)
    }

    private func offscreen(_ theme: ThemeDefinition, settings: ThemeSettings, width: Double, lighting: Lighting?) -> TerrainScene? {
        guard let scene = model.makeOffscreenScene(
            theme: theme, settings: settings, width: width, placeholders: true, lighting: lighting, sampleWhenEmpty: true
        ) else { return nil }
        scene.setVisitorsAllowed(model.visitorsEnabled && settings.visitors)
        for _ in 0..<90 { scene.stepVisitors(dt: 1.0 / 30) }
        return scene
    }

    /// Several views of one scene in one image, so a draft is judged at once.
    private func sheet(_ theme: ThemeDefinition, settings: ThemeSettings, width: Double, views: [PreviewView]) -> CGImage? {
        let columns = min(views.count, 2)
        let gap = 8
        let tile = (Int(width) - gap * (columns - 1)) / columns
        var images: [CGImage] = []
        for view in views {
            var s = settings
            s.iso = view == .isometric
            let image = view == .closeup
                ? closeup(theme, settings: s, width: tile)
                : render(theme, settings: s, width: Double(tile), lighting: view.lighting)
            guard let image else { return nil }
            images.append(image)
        }
        guard images.count > 1, let height = images.map(\.height).max() else { return images.first }
        let rows = (images.count + columns - 1) / columns
        let total = rows * height + (rows - 1) * gap
        guard let ctx = CGContext(
            data: nil, width: tile * columns + gap * (columns - 1), height: total, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        for (i, image) in images.enumerated() {
            let y = total - (i / columns) * (height + gap) - image.height
            ctx.draw(image, in: CGRect(x: (i % columns) * (tile + gap), y: y, width: image.width, height: image.height))
        }
        return ctx.makeImage()
    }

    /// The day scene at two pixels per point, cropped around the icon nearest the middle.
    private func closeup(_ theme: ThemeDefinition, settings: ThemeSettings, width: Int) -> CGImage? {
        guard let points = (model.hosts.activeHost?.geometry ?? NSScreen.main?.geometry)?.frame.width,
              let scene = offscreen(theme, settings: settings, width: points * 2, lighting: .fullDay),
              let image = scene.renderImage(time: 12, animateWater: true) else { return nil }
        let w = min(width, image.width), h = w * image.height / image.width
        let middle = CGPoint(x: image.width / 2, y: image.height / 2)
        let focus = scene.rects.map { CGPoint(x: $0.bounds.midX, y: $0.bounds.midY) }
            .min { hypot($0.x - middle.x, $0.y - middle.y) < hypot($1.x - middle.x, $1.y - middle.y) } ?? middle
        let x = min(max(Int(focus.x) - w / 2, 0), image.width - w)
        let y = min(max(Int(focus.y) - h / 2, 0), image.height - h)
        return image.cropping(to: CGRect(x: x, y: y, width: w, height: h))
    }

    private static func png(_ image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    private func createScene(_ args: [String: JSONValue]) -> MCPToolResult {
        guard let draft = args["scene"] else { return .error("Pass the scene definition as `scene`.") }
        let theme: ThemeDefinition
        switch SceneAuthoring.parse(draft) {
        case let .success(t): theme = t
        case let .failure(p): return .error("The scene isn't valid:\n- " + p.messages.joined(separator: "\n- "))
        }
        if let existing = model.themes.first(where: { $0.id == theme.id }), args["replace"]?.bool != true {
            let whose = model.userThemeIDs.contains(theme.id) ? "one of the user's scenes" : "a built-in scene"
            return .error("\"\(theme.id)\" is already \(whose) (\(existing.name)). Pick a new id, or pass replace: true to overwrite it.")
        }
        var settings = model.settings(for: theme.id)
        let values = args["settings"]?.object ?? [:]
        let problems = apply(values, to: &settings, theme: theme)
        guard problems.isEmpty else { return .error(problems.joined(separator: "\n")) }
        let url: URL
        do {
            url = try ThemeStore.save(theme)
        } catch {
            return .error("Saving failed: \(error.localizedDescription)")
        }
        let activate = args["activate"]?.bool ?? true
        model.reloadThemes(select: activate ? theme.id : nil)
        if !values.isEmpty {
            for key in theme.settingsSchema where values[key.rawValue] != nil {
                model.update(key, to: settings[key], themeID: theme.id)
            }
            model.commitSettings(themeID: theme.id)
        }
        var out: [MCPContent] = []
        if args["preview"]?.bool ?? true,
           let png = sheet(theme, settings: model.settings(for: theme.id), width: 1600, views: PreviewView.sheet).flatMap(Self.png) {
            out.append(.image(png, mimeType: "image/png"))
        }
        var info: [String: JSONValue] = [
            "id": .string(theme.id), "file": .string(url.path), "active": .bool(model.activeThemeID == theme.id),
            "plateContrast": .number((theme.plateContrast * 100).rounded() / 100), "notes": notes(theme),
        ]
        if let link = encodeSceneLink(theme) { info["shareLink"] = .string(link.absoluteString) }
        if activate && model.isOff { info["note"] = "The wallpaper is off; update_app_settings with wallpaperOn: true shows it." }
        out.append(.text(JSONValue.object(info).text))
        return MCPToolResult(out)
    }

    private func deleteScene(_ args: [String: JSONValue]) -> MCPToolResult {
        guard let id = args["id"]?.string else { return .error("Pass the id of a scene to delete.") }
        guard model.userThemeIDs.contains(id) else {
            return .error(model.themes.contains(where: { $0.id == id })
                ? "\"\(id)\" is built in and can't be deleted."
                : "No scene with id \"\(id)\".")
        }
        do {
            try ThemeStore.remove(id: id)
        } catch {
            return .error("Deleting failed: \(error.localizedDescription)")
        }
        model.reloadThemes()
        let restored = model.themes.contains { $0.id == id }
        return .text("Moved \"\(id)\" to the Trash.\(restored ? " The built-in scene with that id is back." : "") Showing \(model.activeTheme.name).")
    }
}

/// One tile of a preview sheet.
enum PreviewView: String, CaseIterable {
    case day, dawn, dusk, night, isometric, closeup

    /// What a draft is judged by.
    static let sheet: [PreviewView] = [.day, .night, .isometric, .closeup]

    var lighting: Lighting {
        switch self {
        case .day, .isometric, .closeup: return .fullDay
        case .dawn: return Lighting(dawn: 1)
        case .dusk: return Lighting(dusk: 1)
        case .night: return .fullNight
        }
    }
}

private struct ToolFailure: Error {
    let result: MCPToolResult
}

private extension Double {
    var clean: String { rounded() == self ? String(Int(self)) : String(self) }
}
