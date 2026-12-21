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
            MCPSection(model: model)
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

/// Lets AI agents drive Atoll over MCP, and shows how to connect one.
private struct MCPSection: View {
    @Bindable var model: AppModel

    var body: some View {
        Section {
            Toggle("Allow MCP connections", isOn: $model.mcpEnabled)
            if model.mcpEnabled {
                LabeledContent("Address") {
                    switch model.mcpState {
                    case .listening:
                        Text(AppModel.mcpURL).textSelection(.enabled).monospaced()
                    case let .failed(message):
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    case .stopped:
                        Text("Starting…").foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Button("Copy Claude Code Command") { copy(Self.claudeCodeCommand) }
                    Button("Copy Config for Claude Desktop") { copy(Self.desktopConfig) }
                }
            }
        } header: {
            Text("Agents")
        } footer: {
            Text("AI agents on this Mac can switch scenes, change these settings and save new scenes, over the Model Context Protocol. Web pages can't connect, and previews show grey squares, never filenames.")
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    static var claudeCodeCommand: String {
        "claude mcp add --transport http atoll \(AppModel.mcpURL)"
    }

    /// For clients that start a stdio server: Atoll's own binary bridges to the running app.
    static var desktopConfig: String {
        let path = Bundle.main.executablePath ?? "/Applications/Atoll.app/Contents/MacOS/Atoll"
        let config: JSONValue = ["mcpServers": ["atoll": ["command": .string(path), "args": ["--mcp"]]]]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(config)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}
