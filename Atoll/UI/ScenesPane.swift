import AtollCore
import MetalKit
import SwiftUI

/// Which scene the customize sheet is open for.
private struct SceneTarget: Identifiable {
    let id: String
}

/// The scene on your desktop, then every scene as a numbered list. 1–9 apply
/// the first nine from the keyboard; Customize… opens a scene's settings.
struct ScenesPane: View {
    @Bindable var model: AppModel
    @State private var editing: SceneTarget?

    var body: some View {
        let order = model.sceneOrder
        Form {
            AttentionCallout(model: model)
            current
            Section {
                ForEach(Array(order.enumerated()), id: \.element.id) { index, theme in
                    SceneRow(model: model, index: index, theme: theme) {
                        editing = SceneTarget(id: theme.id)
                    }
                }
            } header: {
                HStack {
                    Text("Scenes")
                    Spacer()
                    Toggle("Shuffle", isOn: $model.randomMode)
                        .toggleStyle(.checkbox)
                        .help("Switch to a different scene on a schedule.")
                    Picker("Shuffle interval", selection: $model.randomInterval) {
                        ForEach(RandomInterval.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(!model.randomMode)
                }
                .controlSize(.small)
            } footer: {
                Text("Press 1–9 to switch scenes while this window is in front.")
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

    private var current: some View {
        let theme = model.activeTheme
        return Section("On your desktop") {
            HStack(spacing: 14) {
                LivePreview(model: model, themeID: theme.id, width: 196, lighting: model.lighting)
                    .frame(width: 196, height: 196 / previewAspect)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
                    )
                    .accessibilityLabel("Live preview of \(theme.name)")
                VStack(alignment: .leading, spacing: 3) {
                    Text(theme.name).font(.title3.weight(.semibold))
                    Text(model.statusText)
                        .font(.callout).foregroundStyle(.secondary)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button("Customize…") { editing = SceneTarget(id: theme.id) }
            }
            .padding(.vertical, 4)
        }
    }
}

private struct SceneRow: View {
    let model: AppModel
    let index: Int
    let theme: ThemeDefinition
    let onCustomize: () -> Void

    private var isActive: Bool { model.activeThemeID == theme.id }

    var body: some View {
        HStack(spacing: 10) {
            Text("\(index + 1)")
                .font(.body.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 22, alignment: .trailing)
                .accessibilityHidden(true)
            SceneThumbnail(model: model, theme: theme)
                .frame(width: 44, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(theme.name).fontWeight(.medium).lineLimit(1)
                Text(theme.generatorTag)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if isActive {
                Label("In use", systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
            } else {
                Button("Use") { model.selectTheme(theme.id) }
                    .accessibilityLabel("Use \(theme.name)")
            }
            Button("Customize…", action: onCustomize)
                .accessibilityLabel("Customize \(theme.name)")
        }
        .padding(.vertical, 2)
        .buttonStyle(.borderless)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Scene \(index + 1), \(theme.name)\(isActive ? ", in use" : "")")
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

    /// Pixel size only matters while Pixel art is on.
    private var visibleKeys: [SettingKey] {
        let pixelArt = model.settings(for: themeID).pixelArt
        return theme.settingsSchema.filter { $0 != .pixelSize || pixelArt }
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
