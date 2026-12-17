import SwiftUI
import UniformTypeIdentifiers

/// Pins apps picked from /Applications, or programs without a bundle picked
/// by their executable, to the mixer, so one that only sounds a short alert
/// can be lowered or muted before it next plays.
struct AddAppButton: View {
    @Environment(MixerEngine.self) private var engine

    var body: some View {
        Button(action: chooseApps) {
            // Plus centered in the app-icon column, title in line with names.
            HStack(spacing: 6) {
                Image(systemName: "plus")
                    .frame(width: AppRowView.nameLineHeight)
                Text("Add App…")
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Keep an app or program in this list before it plays")
    }

    /// The popover may close while the panel is up, so the pick goes
    /// straight to the engine rather than through view state.
    private func chooseApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application, .unixExecutable]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        // The popover floats at pop-up-menu level and would cover the
        // panel's file list. The sandboxed panel ignores its own level, so
        // drop the popover (the window this click came from) below it
        // while the panel is up.
        let popover = NSApp.currentEvent?.window
        let popoverLevel = popover?.level
        popover?.level = .normal
        defer { if let popoverLevel { popover?.level = popoverLevel } }
        // An accessory app's panel opens behind the frontmost app otherwise.
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            let isBundle = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            if let app = isBundle ? PinnedApp(bundleURL: url) : PinnedApp(executableURL: url) {
                engine.pin(app)
            }
        }
    }
}
