import Foundation
import PareCore

/// Words of the system files guide; pure, so each state can be tested.
enum SystemFilesText {
    static let title = "SYSTEM FILES"
    static let removedTitle = "SYSTEM FILES REMOVED"
    static let cantMove = "Pare can't move these."
    static let finderCan = "Pare can't move these. Finder can, with your password."
    static let checking = "Checking these files…"
    static let openUninstaller = "Open Uninstaller"
    static let showInFinder = "Show in Finder"
    static let finderStep = "Move the files Finder selects to the Trash. Finder asks for your password."
    static let restartStep = "Restart the Mac. The helper keeps running until then."
    static let loginItems = "Only want it to stop? Turn it off in Login Items & Extensions."
    static let undo = "Not in Pare's Undo. Use Put Back in the Trash."
    static let finderHelp = "Selects only the files Pare is sure belong to this app"
    static let running = "Running now"
    static let gone = "Gone"
    static let goneButRunning = "Gone · still running"
    static let unsure = "Might belong to another app. Check before you remove it."
    static let warning = "Has system files Pare can't move."

    /// The collapsed line of the Review; the app's own uninstaller has to run while the app is still there.
    static func reviewLine(uninstaller: VendorUninstaller?) -> String {
        guard let uninstaller else { return "\(warning) If it came with an uninstaller, run that first." }
        return "\(warning) Run \(uninstaller.name) first."
    }

    static func kind(_ category: AppLeftoverCategory) -> String {
        switch category {
        case .launchDaemons: return "Starts with the Mac"
        case .launchAgents: return "Starts when you log in"
        case .privilegedHelpers: return "Helper with administrator rights"
        default: return category.rawValue
        }
    }

    static func shared(with name: String, appName: String) -> String {
        name == appName ? "Also used by another copy of \(name). Leave it." : "Also used by \(name). Leave it."
    }

    enum Tone: Equatable {
        case quiet
        case warning
        case live
    }

    /// What one row says after its kind; nil for an owned file that is there and idle.
    static func status(of item: SystemItem, in guide: SystemFilesGuide, appName: String) -> (text: String, tone: Tone)? {
        let isRunning = item.ownership == .owned && guide.running.contains(item.path)
        if guide.gone.contains(item.path) { return isRunning ? (goneButRunning, .live) : (gone, .quiet) }
        switch item.ownership {
        case .shared(let name): return (shared(with: name, appName: appName), .warning)
        case .unsure: return (unsure, .warning)
        case .owned: return isRunning ? (running, .live) : nil
        }
    }

    static func heading(of guide: SystemFilesGuide) -> (title: String, detail: String?) {
        if guide.allOwnedGone { return (removedTitle, nil) }
        return (title, guide.finderSelections.isEmpty ? cantMove : finderCan)
    }

    enum StepAction: Equatable {
        case openUninstaller
        case showInFinder
    }

    struct Step: Equatable {
        let text: String
        var action: StepAction?
    }

    /// In order, numbered by position: a step that does not apply is left out and the numbers close up.
    static func steps(of guide: SystemFilesGuide) -> [Step] {
        let isAnythingLeft = guide.items.contains { !guide.gone.contains($0.path) }
        let uninstall = isAnythingLeft ? guide.uninstaller.map {
            Step(text: "Run \($0.name). It should remove these.", action: .openUninstaller)
        } : nil
        let finder = guide.finderSelections.isEmpty ? nil : Step(text: finderStep, action: .showInFinder)
        let restart = guide.needsRestart ? Step(text: restartStep) : nil
        return [uninstall, finder, restart].compactMap { $0 }
    }

    /// A file is still there, or one that is gone still runs until the Mac restarts.
    static func needsUser(_ guide: SystemFilesGuide) -> Bool {
        guide.needsRestart || guide.items.contains { !guide.gone.contains($0.path) }
    }

    /// The switch in System Settings only matters while a file is still there.
    static func offersLoginItems(_ guide: SystemFilesGuide) -> Bool {
        guide.items.contains { !guide.gone.contains($0.path) }
    }
}
