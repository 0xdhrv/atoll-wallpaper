import AtollCore
import SwiftUI

enum SettingsLayout {
    /// Every pane has the same size, so switching tabs never resizes the window.
    static let size = CGSize(width: 620, height: 540)
}

/// First section of every Settings form while Atoll can't follow the desktop:
/// until it can, the land won't match the icons. Symbol and words carry the
/// meaning; the tint only supports them.
struct AttentionCallout: View {
    let model: AppModel

    var body: some View {
        if let problem {
            Section {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title2)
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)
                    Text(problem.message).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button(problem.action, action: problem.perform)
                        .fixedSize()
                }
                .padding(.vertical, 4)
                .listRowBackground(Color.orange.opacity(0.14))
            }
        }
    }

    private var problem: (message: String, action: String, perform: () -> Void)? {
        let message = panelMessage(model.displayed, generator: model.activeTheme.generator) ?? ""
        switch model.displayed {
        case .permissionNeeded:
            return (message, "Open Privacy & Security…", { model.openAutomationSettings() })
        case .stale:
            return (message, "Refresh", { model.refresh() })
        default:
            return nil
        }
    }
}

/// A scene's thumbnail. Its far colour holds the space until the render
/// arrives, so rows never change size.
struct SceneThumbnail: View {
    let model: AppModel
    let theme: ThemeDefinition

    var body: some View {
        Color(rgb: theme.palette.far)
            .overlay {
                if let image = model.thumbnails[theme.id] {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.none)
                        .aspectRatio(contentMode: .fill)
                        .transition(.opacity)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
            )
            .animation(.easeOut(duration: 0.2), value: model.thumbnails[theme.id] != nil)
            .accessibilityHidden(true)
    }
}

/// The easter egg's one line of feedback, shown for a few seconds.
struct EggNote: View {
    let model: AppModel

    var body: some View {
        ZStack {
            if let note = model.eggNote {
                Label(note, systemImage: "pawprint")
                    .font(.callout)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color(nsColor: .windowBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                    )
                    .padding(.bottom, 16)
                    .transition(.opacity.combined(with: .offset(y: 6)))
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.eggNote)
        .allowsHitTesting(false)
    }
}

extension Color {
    init(rgb: RGB) { self.init(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b) }
}
