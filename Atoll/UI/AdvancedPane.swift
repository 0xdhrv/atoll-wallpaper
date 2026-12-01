import AtollCore
import SwiftUI

struct AdvancedPane: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            AttentionCallout(model: model)
            Section {
                LabeledContent("Status") {
                    Text(model.statusText).monospacedDigit()
                }
                HStack {
                    Button("Read Desktop Now") { model.refresh() }
                        .disabled(model.isOff || !model.onboarded)
                    Button("Show Icon Outlines") { model.showOutlines() }
                        .disabled(model.layout == nil || model.isOff)
                }
            } header: {
                Text("Finder")
            } footer: {
                Text("Atoll asks Finder where your icons are and what they're called. It never opens your files. Outlines show each icon's area in red for 10 seconds.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                Toggle("Steer a visitor with the arrow keys", isOn: $model.playMode)
            } header: {
                Text("Play mode")
            } footer: {
                Text("Works while this window is in front. Esc stops.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section("Displays") {
                ForEach(NSScreen.screens, id: \.self) { screen in
                    LabeledContent(screen.localizedName) {
                        Text("\(Int(screen.frame.width)) × \(Int(screen.frame.height)) pt · \(Int(screen.backingScaleFactor))×")
                            .monospacedDigit()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .overlay(alignment: .bottom) { EggNote(model: model) }
    }
}
