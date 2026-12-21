import AppKit
import AtollCore

// MARK: - Themes

enum ThemeStore {
    /// Scenes the user added: from a share link, the Scene Lab, or by hand.
    static var userDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Atoll/Themes", isDirectory: true)
    }

    /// Ids of the scenes in the user's folder.
    static func userIDs() -> Set<String> {
        Set(userFiles().compactMap { try? JSONDecoder().decode(ThemeDefinition.self, from: Data(contentsOf: $0)).id })
    }

    private static func userFiles() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: userDirectory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Writes a scene to the user's folder as `<id>.json`.
    @discardableResult
    static func save(_ theme: ThemeDefinition) throws -> URL {
        try FileManager.default.createDirectory(at: userDirectory, withIntermediateDirectories: true)
        let url = userDirectory.appendingPathComponent("\(theme.id).json")
        try themeFileData(theme).write(to: url, options: .atomic)
        return url
    }

    /// Moves a scene from the user's folder to the Trash. A built-in scene
    /// it replaced comes back on the next load.
    static func remove(id: String) throws {
        let files = userFiles().filter {
            (try? JSONDecoder().decode(ThemeDefinition.self, from: Data(contentsOf: $0)))?.id == id
        }
        guard !files.isEmpty else { throw CocoaError(.fileNoSuchFile) }
        for url in files { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
    }

    /// The file a user scene lives in, when there is one.
    static func userFile(id: String) -> URL? {
        userFiles().first { (try? JSONDecoder().decode(ThemeDefinition.self, from: Data(contentsOf: $0)))?.id == id }
    }

    /// Loads the user's scenes, then Themes/*.json from the bundle. A user scene
    /// with a built-in id replaces it. Themes whose plate fails 4.5:1 against
    /// white label text are refused and never listed.
    static func load() -> [ThemeDefinition] {
        var urls: [URL] = userFiles()
        if let dir = Bundle.main.url(forResource: "Themes", withExtension: nil) {
            urls += (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        }
        urls += Bundle.main.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? []
        let data = urls.filter { $0.pathExtension == "json" }.compactMap { try? Data(contentsOf: $0) }
        let (themes, rejected) = loadThemes(data)
        if !rejected.isEmpty { NSLog("Atoll: refused themes below 4.5:1 or unreadable: \(rejected)") }
        return themes
    }
}

// MARK: - Settings

enum RandomInterval: String, CaseIterable, Identifiable {
    case hourly, threeHours, daily, onWake

    var id: String { rawValue }

    var label: String {
        switch self {
        case .hourly: return "Every hour"
        case .threeHours: return "Every 3 hours"
        case .daily: return "Every day"
        case .onWake: return "On wake"
        }
    }

    var seconds: TimeInterval? {
        switch self {
        case .hourly: return 3600
        case .threeHours: return 3 * 3600
        case .daily: return 24 * 3600
        case .onWake: return nil
        }
    }
}

/// Per-theme slider values and app preferences in UserDefaults. Every change
/// is saved immediately; there is no Save button.
@MainActor
final class SettingsStore {
    private let defaults = UserDefaults.standard
    private var cache: [String: ThemeSettings] = [:]

    func settings(for themeID: String) -> ThemeSettings {
        if let s = cache[themeID] { return s }
        let s = defaults.data(forKey: "themeSettings.\(themeID)")
            .flatMap { try? JSONDecoder().decode(ThemeSettings.self, from: $0) }
            ?? .defaults(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        cache[themeID] = s
        return s
    }

    func set(_ settings: ThemeSettings, for themeID: String) {
        cache[themeID] = settings
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: "themeSettings.\(themeID)")
        }
    }

    func bool(_ key: String, default value: Bool) -> Bool {
        defaults.object(forKey: key) as? Bool ?? value
    }

    func set(_ value: Bool, _ key: String) { defaults.set(value, forKey: key) }

    var activeThemeID: String? {
        get { defaults.string(forKey: "activeTheme") }
        set { defaults.set(newValue, forKey: "activeTheme") }
    }

    var randomInterval: RandomInterval {
        get { defaults.string(forKey: "randomInterval").flatMap(RandomInterval.init) ?? .hourly }
        set { defaults.set(newValue.rawValue, forKey: "randomInterval") }
    }
}

