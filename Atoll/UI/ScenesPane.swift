import AtollCore
import MetalKit
import SwiftUI

/// Which scene the customize sheet is open for.
private struct SceneTarget: Identifiable {
    let id: String
}

/// The scene on your desktop with the view switch, then every scene as a
/// gallery grouped by kind. Clicking a card puts it on the desktop; 1–9 pick
/// the first nine from the keyboard.
struct ScenesPane: View {
    @Bindable var model: AppModel
    @State private var editing: SceneTarget?

    var body: some View {
        Form {
            AttentionCallout(model: model)
            current
            ForEach(groups, id: \.title) { group in
                Section(group.title) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 4),
                              alignment: .leading, spacing: 14) {
                        ForEach(group.themes) { theme in
                            SceneCard(model: model, theme: theme, number: number(of: theme)) {
                                editing = SceneTarget(id: theme.id)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            Section {
                HStack {
                    Button("Copy Share Link") { model.copyShareLink(themeID: model.activeThemeID) }
                        .help("Copies an atoll:// link that adds \(model.activeTheme.name) to Atoll on another Mac.")
                    Button("Open Scenes Folder") { model.openScenesFolder() }
                    Button("Reload Scenes") { model.reloadThemes() }
                }
            } header: {
                Text("Your scenes")
            } footer: {
                Text("Scenes in the folder and from atoll:// links appear here; the Scene Lab writes the same files. Press 1–9 to switch to the first nine scenes while this window is in front. Right-click a scene to customize it.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .sheet(item: $editing) { target in
            SceneSheet(model: model, themeID: target.id)
        }
        .overlay(alignment: .bottom) { EggNote(model: model) }
    }

    private var groups: [(title: String, themes: [ThemeDefinition])] {
        let order = model.sceneOrder
        return [(GeneratorKind.shore, "Islands"), (.canopy, "Clouds"), (.clearing, "Clearings")].compactMap { kind, title in
            let themes = order.filter { $0.generator == kind }
            return themes.isEmpty ? nil : (title, themes)
        }
    }

    /// 1–9 for the first nine scenes, in gallery order.
    private func number(of theme: ThemeDefinition) -> Int? {
        guard let i = model.sceneOrder.firstIndex(where: { $0.id == theme.id }), i < 9 else { return nil }
        return i + 1
    }

    private var current: some View {
        let theme = model.activeTheme
        return Section("On your desktop") {
            HStack(alignment: .top, spacing: 16) {
                LivePreview(model: model, themeID: theme.id, width: 196, lighting: model.lighting)
                    .frame(width: 196, height: 196 / previewAspect)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
                    )
                    .accessibilityLabel("Live preview of \(theme.name)")
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(theme.name).font(.title3.weight(.semibold))
                        Text(model.statusText)
                            .font(.callout).foregroundStyle(.secondary)
                            .monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Picker("View", selection: $model.isometric) {
                        Label("Flat", systemImage: "square").tag(false)
                        Label("Isometric", systemImage: "cube").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .help("Isometric tilts every scene into 3D: raised islands, clouds and trees, and modelled visitors.")
                    .accessibilityLabel("View")
                    Button("Customize \(theme.name)…") { editing = SceneTarget(id: theme.id) }
                }
                .padding(.top, 2)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            LabeledContent {
                HStack(spacing: 8) {
                    Picker("Shuffle interval", selection: $model.randomInterval) {
                        ForEach(RandomInterval.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(!model.randomMode)
                    Toggle("Shuffle scenes", isOn: $model.randomMode)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            } label: {
                Text("Shuffle scenes")
                Text("Switch to a different scene on a schedule.")
            }
        }
    }
}

/// One scene in the gallery: click to put it on the desktop. The scene in use
/// carries an accent ring; the ring's space is always reserved, so nothing moves.
private struct SceneCard: View {
    let model: AppModel
    let theme: ThemeDefinition
    let number: Int?
    let onCustomize: () -> Void
    @State private var hovering = false

    private var isActive: Bool { model.activeThemeID == theme.id }

    var body: some View {
        Button { model.selectTheme(theme.id) } label: {
            VStack(alignment: .leading, spacing: 6) {
                SceneThumbnail(model: model, theme: theme)
                    .aspectRatio(previewAspect, contentMode: .fit)
                    .padding(3)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.accentColor, lineWidth: 2)
                            .opacity(isActive ? 1 : 0)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.25), lineWidth: 1)
                            .opacity(hovering && !isActive ? 1 : 0)
                    )
                    .overlay(alignment: .topTrailing) {
                        if isActive {
                            Image(systemName: "checkmark.circle.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color.accentColor)
                                .font(.system(size: 15))
                                .padding(6)
                        }
                    }
                HStack(spacing: 4) {
                    Text(theme.name)
                        .font(.callout)
                        .foregroundStyle(isActive ? .primary : .secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if let number {
                        Text("\(number)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Use \(theme.name)") { model.selectTheme(theme.id) }
                .disabled(isActive)
            Button("Customize \(theme.name)…", action: onCustomize)
        }
        .help(isActive ? "\(theme.name) is on your desktop. Right-click to customize." : "Put \(theme.name) on your desktop. Right-click to customize.")
        .accessibilityLabel(theme.name)
        .accessibilityValue(isActive ? "In use" : "")
        .accessibilityHint("Puts this scene on your desktop.")
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityAction(named: "Customize") { onCustomize() }
    }
}

// MARK: - Sheet

/// A scene's settings with its live preview. Changes show on the desktop as
/// you make them; Cancel puts back what was there when the sheet opened.
private struct SceneSheet: View {
    @Bindable var model: AppModel
    let themeID: String
    @State private var original: ThemeSettings
    @State private var exporting = false
    @State private var shareAnchor = ShareAnchor()
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel, themeID: String) {
        self.model = model
        self.themeID = themeID
        _original = State(initialValue: model.settings(for: themeID))
    }

    private var theme: ThemeDefinition { model.theme(themeID) }
    private var isActive: Bool { model.activeThemeID == themeID }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Customize \(theme.name)")
                .font(.headline)
                .padding([.top, .horizontal], 20)
            Form {
                Section {
                    LivePreview(model: model, themeID: themeID, width: 420, lighting: nil)
                        .aspectRatio(previewAspect, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
                        )
                        .accessibilityLabel("Live preview of \(theme.name)")
                    TimeScrubber(model: model)
                } footer: {
                    Text("Scrub to see the scene at any hour. Your desktop keeps the real time.")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(sections, id: \.self) { section in
                    Section(section) {
                        ForEach(visibleKeys.filter { $0.section == section }, id: \.self) { key in
                            SettingRow(model: model, themeID: themeID, key: key)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            buttons
        }
        .frame(width: 500, height: 520)
        .onDisappear { model.previewMinutes = nil }
    }

    private var buttons: some View {
        HStack {
            Menu {
                Button("Share Image…") { share(video: false) }
                Button("Share Video…") { share(video: true) }
            } label: {
                Text(exporting ? "Exporting…" : "Share")
            }
            .fixedSize()
            .disabled(exporting)
            .background(ShareAnchorView(anchor: shareAnchor))
            Spacer()
            Button("Cancel", role: .cancel) {
                restore()
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            if !isActive {
                Button("Use Scene") { model.selectTheme(themeID) }
            }
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(20)
    }

    private func restore() {
        for key in theme.settingsSchema where model.settings(for: themeID)[key] != original[key] {
            model.update(key, to: original[key], themeID: themeID)
        }
        model.commitSettings(themeID: themeID)
    }

    /// Pixel size only matters while Pixel art is on, height while the view is isometric.
    private var visibleKeys: [SettingKey] {
        let s = model.settings(for: themeID)
        return theme.settingsSchema.filter { ($0 != .pixelSize || s.pixelArt) && ($0 != .height || model.isometric) }
    }

    private var sections: [String] {
        var seen: [String] = []
        for key in visibleKeys where !seen.contains(key.section) { seen.append(key.section) }
        return seen
    }

    private func share(video: Bool) {
        exporting = true
        Task { @MainActor in
            defer { exporting = false }
            let url = video
                ? await Exporter.exportVideo(model: model, themeID: themeID)
                : Exporter.exportImage(model: model, themeID: themeID)
            guard let url, let view = shareAnchor.view else { return }
            NSSharingServicePicker(items: [url]).show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        }
    }
}

private var previewAspect: CGFloat {
    guard let frame = NSScreen.main?.frame, frame.height > 0 else { return 16 / 10 }
    return frame.width / frame.height
}

/// Scrubs the preview through the day. The arrow returns to the clock.
struct TimeScrubber: View {
    @Bindable var model: AppModel

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        return f
    }()

    private var nowMinutes: Double {
        let c = Calendar.current.dateComponents([.hour, .minute], from: model.clock)
        return Double((c.hour ?? 12) * 60 + (c.minute ?? 0))
    }

    private var label: String {
        guard let m = model.previewMinutes else { return "Now" }
        let date = Calendar.current.startOfDay(for: Date()).addingTimeInterval(m * 60)
        return Self.formatter.string(from: date)
    }

    private var symbol: String {
        switch model.previewLighting.dominant {
        case .dawn: return "sunrise"
        case .day: return "sun.max"
        case .dusk: return "sunset"
        case .night: return "moon.stars"
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            Slider(
                value: Binding(get: { model.previewMinutes ?? nowMinutes }, set: { model.previewMinutes = $0 }),
                in: 0...1439, step: 15
            )
            .labelsHidden()
            .accessibilityLabel("Preview time of day")
            .accessibilityValue(label)
            Text(label)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .trailing)
            Button {
                model.previewMinutes = nil
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("Back to now")
            .opacity(model.previewMinutes == nil ? 0 : 1)
            .disabled(model.previewMinutes == nil)
            .accessibilityLabel("Back to now")
        }
        .disabled(model.lightingMode != .clock)
        .help(model.lightingMode == .clock ? "" : "Light follows \(model.lightingMode.label.lowercased()). Change it in General.")
    }
}

struct SettingRow: View {
    let model: AppModel
    let themeID: String
    let key: SettingKey

    var body: some View {
        let value = model.settings(for: themeID)[key]
        if key.isToggle {
            Toggle(isOn: Binding(
                get: { value >= 0.5 },
                set: {
                    model.update(key, to: $0 ? 1 : 0, themeID: themeID)
                    model.commitSettings(themeID: themeID)
                }
            )) {
                Text(key.label)
                Text(key.helper)
            }
        } else {
            LabeledContent {
                HStack(spacing: 8) {
                    slider(value: value)
                        .frame(width: 140)
                        .accessibilityLabel(key.label)
                        .accessibilityValue(key.format(value))
                    Text(key.format(value))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
            } label: {
                Text(key.label)
                Text(key.helper)
            }
        }
    }

    @ViewBuilder private func slider(value: Double) -> some View {
        let binding = Binding(get: { value }, set: { model.update(key, to: $0, themeID: themeID) })
        let done: (Bool) -> Void = { editing in if !editing { model.commitSettings(themeID: themeID) } }
        if let step = key.step {
            Slider(value: binding, in: key.range, step: step, onEditingChanged: done).labelsHidden()
        } else {
            Slider(value: binding, in: key.range, onEditingChanged: done).labelsHidden()
        }
    }
}

// MARK: - Live preview

/// An animated preview of a scene on the user's own layout. With `lighting`
/// it shows that light; without, it follows the time scrubber.
struct LivePreview: NSViewRepresentable {
    let model: AppModel
    let themeID: String
    let width: CGFloat
    let lighting: Lighting?

    final class Coordinator {
        var renderer: HostRenderer?
        var key = ""
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MTKView {
        MTKView(frame: .zero, device: MetalContext.shared.device)
    }

    func updateNSView(_ view: MTKView, context: Context) {
        let settings = model.settings(for: themeID)
        let light = lighting ?? model.previewLighting
        let sceneKey = "\(themeID)|\(settings.hashValue)|\(model.layoutVersion)|"
        let key = sceneKey + "\(light.hashValue)"
        guard key != context.coordinator.key else { return }
        let sameScene = context.coordinator.key.hasPrefix(sceneKey)
        context.coordinator.key = key
        // A new time only re-lights the existing scene.
        if sameScene, let renderer = context.coordinator.renderer {
            renderer.scene.lighting = light
            renderer.scene.setPalette(model.theme(themeID).palette(for: light))
            renderer.requestFrame()
            return
        }
        let widthPx = width * (view.window?.backingScaleFactor ?? 2)
        guard let scene = model.makeOffscreenScene(themeID: themeID, width: widthPx, lighting: light) else { return }
        let visitors = settings.visitors && model.visitorsEnabled
        scene.setVisitorsAllowed(visitors)
        let renderer = HostRenderer(scene: scene)
        renderer.showsVisitors = visitors
        renderer.attach(to: view)
        renderer.apply(policy: model.pauseReason == nil ? .live : .still)
        context.coordinator.renderer = renderer
    }
}

// MARK: - Share anchor

@MainActor
final class ShareAnchor {
    weak var view: NSView?
}

struct ShareAnchorView: NSViewRepresentable {
    let anchor: ShareAnchor
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        anchor.view = v
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) { anchor.view = nsView }
}
