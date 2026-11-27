import SwiftUI

@main
struct PowerKitsApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    private var library: Library { delegate.library }

    var body: some Scene {
        Window("PowerKits", id: "main") {
            ContentView()
                .environment(library)
                .frame(minWidth: 980, minHeight: 640)
        }
        .defaultSize(width: 1240, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Import Sysdiagnose…") { NotificationCenter.default.post(name: .pkImport, object: nil) }
                    .keyboardShortcut("o")
                Button("Collect from iPhone…") { NotificationCenter.default.post(name: .pkCollect, object: nil) }
                    .keyboardShortcut("r")
                    .disabled(library.selectedDevice == nil || library.activity.isBusy)
            }
        }

        Settings { SettingsView() }
    }
}

/// Receives files opened from Finder ("Open With ▸ PowerKits", dropped on the Dock icon).
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor let library = Library()

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        // Screenshots: -forceAppearance dark|light
        switch UserDefaults.standard.string(forKey: "forceAppearance") {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        #endif
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            for url in urls { await library.importFile(url) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { library.cancelCollect() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

extension Notification.Name {
    static let pkImport = Notification.Name("pk.import")
    static let pkCollect = Notification.Name("pk.collect")
}
