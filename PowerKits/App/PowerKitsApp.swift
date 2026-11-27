import SwiftUI

@main
struct PowerKitsApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    private var library: Library { delegate.library }

    var body: some Scene {
        Window("PowerKits", id: "main") {
            ContentView()
                .environment(library)
                .frame(minWidth: 820, minHeight: 600)
        }
        .defaultSize(width: 1040, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Import Sysdiagnose…") { NotificationCenter.default.post(name: .pkImport, object: nil) }
                    .keyboardShortcut("o")
                Button("Collect from iPhone…") { NotificationCenter.default.post(name: .pkCollect, object: nil) }
                    .keyboardShortcut("r")
                    .disabled(library.selectedDevice == nil || library.activity.isBusy)
            }
        }
    }
}

/// Receives files opened from Finder ("Open With ▸ PowerKits", dropped on the Dock icon).
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor let library = Library()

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
