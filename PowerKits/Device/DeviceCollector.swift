import Foundation

/// A paired iPhone or iPad, as reported by `devicectl`.
struct PairedDevice: Identifiable, Hashable, Sendable {
    let id: String          // CoreDevice identifier
    let name: String
    let model: String       // "iPhone", "iPad"
    let osVersion: String
    let connected: Bool
    let overWiFi: Bool
}

/// Talks to iPhones through Xcode's `devicectl` (Xcode must be installed).
enum DeviceCollector {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Real (non-simulator) iOS devices paired with this Mac.
    static func listDevices() async throws -> [PairedDevice] {
        let json = FileManager.default.temporaryDirectory.appendingPathComponent("devices-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: json) }
        _ = try await run(["devicectl", "list", "devices", "--quiet", "--json-output", json.path])
        return try parseDeviceList(Data(contentsOf: json))
    }

    static func parseDeviceList(_ data: Data) throws -> [PairedDevice] {
        struct Root: Decodable { let result: Result }
        struct Result: Decodable { let devices: [Device] }
        struct Device: Decodable {
            let identifier: String
            let deviceProperties: Props
            let hardwareProperties: Hardware
            let connectionProperties: Connection
        }
        struct Props: Decodable { let name: String?; let osVersionNumber: String? }
        struct Hardware: Decodable { let platform: String?; let deviceType: String? }
        struct Connection: Decodable { let tunnelState: String?; let transportType: String?; let pairingState: String? }

        return try JSONDecoder().decode(Root.self, from: data).result.devices.compactMap { d in
            // Simulators report transport "sameMachine"; we want real phones.
            guard d.hardwareProperties.platform == "iOS",
                  d.connectionProperties.transportType != "sameMachine",
                  d.connectionProperties.pairingState == "paired" else { return nil }
            return PairedDevice(id: d.identifier,
                                name: d.deviceProperties.name ?? "iPhone",
                                model: d.hardwareProperties.deviceType ?? "iPhone",
                                osVersion: d.deviceProperties.osVersionNumber ?? "",
                                connected: d.connectionProperties.tunnelState == "connected",
                                overWiFi: d.connectionProperties.transportType == "localNetwork")
        }
        .sorted { ($0.connected ? 0 : 1, $0.name) < ($1.connected ? 0 : 1, $1.name) }
    }

    /// Asks the device for a sysdiagnose and waits for it to arrive (several minutes).
    ///
    /// `devicectl` first prints Apple's diagnostics notice, then asks for the Mac user's password
    /// (`Password:`) on its terminal. It runs under a pseudo-terminal (`script`), and `password`,
    /// typed by the user in the consent sheet, is written only when that prompt appears. It is
    /// never stored. Returns the `.tar.gz` inside `destination`.
    static func collectSysdiagnose(from device: PairedDevice, into destination: URL, password: String,
                                   onOutput: @escaping @Sendable (String) -> Void) async throws -> URL {
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let args = ["-q", "/dev/null", "/usr/bin/xcrun", "devicectl", "device", "sysdiagnose",
                    "--device", device.id, "--destination", destination.path, "--timeout", "1800"]
        let responder = PasswordResponder(password: password)
        let status = try await runProcess("/usr/bin/script", args, respond: responder.feed) { onOutput(responder.redact($0)) }
        if let failure = responder.failure { throw failure }
        let archive = try FileManager.default.contentsOfDirectory(at: destination, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("sysdiagnose") && $0.lastPathComponent.hasSuffix(".tar.gz") }
        guard let archive else {
            throw Failure(message: status == 0
                          ? "devicectl finished but no sysdiagnose arrived."
                          : "Collecting from \(device.name) failed (devicectl exit \(status)). Is it unlocked and on the same Wi‑Fi? See Details for devicectl's output.")
        }
        return archive
    }

    /// Watches `devicectl`'s terminal output and answers its password prompt exactly once.
    final class PasswordResponder: @unchecked Sendable {
        private let lock = NSLock()
        private var password: String?
        private let secret: String
        private var tail = ""
        private(set) var failure: Failure?

        init(password: String) { self.password = password; secret = password }

        /// Removes the password from output in case a terminal ever echoes it.
        func redact(_ text: String) -> String {
            secret.isEmpty ? text : text.replacingOccurrences(of: secret, with: "••••")
        }

        enum Reply: Equatable { case none, write(String), stop }

        func feed(_ chunk: String) -> Reply {
            lock.lock(); defer { lock.unlock() }
            tail = String((tail + chunk).suffix(400))
            let lower = tail.lowercased()
            if lower.contains("sorry, try again") || lower.contains("incorrect password") {
                failure = Failure(message: "Your Mac password wasn't accepted. Try Collect again.")
                return .stop
            }
            guard tail.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("Password:") else { return .none }
            guard let pw = password else {
                // Asked again after we answered: don't loop.
                failure = Failure(message: "devicectl asked for the password again. Try Collect again.")
                return .stop
            }
            password = nil
            tail = ""
            return .write(pw + "\n")
        }
    }

    // MARK: Process helpers

    @discardableResult
    private static func run(_ xcrunArgs: [String]) async throws -> String {
        let box = OutputBox()
        let status = try await runProcess("/usr/bin/xcrun", xcrunArgs, respond: { _ in .none }) { box.append($0) }
        guard status == 0 else {
            throw Failure(message: "xcrun \(xcrunArgs.first ?? "") failed: \(box.text.suffix(300)). Is Xcode installed?")
        }
        return box.text
    }

    static func runProcess(_ path: String, _ args: [String],
                                   respond: @escaping @Sendable (String) -> PasswordResponder.Reply,
                                   onOutput: @escaping @Sendable (String) -> Void) async throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        let input = Pipe()
        p.standardInput = input
        out.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            guard !data.isEmpty, let s = String(data: data, encoding: .utf8) else { return }
            onOutput(s)
            switch respond(s) {
            case .none: break
            case .write(let text):
                // Let the prompt finish switching the terminal to no-echo before answering.
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
                    try? input.fileHandleForWriting.write(contentsOf: Data(text.utf8))
                }
            case .stop: p.terminate()
            }
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Int32, Error>) in
                p.terminationHandler = { proc in
                    out.fileHandleForReading.readabilityHandler = nil
                    c.resume(returning: proc.terminationStatus)
                }
                do { try p.run() } catch { c.resume(throwing: error) }
            }
        } onCancel: {
            p.terminate()
        }
    }

    private final class OutputBox: @unchecked Sendable {
        private let lock = NSLock()
        private var buffer = ""
        func append(_ s: String) { lock.lock(); buffer += s; lock.unlock() }
        var text: String { lock.lock(); defer { lock.unlock() }; return buffer }
    }
}
