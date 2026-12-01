import AppKit
import AtollCore
import SwiftUI

struct AboutPane: View {
    let model: AppModel
    @State private var taps = 0
    @State private var lastTap = Date.distantPast

    /// "Version 1.0 (1)" from the bundle; a bare binary has neither.
    static var version: String {
        let info = Bundle.main.infoDictionary
        guard let short = info?["CFBundleShortVersionString"] as? String else { return "Development build" }
        let build = info?["CFBundleVersion"] as? String
        return build.map { "Version \(short) (\($0))" } ?? "Version \(short)"
    }

    static var copyright: String {
        Bundle.main.infoDictionary?["NSHumanReadableCopyright"] as? String ?? "© Dhruv Suthar"
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 76, height: 76)
                        .onTapGesture(perform: tapIcon)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Atoll").font(.title.weight(.semibold))
                        Text(Self.version).foregroundStyle(.secondary).textSelection(.enabled)
                        Text("A live wallpaper for macOS").font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)
                Text("Your icons sit on land that grows, sinks and drifts as you move them. No account, no telemetry, no network calls.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("This Mac") {
                LabeledContent("Scene", value: model.activeTheme.name)
                LabeledContent("Scenes available", value: "\(model.themes.count)")
                LabeledContent("Desktop items", value: model.layout.map { "\($0.items.count)" } ?? "Not read yet")
                LabeledContent("Displays", value: "\(NSScreen.screens.count)")
                LabeledContent("Finder access", value: finderAccess)
            }
            Section {
                LabeledContent("Made by", value: "Dhruv Suthar")
            } footer: {
                Text(Self.copyright).font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center).padding(.top, 4)
            }
        }
        .formStyle(.grouped)
        .overlay(alignment: .bottom) { EggNote(model: model) }
    }

    private var finderAccess: String {
        switch model.displayed {
        case .firstRun: return "Not set up"
        case .permissionNeeded: return "Not allowed"
        default: return "Allowed"
        }
    }

    /// Five quick taps on the icon bring a cat ashore.
    private func tapIcon() {
        let now = Date()
        taps = now.timeIntervalSince(lastTap) < 0.6 ? taps + 1 : 1
        lastTap = now
        if taps == 5 {
            taps = 0
            model.meow()
        }
    }
}
