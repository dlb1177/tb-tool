import AppKit
import SwiftUI
import TBCore

@main
struct TBToolApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared
    @AppStorage(HideZeroToggle.key) private var hideZero = true
    @AppStorage(AppearanceChoice.key) private var appearance = AppearanceChoice.system.rawValue
    @ObservedObject private var zoom = ZoomSetting.shared

    var body: some Scene {
        Window("TB Tool", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 420, minHeight: 260)
        }
        .defaultSize(width: 1440, height: 880)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Trial Balance File…") { model.newFilePanel() }
                    .keyboardShortcut("n")
                Button("New Window") { model.openInNewWindow(nil) }
                    .keyboardShortcut("n", modifiers: [.command, .option])
                Button("Open in New Window…") { model.openPanel(newWindow: true) }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                Button("Open…") { model.openPanel() }
                    .keyboardShortcut("o")
                Button("Close File") { model.closeFile() }
                    .disabled(model.engagement == nil)
                Divider()
                Button("Trial Balance Settings…") { model.showSettings() }
                    .keyboardShortcut(",", modifiers: [.command, .shift])
                    .disabled(model.engagement == nil)
                Button("Roll Forward to Next Year…") { model.showRollForward() }
                    .disabled(model.engagement == nil)
                Divider()
                Button("Import Trial Balances…") { model.importPanel() }
                    .keyboardShortcut("i")
                    .disabled(model.engagement == nil)
                Button("Paste Trial Balance") { model.pasteTrialBalance() }
                    .keyboardShortcut("v", modifiers: [.command, .shift])
                    .disabled(model.engagement == nil)
                Button("New Blank Trial Balance…") { model.newBlankEntity() }
                    .disabled(model.engagement == nil)
                Divider()
                Button("Import Chart of Accounts…") { model.importChartPanel() }
                    .disabled(model.engagement == nil)
                Button("Export Chart of Accounts…") { model.exportChartPanel(csv: false) }
                    .disabled(model.engagement == nil)
                Button("Group Ungrouped Accounts with AI…") { model.showAIGrouping() }
                    .keyboardShortcut("g", modifiers: [.command, .option])
                    .disabled(model.engagement == nil)
                Button("Tie Out to Prior-Year Return with AI…") { model.showTieOut() }
                    .keyboardShortcut("t", modifiers: [.command, .option])
                    .disabled(model.engagement == nil)
                Button("Export to CCH Access Tax (.dat) — Coming Soon") {}
                    .disabled(true)
                Button("Import Grouping List…") { model.importGroupingListPanel() }
                    .disabled(model.engagement == nil)
                Button("Export Grouping List…") { model.exportGroupingListPanel(csv: false) }
                    .disabled(model.engagement == nil)
                Divider()
                Button("Make Binder Folders in a Folder…") { model.makeStandardFolders(elsewhere: true) }
                Divider()
                Button("Show JSON File in Finder") {
                    if let url = model.fileURL { model.reveal(url) }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(model.engagement == nil)
            }
            CommandGroup(before: .sidebar) {
                Button("Zoom In") { zoom.zoomIn() }
                    .keyboardShortcut("+", modifiers: .command)
                    .disabled(!zoom.canZoomIn)
                Button("Zoom Out") { zoom.zoomOut() }
                    .keyboardShortcut("-", modifiers: .command)
                    .disabled(!zoom.canZoomOut)
                Button("Actual Size (\(zoom.percent))") { zoom.reset() }
                    .keyboardShortcut("0", modifiers: .command)
                    .disabled(zoom.factor == 1)
                Divider()
                Toggle("Hide Zero Balance Rows", isOn: $hideZero)
                    .keyboardShortcut("0", modifiers: [.command, .shift])
                Picker("Appearance", selection: Binding(get: { appearance }, set: {
                    appearance = $0
                    AppearanceChoice.apply()
                })) {
                    ForEach(AppearanceChoice.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                }
                Divider()
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.showAppSettings() }
                    .keyboardShortcut(",")
            }
            CommandGroup(replacing: .help) {
                Button("TB Tool Help") { HelpCenter.shared.open() }
                    .keyboardShortcut("?", modifiers: .command)
                Button("Help for This Screen") { HelpCenter.shared.open(HelpCenter.topic(for: model.engagement == nil ? nil : model.selection)) }
                    .keyboardShortcut("?", modifiers: [.command, .option])
                    .disabled(model.engagement == nil)
                Divider()
                Menu("The Manual") {
                    ForEach(HelpMenu.chapters, id: \.slug) { chapter in
                        Button(chapter.title) { HelpCenter.shared.open(slug: chapter.slug) }
                    }
                }
                Button("Getting Started") { HelpCenter.shared.open(.gettingStarted) }
                Button("Keyboard Shortcuts and Menus") { HelpCenter.shared.open(.shortcuts) }
                Button("Moving a Client's Folder or Sending It to Another Mac") { HelpCenter.shared.open(.movingFolder) }
                Button("Troubleshooting") { HelpCenter.shared.open(.troubleshooting) }
                Divider()
                Button("TB Tool on GitHub") { NSWorkspace.shared.open(URL(string: "https://github.com/dlb1177/tb-tool")!) }
            }
            CommandMenu("Entries") {
                Button("New Adjusting Entry") { model.newEntry(.adjusting) }
                    .keyboardShortcut("j")
                Button("New Reclassifying Entry") { model.newEntry(.reclassifying) }
                    .keyboardShortcut("j", modifiers: [.command, .shift])
                Button("New Tax-only Entry") { model.newEntry(.taxOnly) }
                    .keyboardShortcut("j", modifiers: [.command, .option])
                Button("New Eliminating Entry") { model.newEntry(.eliminating) }
                    .keyboardShortcut("j", modifiers: [.command, .control])
                Divider()
                Button("Fix Broken File Links…") { model.showFixLinks() }
                    .disabled(model.engagement == nil)
                Divider()
                Button("Quick Export…") { model.quickExport() }
                    .keyboardShortcut("e")
                Button("Export Workbook…") { model.exportWorkbookPanel() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
            }
        }
    }
}

