import AtollCore
import SwiftUI

struct GeneralPane: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            AttentionCallout(model: model)
            Section("Wallpaper") {
                Toggle("Show the wallpaper", isOn: Binding(
                    get: { !model.isOff },
                    set: { $0 ? model.turnOn() : model.turnOff() }
                ))
                Toggle("Pause animation", isOn: $model.pausedByUser)
                    .disabled(model.isOff)
                Toggle("Pause on battery", isOn: $model.pauseOnBattery)
            }
            Section {
                Picker("Light follows", selection: $model.lightingMode) {
                    ForEach(LightingMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            } header: {
                Text("Time of day")
            } footer: {
                Text(lightingHelp)
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                Toggle("Ripples and splashes under the cursor", isOn: $model.interactive)
                Toggle("Ambient visitors", isOn: $model.visitorsEnabled)
                Toggle("Name islands that hold one folder", isOn: $model.namedIslands)
                Toggle("Read the desktop into island scenes", isOn: $model.desktopDetails)
            } header: {
                Text("Desktop")
            } footer: {
                Text("Clicks always go to Finder. Ripples only appear over open water or ground. Reading the desktop gives apps a lighthouse, disks a volcano and aliases stepping stones; close islands get bridges and far ones a ferry. Old files gather moss, new screenshots wash up in bottles, and a crowded desktop raises a swell.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section("App") {
                Toggle("Launch at login", isOn: Binding(
                    get: { _ = model.loginVersion; return model.launchAtLogin },
                    set: { model.launchAtLogin = $0 }
                ))
                Toggle("Mirror to system wallpaper", isOn: $model.mirrorEnabled)
                if model.mirrorEnabled {
                    Text("The scene stays on the current Space when Atoll isn't running.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .overlay(alignment: .bottom) { EggNote(model: model) }
    }

    private var lightingHelp: String {
        switch model.lightingMode {
        case .clock: return "Dawn, day, dusk and night follow your Mac's clock."
        case .appearance: return "Day in Light Mode, night in Dark Mode."
        case .day: return "Always daylight."
        }
    }
}
