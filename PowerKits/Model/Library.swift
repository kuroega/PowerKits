import Foundation
import Observation

/// App state: the saved iPhone power history, plus importing and collecting new sysdiagnoses.
@MainActor
@Observable
final class Library {
    enum Activity: Equatable {
        case idle
        case collecting(device: String, log: String)
        case reading(Double)
        case parsing
        case done(String)
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .collecting, .reading, .parsing: true
            default: false
            }
        }
    }

    private(set) var dataset: ImportedDataset?
    private(set) var activity: Activity = .idle
    private(set) var devices: [PairedDevice] = []
    var selectedDeviceID: String?
    private let storeURL: URL
    private var collectTask: Task<Void, Never>?

    init(storeURL: URL = ImportedDataset.defaultURL) {
        self.storeURL = Self.sampleDataURL ?? storeURL
        dataset = ImportedDataset.load(from: self.storeURL)
    }

    /// Debug builds only: `-sampleData <path.json>` shows a saved dataset with a placeholder
    /// device instead of your own, for screenshots.
    private static var sampleDataURL: URL? {
        #if DEBUG
        UserDefaults.standard.string(forKey: "sampleData").map { URL(fileURLWithPath: $0) }
        #else
        nil
        #endif
    }

    var selectedDevice: PairedDevice? { devices.first { $0.id == selectedDeviceID } }

    // MARK: Devices

    func refreshDevices() async {
        if Self.sampleDataURL != nil {
            devices = [PairedDevice(id: "sample", name: "iPhone", model: "iPhone", osVersion: "", connected: true, overWiFi: true)]
            selectedDeviceID = "sample"
            return
        }
        do {
            devices = try await DeviceCollector.listDevices()
            if selectedDevice == nil { selectedDeviceID = devices.first(where: \.connected)?.id ?? devices.first?.id }
        } catch {
            devices = []
        }
    }

    /// Collects a fresh sysdiagnose from the selected device and imports it. Only call after the
    /// user accepted Apple's diagnostics notice and typed their Mac password (which devicectl asks for).
    func collect(password: String) {
        guard let device = selectedDevice, !activity.isBusy else { return }
        activity = .collecting(device: device.name, log: "")
        collectTask = Task {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sysdiagnose-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            do {
                let archive = try await DeviceCollector.collectSysdiagnose(
                    from: device, into: dir, password: password) { [weak self] chunk in
                    Task { @MainActor in self?.appendLog(chunk) }
                }
                await importFile(archive, force: true)
            } catch is CancellationError {
                activity = .idle
            } catch {
                activity = Task.isCancelled ? .idle : .failed(error.localizedDescription)
            }
        }
    }

    func cancelCollect() {
        collectTask?.cancel()
        collectTask = nil
        activity = .idle
    }

    private func appendLog(_ chunk: String) {
        guard case .collecting(let d, let log) = activity else { return }
        activity = .collecting(device: d, log: String((log + chunk).suffix(4000)))
    }

    // MARK: Import

    /// Imports a sysdiagnose `.tar.gz` / `.tar` or a `.PLSQL` file and merges it into the history.
    func importFile(_ url: URL, force: Bool = false) async {
        guard force || !activity.isBusy else { return }
        activity = .reading(0)
        let previous = dataset
        let storeURL = storeURL
        let result = await Task.detached(priority: .userInitiated) { [weak self] () -> Result<ImportedDataset, Error> in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                var d = try SysdiagnoseImporter.parse(url) { p in
                    Task { @MainActor in if case .reading = self?.activity { self?.activity = .reading(p) } }
                }
                if let previous { d = previous.merged(with: d) }
                try d.save(to: storeURL)
                return .success(d)
            } catch {
                return .failure(error)
            }
        }.value
        switch result {
        case .success(let d):
            let added = d.hourCount - (previous?.hourCount ?? 0)
            dataset = d
            activity = .done(previous == nil
                             ? "Imported \(d.appCount) apps over \(Fmt.days(d.range.duration))."
                             : added > 0 ? "Added \(Fmt.days(TimeInterval(added) * 3600)) of new history."
                                         : "Updated; no new hours beyond what you had.")
        case .failure(let e):
            activity = .failed(e.localizedDescription)
        }
    }

    func deleteHistory() {
        ImportedDataset.delete(at: storeURL)
        dataset = nil
        activity = .idle
    }

    func dismissStatus() { if !activity.isBusy { activity = .idle } }
}
