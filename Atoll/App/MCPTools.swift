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
    To make a new wallpaper: get_scene on a similar scene for a starting point, then preview_scene with an \
    inline `scene` to look at drafts without saving, then create_scene to save it and put it on the desktop. \
    The plate colour sits under white filenames and must reach 4.5:1 contrast; errors name a passing colour.
    Previews show grey squares for icons and never filenames.
    """

    // MARK: Catalog

    static let catalog: [MCPTool] = [
        MCPTool(
            name: "get_status", title: "Get Atoll status",
            description: "Whether the wallpaper is on, sync status, the active scene, and every app-wide setting.",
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
            description: "Renders a scene around the user's icon layout (grey squares, no filenames) and returns a PNG. Pass a saved scene's id, or an unsaved `scene` definition to try a draft. Changes nothing.",
            inputSchema: [
                "type": "object",
                "properties": [
                    "id": ["type": "string", "description": "A saved scene. Defaults to the active scene."],
                    "scene": SceneAuthoring.sceneSchema.merging(["description": "An unsaved scene to render instead of id."]),
                    "settings": ["type": "object", "description": "Slider values for this render only, as in update_scene_settings. Not saved."],
                    "time": ["type": "string", "description": "Time of day as HH:MM, e.g. 06:30 for dawn or 21:00 for night. Defaults to the current light."],
                    "width": ["type": "integer", "minimum": 480, "maximum": 2560, "description": "Image width in pixels. Default 1280."],
                ],
            ],
            readOnly: true
        ),
        MCPTool(
            name: "create_scene", title: "Save a new scene",
            description: "Validates a scene, saves it to Application Support › Atoll › Themes, and by default shows it on the desktop and returns a preview. To edit an existing scene, send its definition back with replace: true; replacing a built-in scene keeps the original underneath, and delete_scene brings it back.",
            inputSchema: [
                "type": "object",
                "properties": [
                    "scene": SceneAuthoring.sceneSchema,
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
        var light: Lighting?
        if let time = args["time"]?.string {
            let parts = time.split(separator: ":").compactMap { Double($0) }
            guard parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else {
                return .error("time must be HH:MM, e.g. 18:45.")
            }
            let doy = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 172
            light = lighting(minutes: parts[0] * 60 + parts[1], dayOfYear: doy)
        }
        let width = min(max(args["width"]?.number ?? 1280, 480), 2560)
        guard let png = render(theme, settings: settings, width: width, lighting: light) else {
            return .error("The preview couldn't be drawn.")
        }
        var note = "\(theme.name) (\(theme.generator.rawValue))"
        if let time = args["time"]?.string { note += " at \(time)" }
        if model.layout?.items.isEmpty ?? true { note += ", around a sample desktop because Atoll hasn't read this one yet" }
        return MCPToolResult([.image(png, mimeType: "image/png"), .text(note + ".")])
    }

    private func render(_ theme: ThemeDefinition, settings: ThemeSettings, width: Double, lighting: Lighting?) -> Data? {
        guard let scene = model.makeOffscreenScene(
            theme: theme, settings: settings, width: width, placeholders: true, lighting: lighting, sampleWhenEmpty: true
        ) else { return nil }
        scene.setVisitorsAllowed(model.visitorsEnabled && settings.visitors)
        for _ in 0..<90 { scene.stepVisitors(dt: 1.0 / 30) }
        guard let image = scene.renderImage(time: 12, animateWater: true) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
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
        let url: URL
        do {
            url = try ThemeStore.save(theme)
        } catch {
            return .error("Saving failed: \(error.localizedDescription)")
        }
        let activate = args["activate"]?.bool ?? true
        model.reloadThemes(select: activate ? theme.id : nil)
        var out: [MCPContent] = []
        if args["preview"]?.bool ?? true, let png = render(theme, settings: model.settings(for: theme.id), width: 1280, lighting: nil) {
            out.append(.image(png, mimeType: "image/png"))
        }
        var info: [String: JSONValue] = [
            "id": .string(theme.id), "file": .string(url.path), "active": .bool(model.activeThemeID == theme.id),
            "plateContrast": .number((theme.plateContrast * 100).rounded() / 100),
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

private struct ToolFailure: Error {
    let result: MCPToolResult
}

private extension Double {
    var clean: String { rounded() == self ? String(Int(self)) : String(self) }
}