/// Light, dark, or whatever the Mac is set to.
enum AppearanceChoice: String, CaseIterable {
    case system, light, dark

    static let key = "appearance"

    var label: String {
        switch self {
        case .system: return "Automatic (follows the Mac)"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    static func apply() {
        // Pictures for the manual choose their own.
        guard !CommandLine.arguments.contains("--tb-snapshot") else { return }
        switch AppearanceChoice(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppearanceChoice.apply()
        SearchFocus.install()
        ZoomSetting.installKeys()
        ZoomEvents.install()
        ReturnPressesFocusedButton.install()
        ManualSearch.install()
        AppModel.shared.startup()
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--tb-snapshot"), i + 1 < args.count {
            Snapshotter.run(into: URL(fileURLWithPath: args[i + 1], isDirectory: true))
        }
    }

    // Double-clicking a trial balance file, or dropping it on the app icon.
    // With a trial balance already open, another one opens beside it in a window of its own.
    func application(_ application: NSApplication, open urls: [URL]) {
        let model = AppModel.shared
        for (n, url) in urls.enumerated() {
            if url.standardizedFileURL == model.fileURL?.standardizedFileURL { continue }
            if model.engagement == nil && n == 0 { model.open(url) } else { model.openInNewWindow(url) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// The manual's chapters, for Help ▸ The Manual.
enum HelpMenu {
    static let chapters: [(title: String, slug: String)] = {
        guard let manual = HelpCenter.shared.manual else { return [] }
        return manual.headings.filter { $0.level == 2 && $0.slug != ManualTopic.contents.rawValue }.map { (Manual.plainInline($0.title), $0.slug) }
    }()
}
