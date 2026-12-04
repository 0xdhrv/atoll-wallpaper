import AtollCore
import SwiftUI

/// FR-07: status line first, then Scene, Isometric view, Pause, Refresh, Settings, Turn off, Quit.
struct MenuContent: View {
    let model: AppModel
    let windows: WindowManager

    var body: some View {
        if case .firstRun = model.displayed {
            Button("Set up Atoll…") { windows.showOnboarding() }
        } else {
            Text(model.statusText)
        }
        if case .permissionNeeded = model.displayed {
            Button("Open Privacy & Security…") { model.openAutomationSettings() }
        }
        Divider()

        Menu("Scene") {
            ForEach(model.sceneOrder) { theme in
                Toggle(theme.name, isOn: Binding(
                    get: { model.activeThemeID == theme.id },
                    set: { _ in model.selectTheme(theme.id) }
                ))
            }
        }
        Toggle("Isometric view", isOn: Binding(
            get: { model.isometric },
            set: { model.isometric = $0 }
        ))
        .disabled(model.isOff)
        Toggle("Pause animation", isOn: Binding(
            get: { model.pausedByUser },
            set: { model.pausedByUser = $0 }
        ))
        .disabled(model.isOff)
        Button("Refresh desktop") { model.refresh() }
            .keyboardShortcut("r")
            .disabled(model.isOff || !model.onboarded)
        Button("Settings…") { windows.showSettings() }
            .keyboardShortcut(",")
        Divider()
        if model.isOff {
            Button("Turn on wallpaper") { model.turnOn() }
        } else {
            Button("Turn off wallpaper") { model.turnOff() }
        }
        Button("Quit Atoll") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