// MARK: - Wallpaper

/// Saves and restores the user's own wallpaper, and writes mirror frames.
/// The saved original is never overwritten with an Atoll frame.
@MainActor
final class WallpaperStore {
    struct Saved: Codable {
        var url: URL
        var scaling: Int?
        var allowClipping: Bool?
        var fillColor: String?
    }

    let supportDir: URL
    let framesDir: URL
    private var originalsURL: URL { supportDir.appendingPathComponent("original-wallpapers.json") }
    private(set) var originals: [String: Saved] = [:]

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        supportDir = base.appendingPathComponent("Atoll", isDirectory: true)
        framesDir = supportDir.appendingPathComponent("frames", isDirectory: true)
        try? FileManager.default.createDirectory(at: framesDir, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: originalsURL),
           let saved = try? JSONDecoder().decode([String: Saved].self, from: data) {
            originals = saved
        }
    }

    func isAtollFrame(_ url: URL) -> Bool {
        url.standardizedFileURL.path.hasPrefix(framesDir.standardizedFileURL.path)
    }

    /// Saves each screen's current wallpaper as its original, unless it is an Atoll frame.
    func captureOriginals() {
        let ws = NSWorkspace.shared
        for screen in NSScreen.screens {
            guard let uuid = screen.displayUUID, let url = ws.desktopImageURL(for: screen), !isAtollFrame(url) else { continue }
            let opts = ws.desktopImageOptions(for: screen) ?? [:]
            originals[uuid.uuidString] = Saved(
                url: url,
                scaling: (opts[.imageScaling] as? NSNumber)?.intValue,
                allowClipping: (opts[.allowClipping] as? NSNumber)?.boolValue,
                fillColor: (opts[.fillColor] as? NSColor).flatMap(Self.hex)
            )
        }
        persist()
    }

    /// Puts each screen's saved original back.
    func restoreOriginals() {
        let ws = NSWorkspace.shared
        for screen in NSScreen.screens {
            guard let uuid = screen.displayUUID, let saved = originals[uuid.uuidString] else { continue }
            guard let current = ws.desktopImageURL(for: screen), isAtollFrame(current) else { continue }
            var opts: [NSWorkspace.DesktopImageOptionKey: Any] = [:]
            if let s = saved.scaling { opts[.imageScaling] = NSNumber(value: s) }
            if let c = saved.allowClipping { opts[.allowClipping] = NSNumber(value: c) }
            if let hex = saved.fillColor, let rgb = RGB(hex: hex) {
                opts[.fillColor] = NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
            }
            try? ws.setDesktopImageURL(saved.url, for: screen, options: opts)
        }
    }

    /// FR-13: writes a settled frame and makes it the system wallpaper.
    func mirror(_ image: CGImage, displayUUID: UUID, layoutHash: UInt64) {
        guard let screen = NSScreen.screens.first(where: { $0.displayUUID == displayUUID }) else { return }
        let url = framesDir.appendingPathComponent("\(displayUUID.uuidString)-\(String(layoutHash, radix: 16)).png")
        let rep = NSBitmapImageRep(cgImage: image)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        do {
            try png.write(to: url, options: .atomic)
            try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [
                .imageScaling: NSNumber(value: NSImageScaling.scaleAxesIndependently.rawValue),
                .allowClipping: NSNumber(value: true),
            ])
        } catch {
            NSLog("Atoll: mirror failed: \(error)")
        }
        pruneFrames(displayUUID: displayUUID, keep: 3)
    }

    private func pruneFrames(displayUUID: UUID, keep: Int) {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: framesDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let mine = files.filter { $0.lastPathComponent.hasPrefix(displayUUID.uuidString) }
            .sorted {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return a > b
            }
        for url in mine.dropFirst(keep) { try? fm.removeItem(at: url) }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(originals) else { return }
        try? data.write(to: originalsURL, options: .atomic)
    }

    private static func hex(_ c: NSColor) -> String? {
        guard let s = c.usingColorSpace(.sRGB) else { return nil }
        return RGB(r: Double(s.redComponent), g: Double(s.greenComponent), b: Double(s.blueComponent)).hexString
    }
}
