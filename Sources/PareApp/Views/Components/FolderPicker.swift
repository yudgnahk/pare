import AppKit

/// The one open panel behind every "Choose Folder…" and "Add Folder…".
@MainActor
enum FolderPicker {
    static func pick(message: String, prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = message
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }
}
