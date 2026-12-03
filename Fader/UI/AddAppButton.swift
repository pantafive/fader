import SwiftUI
import UniformTypeIdentifiers

/// Pins apps picked from /Applications to the mixer, so an app that only
/// sounds a short alert can be lowered or muted before it next plays.
struct AddAppButton: View {
    @Environment(MixerEngine.self) private var engine

    var body: some View {
        Button(action: chooseApps) {
            Label("Add App…", systemImage: "plus")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .help("Keep an app in this list before it plays")
    }

    /// The popover closes once the panel takes focus, so the pick goes
    /// straight to the engine rather than through view state.
    private func chooseApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        // An accessory app's panel opens behind the frontmost app otherwise.
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let app = PinnedApp(bundleURL: url) { engine.pin(app) }
        }
    }
}
