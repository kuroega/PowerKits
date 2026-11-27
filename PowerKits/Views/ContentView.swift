import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(Library.self) private var library
    @State private var importing = false
    @State private var askingConsent = false
    @State private var confirmingDelete = false
    @State private var dropTargeted = false
    @State private var exporting = false
    @State private var exportDocument: CSVDocument?

    var body: some View {
        VStack(spacing: 0) {
            if let d = library.dataset {
                AnalyticsView(dataset: d)
            } else {
                EmptyStateView(collect: { askingConsent = true }, importFile: { importing = true })
            }
            StatusBar()
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: 3).padding(6)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            Task { await library.importFile(url) }
            return true
        } isTargeted: { dropTargeted = $0 }
        .toolbar { toolbar }
        .navigationSubtitle(subtitle)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.gzip, .tarArchive, .data, .item]) { result in
            if case .success(let url) = result { Task { await library.importFile(url) } }
        }
        .sheet(isPresented: $askingConsent) {
            ConsentSheet(device: library.selectedDevice?.name ?? "iPhone") { password in
                askingConsent = false
                library.collect(password: password)
            } cancel: { askingConsent = false }
        }
        .fileExporter(isPresented: $exporting, document: exportDocument, contentType: .commaSeparatedText,
                      defaultFilename: "PowerKits-iPhone-energy") { _ in exportDocument = nil }
        .confirmationDialog("Delete saved iPhone history?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) { library.deleteHistory() }
        } message: {
            Text("The parsed power history is removed from this Mac. Collect again to rebuild it (iOS keeps about two weeks).")
        }
        .task { await library.refreshDevices() }
        .onReceive(NotificationCenter.default.publisher(for: .pkImport)) { _ in importing = true }
        .onReceive(NotificationCenter.default.publisher(for: .pkCollect)) { _ in
            if library.selectedDevice != nil, !library.activity.isBusy { askingConsent = true }
        }
    }

    private var subtitle: String {
        guard let d = library.dataset else { return "No data yet" }
        return "\(d.range.start.formatted(date: .abbreviated, time: .omitted)) – \(d.range.end.formatted(date: .abbreviated, time: .shortened))"
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        @Bindable var library = library
        ToolbarItemGroup(placement: .primaryAction) {
            Picker("Device", selection: $library.selectedDeviceID) {
                if library.devices.isEmpty { Text("No paired iPhone").tag(String?.none) }
                ForEach(library.devices) { d in
                    Text("\(d.name)\(d.connected ? "" : " (offline)")").tag(Optional(d.id))
                }
            }
            .frame(minWidth: 160)
            .help("Paired iPhones (from Xcode's device list)")

            Button { Task { await library.refreshDevices() } } label: { Label("Refresh Devices", systemImage: "arrow.clockwise") }
                .help("Refresh the device list")

            Button { askingConsent = true } label: { Label("Collect", systemImage: "arrow.down.circle") }
                .disabled(library.selectedDevice == nil || library.activity.isBusy)
                .help("Take a sysdiagnose on the iPhone and import its power log")

            Button { importing = true } label: { Label("Import File", systemImage: "doc.badge.plus") }
                .disabled(library.activity.isBusy)
                .help("Import a sysdiagnose .tar.gz or a .PLSQL file")

            if let d = library.dataset {
                Button {
                    let a = Analytics(dataset: d)
                    exportDocument = CSVDocument(text: a.csv(EnergyQuery(dataset: d).hours(in: .all)))
                    exporting = true
                } label: { Label("Export CSV", systemImage: "square.and.arrow.up") }
                    .help("Export hourly per-app energy as CSV")

                Button(role: .destructive) { confirmingDelete = true } label: { Label("Delete History", systemImage: "trash") }
                    .disabled(library.activity.isBusy)
                    .help("Delete the saved iPhone history")
            }
        }
    }
}

// MARK: - Empty state

private struct EmptyStateView: View {
    @Environment(Library.self) private var library
    let collect: () -> Void
    let importFile: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("No iPhone power data yet", systemImage: "bolt.batteryblock")
        } description: {
            Text("PowerKits reads the per-app energy log iOS keeps inside a sysdiagnose. Collect one from your iPhone over Wi‑Fi or USB, or drop a sysdiagnose_….tar.gz here.")
        } actions: {
            HStack {
                Button("Collect from \(library.selectedDevice?.name ?? "iPhone")", action: collect)
                    .buttonStyle(.borderedProminent)
                    .disabled(library.selectedDevice == nil || library.activity.isBusy)
                Button("Import File…", action: importFile)
                    .disabled(library.activity.isBusy)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Status bar

private struct StatusBar: View {
    @Environment(Library.self) private var library
    @State private var showLog = false

    var body: some View {
        if library.activity != .idle {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 10) {
                    content
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.bar)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch library.activity {
        case .collecting(let device, let log):
            ProgressView().controlSize(.small)
            Text("Collecting a sysdiagnose from \(device)… this takes about 5–10 minutes. Keep the iPhone unlocked and nearby.")
            Spacer()
            Button("Details") { showLog.toggle() }
                .popover(isPresented: $showLog) {
                    ScrollView {
                        Text(log.isEmpty ? "Waiting for devicectl…" : log)
                            .font(.caption.monospaced()).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).padding()
                    }
                    .frame(width: 520, height: 260)
                }
            Button("Cancel") { library.cancelCollect() }
        case .reading(let p):
            ProgressView(value: p).frame(width: 160)
            Text("Reading sysdiagnose… \(Int(p * 100))%")
            Spacer()
        case .parsing:
            ProgressView().controlSize(.small)
            Text("Parsing power log…")
            Spacer()
        case .done(let msg):
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text(msg)
            Spacer()
            Button("OK") { library.dismissStatus() }
        case .failed(let msg):
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(msg).lineLimit(2)
            Spacer()
            Button("OK") { library.dismissStatus() }
        case .idle:
            EmptyView()
        }
    }
}

// MARK: - Consent

private struct ConsentSheet: View {
    let device: String
    let agree: (String) -> Void
    let cancel: () -> Void
    @State private var password = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Collect a sysdiagnose from \(device)", systemImage: "stethoscope")
                .font(.title3.bold())
            Text("PowerKits uses Xcode's `devicectl` to ask your iPhone for a sysdiagnose. Before it runs, Apple requires you to accept its diagnostics notice:")
            GroupBox {
                Text("A sysdiagnose contains diagnostic files that may include personal information, such as your name, device serial numbers and name, recent location, Apple Account details, file names, network details and other usage data. Apple's tool states that these files are handled under Apple's privacy policy (apple.com/privacy) and, if you send them to Apple, may be used to improve Apple products.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
            }
            Text("PowerKits keeps the sysdiagnose on this Mac only long enough to read its power log, then deletes it. Nothing is uploaded.")
                .font(.callout)
            VStack(alignment: .leading, spacing: 6) {
                Text("devicectl also asks for your Mac login password:").font(.callout)
                SecureField("Mac password", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { if !password.isEmpty { agree(password) } }
                Text("It's passed straight to devicectl's prompt and never saved.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("Clicking Agree accepts Apple's notice for this collection.")
                .font(.callout.bold())
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                Button("Agree and Collect") { agree(password) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(password.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}

/// Hourly per-app energy for the CSV exporter.
struct CSVDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    let text: String

    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
